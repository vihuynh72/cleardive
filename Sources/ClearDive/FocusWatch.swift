import AppKit
import ApplicationServices
import Combine
import CoreAudio
import DiveCore

/// What the focus mode needs of the Mac. Tests bring their own.
@MainActor protocol FocusDesk: AnyObject {
    /// What is in front. Nil when nobody may look at it.
    func place() async -> Focus.Place?
    /// What was in front at the last look is work, so the way back leads there.
    func remember() async
    func goBack() async
    /// Also stops what plays there. Called again with every second that is left.
    func cover(_ title: String, _ words: String, seconds: Int, back: @escaping () -> Void, stay: @escaping () -> Void)
    func uncover()
    var isCovered: Bool { get }
}

/// Notices when somebody has left their work, and brings them back. While it is off, nothing of it runs.
@MainActor final class FocusWatch {
    struct Parts {
        var desk: @MainActor (_ pause: @escaping () -> Void) -> any FocusDesk = { MacFocusDesk(pause: $0) }
        /// The quickest model is good enough. One waits for as long as the focus is on, because a cold one would answer too late.
        var model: @MainActor () -> any DriverSource = { ClaudePlan(model: "claude-haiku-5-5", system: Focus.system, patience: .seconds(86_400)) }
        /// In seconds. A sleeping Mac does not count.
        var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    }

    private let parts: Parts, desk: any FocusDesk, isBusy: () -> Bool, mayAsk: () -> Bool
    private var focus: Focus?, place: Focus.Place?, judge: Finder?
    private var looking: Task<Void, Never>?, asking: Task<Void, Never>?, watch: AnyCancellable?

    /// `isBusy` while something goes on that the person has asked for, and `mayAsk` when Claude may hear of the page.
    init(_ parts: Parts, isBusy: @escaping () -> Bool, mayAsk: @escaping () -> Bool, pause: @escaping () -> Void) {
        (self.parts, self.isBusy, self.mayAsk, desk) = (parts, isBusy, mayAsk, parts.desk(pause))
    }

    var isOn: Bool { focus != nil }

    func start(_ task: String) {
        stop()
        focus = Focus(task: task, at: parts.now())
        if !task.isEmpty, mayAsk() {
            let model = parts.model()
            judge = Finder(limit: .seconds(3), source: model, longest: 20) { "" }
            Task { await model.warmUp() }
        }
        watch = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        look()
    }

    /// How it went. Nil when it was off.
    @discardableResult func stop() -> String? {
        for task in [looking, asking] { task?.cancel() }
        desk.uncover()
        defer { (focus, place, judge, watch) = (nil, nil, nil, nil) }
        return focus?.summary(at: parts.now())
    }

    private func look() {
        looking?.cancel()
        looking = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.step()
                try? await Task.sleep(for: .seconds(self?.desk.isCovered == true ? 1 : 2))
            }
        }
    }

    /// One look.
    func step() async {
        let place = isBusy() ? nil : await desk.place()
        guard !Task.isCancelled, let sight = focus?.see(place, at: parts.now()) else { return }
        self.place = place
        switch sight {
        case .covered(let seconds):
            guard let focus, let place else { return }
            return desk.cover(focus.wayBack, place.words, seconds: seconds, back: { [weak self] in Task { await self?.back() } }, stay: { [weak self] in self?.stay() })
        case .over: return await back()
        case .work: await desk.remember()
        case .ask: ask()
        case .none, .away: break
        }
        desk.uncover()
    }

    private func back() async {
        guard focus?.bringBack() == true else { return }
        await desk.goBack()
        desk.uncover()
    }

    private func stay() {
        if let place { focus?.allow(place) }
        desk.uncover()
    }

    private func ask() {
        guard let place, let question = focus?.question(about: place) else { return }
        asking?.cancel()
        asking = Task { [judge] in
            let answer = try? await judge?.answer(question)
            if !Task.isCancelled { focus?.take(answer, about: place) }
        }
    }
}

