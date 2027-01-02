import AppKit
import Carbon.HIToolbox
import DiveCore

/// The real Mac for the loop. It sees through the live picture and the list of controls, acts with the same hands as
/// spoken commands, and shows with the AI's own cursor where it is about to act.
@MainActor
final class MacDesk: WorkingDesk {
    private let runner: Runner
    private let apps: Apps
    private let eyes = Eyes()
    private let reader = ControlReader()
    /// Another one, because the model still means the list of the first by its numbers.
    private let newcomers = ControlReader()
    private let cursor: AgentCursor, notch: NotchModel
    /// Whether the model in use may see the screen.
    var showsScreen = true
    /// Begins or ends work on a project that goes on by itself.
    var work: (_ project: String, _ wish: String) throws -> Void = { _, _ in }
    /// Says something with the voice of the app, one text after the other.
    var recite: (String) throws -> Void = { _ in }
    /// Tests must not write on the person's lists.
    var remind = Reminders.own.add

    // From the last look.
    private var ticket: Gate.Ticket
    private var app: NSRunningApplication?
    private var window = CGRect.zero, title = ""
    /// When the model was shown the screen, in seconds since the Mac started.
    private var lookedAt: TimeInterval = 0
    /// When the last step was done, in the same seconds, and how long its effect may take to show.
    private var lastStep: (at: TimeInterval, patience: TimeInterval)?
    /// Where the last click went, and what was there before it.
    private var clicked: (place: CGPoint, patch: Patch)?
    /// The field that was clicked, as long as nothing was typed into it.
    private var freshField: Int?
    /// False while the model only thinks ahead about something that may not be meant yet.
    private var isWorking = false
    /// An app that draws everything itself, such as Blender, sends keys to what is under the pointer, and closes a menu that the
    /// pointer has left. So there the pointer stays where the work is until the end, and this is where the person had it.
    private var drawsItself = false, home: CGPoint?

    init(runner: Runner, apps: Apps, notch: NotchModel) {
        self.runner = runner
        self.apps = apps
        self.notch = notch
        cursor = AgentCursor(notch: notch)
        ticket = runner.ticket()
    }

    /// Starts what takes a moment, before a request may come.
    func getReady() async {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if showsScreen { try? await eyes.start(on: display(of: frontWindow(of: app.processIdentifier) ?? .zero)) }
        await reader.wake(app.processIdentifier)
    }

    /// Before a request. From here to `end` the person's clicks and keys count, and Escape stops the work.
    func begin() {
        guard !isWorking else { return }
        // Something that goes on until somebody says stop would hold up every step.
        runner.stop()
        ticket = runner.ticket()
        _ = runner.watch?.start()
        runner.watch?.begin(usesPointer: false)
        isWorking = true
        cursor.getReady()
    }

    func end() {
        eyes.stop()
        guard isWorking else { return }
        runner.giveClipboardBack()
        runner.watch?.end(usesPointer: false)
        isWorking = false
        lastStep = nil
        cursor.comeHome()
        if let home { Task { try? await runner.run([.move(to: home)], ticket: ticket) } }
        home = nil
    }

    // MARK: - Seeing

    func see() async throws -> Scene {
        try Task.checkCancellation()
        guard !macOSAsks() else { throw DeskError.person }
        if isWorking { cursor.show(.waits) }
        guard let app = NSWorkspace.shared.frontmostApplication else { throw DeskError.refused("No app is in front.") }
        guard !Capture.staysOut(app.processIdentifier, app.bundleIdentifier ?? "") else {
            throw DeskError.refused("\(app.localizedName ?? "This app") holds passwords, so I do not look at it.")
        }
        self.app = app
        freshField = nil
        window = frontWindow(of: app.processIdentifier) ?? CGDisplayBounds(CGMainDisplayID())
        // They may have moved it to another screen.
        if showsScreen { try await eyes.start(on: display(of: window)) }
        await reader.wake(app.processIdentifier)
        _ = await hasReacted()
        await eyes.settled(in: window, within: .seconds(1.5))
        // Whatever the person does from here on makes this look out of date.
        ticket = runner.ticket()
        try Task.checkCancellation()
        let reading = await reader.read(app.processIdentifier)
        (title, lookedAt) = (reading?.title ?? "", ProcessInfo.processInfo.systemUptime)
        // Those in the title bar come from macOS.
        drawsItself = (reading?.controls ?? []).allSatisfy { $0.frame.maxY < window.minY + 40 }
        return Scene(app: app.localizedName ?? "", title: reading?.title ?? "", controls: reading?.controls ?? [],
                     picture: showsScreen ? eyes.picture() : nil, selection: showsScreen ? reading?.selection ?? "" : "",
                     isWhole: reading?.isComplete ?? true)
    }