/// The real Mac for it.
@MainActor final class MacFocusDesk: FocusDesk {
    private let pause: () -> Void, reader = ControlReader(), windows = WayBack(), curtain = Curtain()
    private var front: NSRunningApplication?
    private lazy var browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!))

    init(pause: @escaping () -> Void) { self.pause = pause }

    var isCovered: Bool { curtain.isUp }

    func place() async -> Focus.Place? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, let file = app.bundleURL, Focus.looks(at: id),
              !Capture.staysOut(app.processIdentifier, id), !macOSAsks() else { return nil }
        var address: String?
        if browsers.contains(file) {
            await reader.wake(app.processIdentifier)
            address = await reader.address(app.processIdentifier)
            // Nobody knows what it shows, so it is neither work nor the opposite.
            if address == nil { return nil }
        }
        let title = await windows.look(at: app.processIdentifier)
        front = app
        return Focus.Place(app: id, name: app.localizedName ?? "", title: title, address: address,
                           category: Bundle(url: file)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? "")
    }

    func remember() async { await windows.remember() }

    func goBack() async {
        // Through Launch Services, because macOS lets an app in the background bring up others only this way.
        if let home = await windows.goBack(), let app = NSRunningApplication(processIdentifier: home)?.bundleURL,
           (try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())) != nil { return }
        // There is no way back, but nobody has to look at it. Nothing of it is closed.
        front?.hide()
    }

    func cover(_ title: String, _ words: String, seconds: Int, back: @escaping () -> Void, stay: @escaping () -> Void) {
        if !isCovered, let id = front?.bundleIdentifier, Self.plays(id) { pause() }
        let number = display(of: frontWindow(of: front?.processIdentifier) ?? CGDisplayBounds(CGMainDisplayID()))
        let screen = NSScreen.screens.first { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == number }
        curtain.show(CurtainView(title: title, words: words, seconds: seconds, back: back, stay: stay), on: screen ?? NSScreen.main)
    }

    func uncover() { curtain.close() }

    /// One key starts and stops, so it is only pressed when this app can be heard. A browser plays through a helper.
    private static func plays(_ id: String) -> Bool {
        ((try? AudioHardwareSystem.shared.processes) ?? []).contains { process in
            guard (try? process.isRunningOutput) == true, let source = try? process.bundleID else { return false }
            return source.hasPrefix(id) || id.hasPrefix("com.apple.Safari") && source == "com.apple.WebKit.GPU"
        }
    }
}

/// The window in front, and the last one that was work. An app that hangs must not hold up the notch, so this has a thread of its own.
private actor WayBack {
    private struct Spot { let app: pid_t, window: AXUIElement?, title: String }
    private var now: Spot?, home: Spot?

    func look(at app: pid_t) -> String {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.25)
        let window = [kAXFocusedWindowAttribute, kAXMainWindowAttribute].lazy.compactMap { self.copy(element, $0) }
            .first { CFGetTypeID($0) == AXUIElementGetTypeID() }.map { $0 as! AXUIElement }
        now = Spot(app: app, window: window, title: window.map(title) ?? "")
        return now!.title
    }

    func remember() { home = now }

    /// Brings the window up, with its tab, and says whose it is. Nil when that changes nothing, as when the page has taken the place of
    /// the work in the same tab.
    func goBack() -> pid_t? {
        guard let home else { return nil }
        guard let window = home.window else { return home.app == now?.app ? nil : home.app }
        let isSame = now?.window.map { CFEqual($0, window) } ?? false
        let tabs = title(window) == home.title ? [] : tabs(in: window)
        if let number = Focus.tab(of: home.title, among: tabs.map(\.title)) { AXUIElementPerformAction(tabs[number].tab, kAXPressAction as CFString) } else if isSame { return nil }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let isThere = AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
        return isThere || home.app != now?.app ? home.app : nil
    }

    /// Those of the browser. What is on its page is not looked at.
    private func tabs(in window: AXUIElement) -> [(tab: AXUIElement, title: String)] {
        var queue = [window], next = 0, tabs: [(AXUIElement, String)] = []
        let end = ContinuousClock.now + .milliseconds(500)
        while next < queue.count, .now < end {
            let node = queue[next], role = copy(node, kAXRoleAttribute) as? String
            next += 1
            if role == kAXRadioButtonRole { tabs.append((node, title(node))) } else if role != "AXWebArea" { queue += copy(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        }
        return tabs
    }

    private func title(_ node: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { self.copy(node, $0) as? String }.first { !$0.isEmpty } ?? ""
    }

    private func copy(_ node: AXUIElement, _ key: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success ? value : nil
    }
}