    func text() async throws -> String? {
        guard showsScreen, let app else { return nil }
        // Google draws the text of these itself, and gives away only the menus.
        if title.contains("- Google Docs") { return await copied(document) }
        if title.contains("- Google Sheets") { return await copied(sheet) }
        if title.contains("- Google Slides"), let detour = await reader.address(app.processIdentifier).flatMap(WholeText.detour) { throw DeskError.refused(detour) }
        return await reader.wholeText(app.processIdentifier)
    }

    func standing() async -> [DiveCore.Control] {
        guard let app else { return [] }
        return await newcomers.read(app.processIdentifier, withTexts: true)?.controls ?? []
    }

    private func copied(_ way: (Clipboard) async -> String?) async -> String? {
        // Nothing is pressed for words that may not be meant yet.
        while !isWorking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        guard !Task.isCancelled, let clipboard = Clipboard(Answer.Text(""), on: .general) else { return nil }
        defer { clipboard.putBack() }
        return await way(clipboard)
    }

    /// Nil when nothing is selected where the keyboard is.
    private func copy(to clipboard: Clipboard, within seconds: Double = 1.5) async -> String? {
        guard let copy = try? KeyChord("cmd+c"), (try? await act(.press(copy))) != nil else { return nil }
        return await clipboard.copied(within: seconds)
    }

    /// As a person would do it. What is selected already is what they mean, and it stays selected. Otherwise it is all of the
    /// document, and the caret is at its end afterwards, where most people go on.
    private func document(by clipboard: Clipboard) async -> String? {
        // With the keyboard in the address bar it is only that.
        func text(_ copied: String?) -> String? { copied.flatMap { $0.isEmpty || $0.contains("docs.google.com/") && !$0.contains(where: \.isWhitespace) ? nil : $0 } }
        if let selected = text(await copy(to: clipboard, within: 0.3)) { return selected }
        guard (try? await act(.press(.selectAll))) != nil else { return nil }
        let all = text(await copy(to: clipboard))
        await pressAnyway("right")
        return all
    }

    private func sheet(by clipboard: Clipboard) async -> String? {
        let (text, isBack) = await WholeText.sheet { await copy(to: clipboard, within: $0) } selectAll: { (try? await act(.press(.selectAll))) != nil }
        // From wherever it is, that leaves only the cell of the beginning.
        if !isBack { await pressAnyway("right", "left") }
        return text
    }

    /// Also after a stop, or the next key would take the place of everything that is selected.
    private func pressAnyway(_ keys: String...) async {
        for key in keys where NSWorkspace.shared.frontmostApplication == app { if let key = try? KeyChord(key) { try? await runner.run([.press(key)], ticket: runner.ticket()) } }
    }

    func hasReacted() async -> Bool {
        guard let (start, patience) = lastStep, showsScreen else { return true }
        lastStep = nil
        // For whoever looks next, when new words have cut this short.
        defer { if Task.isCancelled, lastStep == nil { lastStep = (start, patience) } }
        while !eyes.hasChanged(in: window, since: start) {
            // A tick in a box is too small to be noticed.
            guard ProcessInfo.processInfo.systemUptime < start + patience, !Task.isCancelled else { return patience <= Self.little }
            try? await Task.sleep(for: .milliseconds(10), tolerance: .zero)
        }
        return true
    }

    private static let little: TimeInterval = 0.1

    /// In seconds. When a new page was asked for, the old one stays until the new one has arrived.
    private static func patience(after step: Step, in scene: Scene) -> TimeInterval {
        switch step {
        case .open, .save: 3
        case .window: 0.6
        case .key(let chord) where chord.key == .code(UInt16(kVK_Return)): 2
        // It opens behind this one, or only selects.
        case .click(_, _, _, let held) where !held.isEmpty: little
        case .click(.control(let number), _, _, _) where scene.controls.indices.contains(number - 1):
            switch scene.controls[number - 1].kind {
            case "link": 2
            case "field", "search", "password", "checkbox", "radio", "switch": little
            default: 0.6
            }
        case .click: 0.6
        default: 0.2
        }
    }

    func waitForPerson() async {
        cursor.show(.rests)
        // Now the pointer is where they want it.
        home = nil
        while let watch = runner.watch, watch.stillness < .milliseconds(800) || Hands.personHoldsAButton() || macOSAsks(), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - Acting

    func carryOut(_ step: Step, in scene: Scene) async throws {
        guard let front = NSWorkspace.shared.frontmostApplication, front == app else {
            throw DeskError.changed("Another app has come to the front.")
        }
        cursor.show(.works)
        defer { lastStep = (ProcessInfo.processInfo.systemUptime, Self.patience(after: step, in: scene)) }
        switch step {
        case .click(let target, let button, let count, let held):
            let point = try await place(of: target, in: scene)
            try await cursor.glide(to: point)
            clicked = eyes.patch(at: point).map { (point, $0) }
            try await act(.click(at: point, button: button, count: count, holding: held))
            freshField = if case .control(let number) = target, scene.controls[number - 1].text != nil { number } else { nil }
            // Only now, or it would show a click that was called off.
            cursor.press()
        case .choose(let name):
            let point = try await place(ofNew: name, in: front, besides: scene)
            freshField = nil
            try await cursor.glide(to: point)
            clicked = eyes.patch(at: point).map { (point, $0) }
            try await act(.click(at: point))
            cursor.press()
        case .menu(let path):
            freshField = nil
            try await reader.choose(path, in: front.processIdentifier, while: runner.check(ticket))
            guard runner.isOpen(ticket) else { throw Task.isCancelled ? DeskError.stopped : .person }
        case .again(let most): try await clickAgain(most)
        case .drag(let start, let end):
            let from = try await place(of: start, in: scene), to = try await place(of: end, in: scene)
            try await cursor.glide(to: from)
            async let arrival: Void = cursor.glide(to: to)
            try await act(.drag(from: from, to: to))
            cursor.press()
            try? await arrival
        case .scroll(let direction, let amount, let target):
            let point = if let target { try await place(of: target, in: scene) } else { CGPoint(x: window.midX, y: window.midY) }
            try await cursor.glide(to: point)
            // In one go, because the person's pointer is away for every action.
            let length = Int32((Double(amount) * window.height / 5).rounded())
            let (dx, dy): (Int32, Int32) = switch direction {
            case .up: (0, -length)
            case .down: (0, length)
            case .left: (-length, 0)
            case .right: (length, 0)
            }
            try await act(.scroll(dx: dx, dy: dy, at: point))
        case .type(let text):
            freshField = nil
            try await act(.type(text))
        case .paste(let text):
            freshField = nil
            if let text { try await act(.paste(text)) }
        case .key(.selectAll): try await selectAll(in: front)
        case .key(let chord): try await act(.press(chord))
        case .open(let name): try await wait(for: open(name))
        case .save(let name, let text):
            guard let text else { break }
            try await wait(for: make(name, of: text.words))
        case .window(let place):
            do { try await Windows.put(place) } catch { throw DeskError.refused(error.localizedDescription) }
        case .work(let project, let wish): try work(project, wish)
        case .aloud(let text): try recite(text)
        case .remind(let text, let time, let list): try await remind(text, time, list)
        // Those are words for the person, which the loop passes on itself.
        case .careful, .look, .read, .say, .ask, .hands, .level, .note, .done, .ignore, .heard, .learn, .remember, .consult, .dictate: break
        }
    }

    /// Points at what a careful step is about to change, for as long as it can still be stopped. A place that is gone is
    /// noticed when the step is carried out.
    func giveNotice(of step: Step, in scene: Scene, for time: Duration) async throws {
        cursor.show(.works)
        if case .click(let target, _, _, _) = step, let point = try? await place(of: target, in: scene) { try await cursor.glide(to: point) }
        try await cursor.closeIn(for: time)
    }

    /// Looks the control up again, because the page may have moved since the model saw it.
    private func place(of target: Step.Target, in scene: Scene) async throws -> CGPoint {
        guard let seen = scene.point(of: target) else { throw DeskError.refused("There is no such control or place: \(target).") }
        guard case .control(let number) = target else { return seen }
        // A window can reach over the edge of the screen, where nobody can click.
        let visible = window.intersection(CGDisplayBounds(display(of: window)))
        if scene.controls[number - 1].kind == "option", let frame = await reader.frame(of: number), let list = await reader.list(hiding: number - 1) {
            try await scroll(to: frame, in: list.intersection(window))
            try await Task.sleep(for: .milliseconds(150), tolerance: .zero)
        }
        guard let frame = await reader.frame(of: number)?.intersection(visible.isEmpty ? window : visible), !frame.isEmpty else {
            throw DeskError.changed("Control \(number) is no longer there.")
        }
        // A date is typed part by part, from the first one on.
        let isInParts = scene.controls.indices.contains(number - 1) && ["date", "time"].contains(scene.controls[number - 1].kind)
        return CGPoint(x: isInParts ? frame.minX + min(14, frame.width / 2) : frame.midX, y: frame.midY)
    }

    /// Waits for what the step before brings up. It can still be sliding into its place.
    private func place(ofNew name: String, in app: NSRunningApplication, besides before: Scene) async throws -> CGPoint {
        guard !Capture.staysOut(app.processIdentifier, app.bundleIdentifier ?? "") else { throw DeskError.refused("This app holds passwords.") }
        let start = ProcessInfo.processInfo.systemUptime, end = start + 1.5 + (lastStep?.patience ?? 0), screen = CGDisplayBounds(display(of: window))
        var last: DiveCore.Control?, why = "Nothing called \(name) has come up.", unclear: (names: [String], until: TimeInterval)?, scrolls = 0
        while ProcessInfo.processInfo.systemUptime < min(end, unclear?.until ?? end) {
            // The person may have chosen it themselves.
            guard runner.isOpen(ticket) else { throw Task.isCancelled ? DeskError.stopped : .person }
            let all = await newcomers.read(app.processIdentifier, withTexts: true)?.controls ?? []
            // Nobody has listed the texts before, nor what was left out of a long list. But the picture knows where something has
            // changed, as long as that is larger than a word.
            let old = before.controls + all.filter { control in
                guard control.kind == "text" || showsScreen && !before.isWhole else { return false }
                return !eyes.hasChanged(around: control.frame, since: lookedAt)
            }
            // A long list shows only its beginning.
            var hidden: (frame: CGRect, list: CGRect)?
            switch ByName.newcomer(called: name, in: all, besides: old) {
            // Something new of that name can still come, and counts more than what has only moved.
            case .one(let number),
                 .moved(let number) where ProcessInfo.processInfo.systemUptime > start + 0.3:
                let frame = all[number].frame.intersection(screen), isStill = all[number] == last
                (last, unclear) = (all[number], nil)
                // Chrome guesses the first time it is asked what is on top, and knows it the second time.
                let list = await newcomers.list(hiding: number)
                guard isStill, !frame.isEmpty else { break }
                guard let list, scrolls < 3 else { return CGPoint(x: frame.midX, y: frame.midY) }
                hidden = (all[number].frame, list)
            case .unsure(let names):
                (why, last) = ("It is not clear which one is meant. There is: \(names.prefix(8).joined(separator: "; "))", nil)
                // Suggestions get fewer with every letter that arrives. After that nobody waits.
                if unclear?.names != names { unclear = (names, ProcessInfo.processInfo.systemUptime + 0.4) }
            case .none, .moved:
                (last, unclear) = (nil, nil)
                let outside = scrolls < 3 ? await newcomers.hidden(beside: ByName.newcomers(in: all, besides: old)) : []
                if case .one(let number) = ByName.newcomer(called: name, in: outside.map(\.control), besides: []) { hidden = (outside[number].control.frame, outside[number].list) }
            }
            if let hidden {
                scrolls += 1
                try await scroll(to: hidden.frame, in: hidden.list.intersection(window))
            }
            try await Task.sleep(for: .milliseconds(40), tolerance: .zero)
        }
        throw DeskError.changed(why)
    }

    /// Brings the rest of a list into view, like a person, with the pointer on it.
    private func scroll(to hidden: CGRect, in list: CGRect) async throws {
        guard !list.isEmpty else { return }
        let middle = CGPoint(x: list.midX, y: list.midY)
        try await cursor.glide(to: middle)
        try await act(.scroll(dx: 0, dy: Int32((hidden.midY - middle.y).rounded()), at: middle))
    }

    /// Without a look by the model in between, so it is as fast as the picture. It ends when there is nothing like it for a while.
    private func clickAgain(_ most: Int) async throws {
        guard let (first, patch) = clicked else { throw DeskError.refused("There was no click before it that could be repeated.") }
        var time = ProcessInfo.processInfo.systemUptime, count = 0
        // What was clicked just now can still be in the picture for a moment.
        var recent = [(place: first, time: time)]
        let end = time + 90
        while count < most, time < end {
            let now = ProcessInfo.processInfo.systemUptime
            recent.removeAll { now - $0.time > 0.3 }
            let next = eyes.places(like: patch, in: window).first { place in !recent.contains { hypot($0.place.x - place.x, $0.place.y - place.y) < 8 } }
            guard let next else {
                if now - time > 2 { break }
                try await Task.sleep(for: .milliseconds(4), tolerance: .zero)
                continue
            }
            // The cursor follows as well as it can. Nobody waits for it, and after a stop nobody would bring it home any more.
            Task { if isWorking { try? await cursor.glide(to: next) } }
            try await act(.click(at: next))
            (time, count) = (ProcessInfo.processInfo.systemUptime, count + 1)
            recent.append((next, time))
        }
        if count == 0 { throw DeskError.refused("Nothing looks like the place of the last click any more.") }
    }

    /// Browsers carry this one out late. Text that is typed meanwhile would be selected too, and then replaced.
    private func selectAll(in app: NSRunningApplication) async throws {
        if let freshField, await reader.isEmpty(freshField) { return }
        try await act(.press(.selectAll))
        for _ in 0..<30 where await !reader.hasSelection(app.processIdentifier) {
            try await Task.sleep(for: .milliseconds(10), tolerance: .zero)
        }
    }

    /// What comes after it in the same plan is meant for what was opened.
    private func wait(for opened: NSRunningApplication) async throws {
        for _ in 0..<100 where NSWorkspace.shared.frontmostApplication != opened { try await Task.sleep(for: .milliseconds(10)) }
        app = opened
    }

    private func act(_ action: Action) async throws {
        if drawsItself, home == nil { home = CGEvent(source: nil)?.location }
        // The model does not see the notch, and means what lies below it. A click on the notch would end the work.
        guard action.places.contains(where: notch.reach.contains) else { return try await run(action) }
        notch.letsClicksThrough = true
        defer { notch.letsClicksThrough = false }
        // macOS needs a moment to know that, and another one to hand the click over.
        try await Task.sleep(for: .milliseconds(30))
        try await run(action)
        try await Task.sleep(for: .milliseconds(30))
    }

    private func run(_ action: Action) async throws {
        do {
            try await runner.run([action], ticket: ticket, givingPointerBack: !drawsItself)
        } catch ActionError.stopped {
            throw Task.isCancelled ? DeskError.stopped : .person
        } catch ActionError.refused(let reason) {
            throw DeskError.refused(reason)
        }
    }

    private func make(_ name: String, of text: String) async throws -> NSRunningApplication {
        do { return try await apps.make(name, of: text) } catch { throw DeskError.refused(error.localizedDescription) }
    }

    private func open(_ name: String) async throws -> NSRunningApplication {
        let address = name.contains("://") ? name : "https://" + name
        if apps.has(name) {
            return try await apps.open(name)
        } else if let document = Apps.document(at: name) {
            do { return try await apps.show(document: document) } catch { throw DeskError.refused(error.localizedDescription) }
        } else if name.contains("."), !name.contains(" "), let url = URL(string: address), ["http", "https"].contains(url.scheme) {
            return try await apps.visit(url)
        } else {
            throw DeskError.refused("There is no app, no address and no document called \"\(name)\".")
        }
    }
}
