import AppKit
import CoreImage
import DiveCore
import ScreenCaptureKit
import Synchronization

/// Watches the display that the work is on, so that a look never waits for a picture.
final class Eyes: Sendable {
    private let current = Mutex<(capture: Capture, opening: Task<Void, Error>)?>(nil)

    /// Returns once there is a picture. Call it before every look: it does nothing while the stream runs, and starts
    /// again when that has ended by itself or because of what came onto the screen, or when the work has moved to another display.
    func start(on display: CGDirectDisplayID = CGMainDisplayID()) async throws {
        let (opening, old) = current.withLock { current -> (Task<Void, Error>, Capture?) in
            if let current, !current.capture.isOver, current.capture.display == display { return (current.opening, nil) }
            let capture = Capture(of: display), old = current?.capture
            let opening = Task { do { try await capture.open() } catch { capture.close(error); throw error } }
            current = (capture, opening)
            return (opening, old)
        }
        old?.close(ActionError.stopped)
        try await opening.value
    }

    /// There is no picture from here on. A start that is on its way throws `ActionError.stopped`.
    func stop() {
        current.withLock { $0.take() }?.capture.close(ActionError.stopped)
    }

    /// The display as it is now, without Clear Dive's own windows and password managers. Nil when there is no
    /// current picture. That is also so just after a password manager was opened, until the next `start`.
    func picture() -> Scene.Picture? {
        current.withLock { $0?.capture }?.picture()
    }

    /// Returns once nothing worth mentioning has changed inside the region for 120 ms, and at the latest after the limit.
    /// The region is in global points. Without one it is the whole screen.
    func settled(in region: CGRect?, within limit: Duration) async {
        await current.withLock { $0?.capture }?.settled(in: region, within: limit)
    }

    /// Whether something has changed inside the region after a time, in seconds since the Mac started.
    func hasChanged(in region: CGRect?, since start: TimeInterval) -> Bool {
        current.withLock { $0?.capture }?.hasChanged(in: region, since: start) ?? false
    }

    /// The same for something as small as a word.
    func hasChanged(around word: CGRect, since start: TimeInterval) -> Bool {
        current.withLock { $0?.capture }?.hasChanged(around: word, since: start) ?? false
    }

    /// What the screen shows around a place, to find the same again.
    func patch(at point: CGPoint) -> Patch? {
        current.withLock { $0?.capture }?.look { pixels, toPixels in
            let place = point.applying(toPixels)
            return Patch(around: Int(place.x), Int(place.y), in: pixels)
        } ?? nil
    }

    /// Where it is on the screen now, in global points and from the top.
    func places(like patch: Patch, in region: CGRect) -> [CGPoint] {
        current.withLock { $0?.capture }?.look { pixels, toPixels in
            patch.places(in: pixels, area: region.applying(toPixels)).map { $0.applying(toPixels.inverted()) }
        } ?? []
    }
}

/// One run of the stream. Its pictures go with it, so an old one can never be taken for a new one.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private struct State {
        /// Set once it really runs.
        var stream: SCStream?
        var frame: (image: CVPixelBuffer, area: CGRect)?
        /// macOS sends one every 17 ms, also while nothing changes.
        var lastSample = 0.0
        /// The apps that had a window when the stream was made. Those that must stay out are cut out of its pictures.
        var known: Set<pid_t> = []
        var stillness = Stillness()
        /// Why it is over.
        var end: Error?
        var hasEndedByItself = false
    }

    private let state = Mutex(State())
    let display: CGDirectDisplayID
    private let newcomers: @Sendable (_ known: Set<pid_t>) -> [pid_t: String]?
    private let queue = DispatchQueue(label: "app.cleardive.eyes", qos: .userInteractive)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Tests pass newcomers of their own, so that it does not matter what is on the person's screen.
    init(of display: CGDirectDisplayID = CGMainDisplayID(), newcomers: @escaping @Sendable (_ known: Set<pid_t>) -> [pid_t: String]? = Capture.newcomers) {
        (self.display, self.newcomers) = (display, newcomers)
    }

    // MARK: Starting and stopping

    var isOver: Bool { state.withLock { $0.end != nil } }

    func open() async throws {
        // Asking for the screen in any other way makes macOS show its own question.
        guard CGPreflightScreenCaptureAccess() else { throw Self.notAllowed }
        guard newcomers([]) != nil else { throw ActionError.refused("The Mac is locked.") }
        // Core Image needs 100 ms for its first picture, so a tiny one is packed while the stream starts.
        Task.detached { Self.jpeg(of: .black.cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))) }
        let stream = try await start()
        // macOS accepts a stop that comes before the first frame, but then the stream goes on all the same. So this
        // waits for a frame, and stops the stream if nobody wants it any more by then.
        for _ in 0..<600 where !state.withLock({ $0.frame != nil || $0.hasEndedByItself }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let end = state.withLock { state in
            if state.frame == nil { state.end = state.end ?? ActionError.refused("macOS gives no picture of the screen.") }
            if state.end == nil { state.stream = stream }
            return state.end
        }
        if let end {
            try? await stream.stopCapture()
            throw end
        }
    }

    private static let notAllowed = ActionError.refused("Clear Dive may not see the screen. Turn it on in System Settings, "
        + "under \(Permission.screen.title(overrideList: false)).")

    private func start() async throws -> SCStream {
        do {
            let stream = try await makeStream()
            // Once it runs it can only be stopped after its first frame.
            if let end = state.withLock({ $0.end }) { throw end }
            try await stream.startCapture()
            return stream
        } catch let error as SCStreamError {
            // The permission can be taken away while the app runs, and the check above would not know.
            throw error.code == .userDeclined ? Self.notAllowed : ActionError.refused("macOS gives no picture of the screen.")
        }
    }

    /// There is no picture afterwards, whatever may still arrive.
    func close(_ reason: Error) {
        let stream = state.withLock { state in
            state.end = state.end ?? reason
            return state.stream.take()
        }
        stream?.stopCapture()
    }

    private func makeStream() async throws -> SCStream {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let screen = content.displays.first(where: { $0.displayID == display }) else {
            throw ActionError.refused("There is no screen to look at.")
        }
        state.withLock { $0.known = Set(content.applications.map(\.processID)) }
        let settings = SCStreamConfiguration()
        settings.width = 1280
        settings.height = Int((1280 * screen.frame.height / screen.frame.width).rounded())
        // Otherwise there is a thin border around the screen, and places in the picture are a little off.
        settings.preservesAspectRatio = false
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.colorSpaceName = CGColorSpace.sRGB
        settings.showsCursor = false
        let leftOut = content.applications.filter { Self.staysOut($0.processID, $0.bundleIdentifier) }
        let filter = SCContentFilter(display: screen, excludingApplications: leftOut, exceptingWindows: [])
        let stream = SCStream(filter: filter, configuration: settings, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return stream
    }

    // MARK: What stays private

    /// The other apps that have a window on the screen, with their identifiers. Nil when the Mac is locked.
    @Sendable private static func newcomers(besides known: Set<pid_t>) -> [pid_t: String]? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let owners = Set(windows.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }).subtracting(known)
        return Dictionary(uniqueKeysWithValues: owners.map {
            ($0, NSRunningApplication(processIdentifier: $0)?.bundleIdentifier ?? "")
        })
    }

    /// Whether nobody but the person may see this app: Clear Dive itself, and password managers. These go by a name in
    /// the identifier, because one maker has several, such as "com.apple.Passwords" and "com.apple.Passwords.MenuBarExtra".
    static func staysOut(_ process: pid_t, _ identifier: String) -> Bool {
        let identifier = identifier.lowercased()
        return process == getpid() || passwordManagers.contains { identifier.contains($0) }
    }

    private static let passwordManagers = [
        "com.apple.passwords", "keychainaccess", "1password", "onepassword", "bitwarden", "lastpass", "dashlane",
        "keepass", "macpass", "strongbox", ".enpass", "nordpass", "proton.pass", "keepersecurity", "callpod", "roboform",
    ]

    // MARK: Looking

    func picture() -> Scene.Picture? {
        // The frame comes first, because a window that opens after it cannot be in it.
        let (frame, known, age) = state.withLock {
            ($0.end == nil ? $0.frame : nil, $0.known, ProcessInfo.processInfo.systemUptime - $0.lastSample)
        }
        guard let (image, area) = frame else { return nil }
        // A stream can fall silent without a word. Then its last picture shows what was there once.
        guard age < 0.5, CGDisplayIsActive(display) != 0, let newcomers = newcomers(known),
              !newcomers.contains(where: { Self.staysOut($0.key, $0.value) }) else {
            close(ActionError.stopped)
            return nil
        }
        return Self.jpeg(of: CIImage(cvPixelBuffer: image)).map {
            Scene.Picture(jpeg: $0, size: CVImageBufferGetDisplaySize(image), area: area)
        }
    }

    private static func jpeg(of image: CIImage) -> Data? {
        context.jpegRepresentation(
            of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
    }

    func settled(in region: CGRect?, within limit: Duration) async {
        // What has been still for a while already does not have to prove it again.
        let now = ProcessInfo.processInfo.systemUptime, start = now - Stillness.pause, end = now + limit / .seconds(1)
        while !Task.isCancelled {
            let wait = min(rest(in: region, since: start), end) - ProcessInfo.processInfo.systemUptime
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait), tolerance: .zero)
        }
    }

    func hasChanged(in region: CGRect?, since start: TimeInterval) -> Bool {
        state.withLock { $0.stillness.hasChanged(in: region, since: start) }
    }

    func hasChanged(around word: CGRect, since start: TimeInterval) -> Bool {
        state.withLock { $0.stillness.hasChanged(around: word, since: start) }
    }

    /// As far as it is known now.
    func rest(in region: CGRect?, since start: TimeInterval) -> TimeInterval {
        state.withLock { $0.stillness.rest(in: region, since: start) }
    }

    /// The newest frame as numbers, and the way from global points to its pixels.
    func look<Found>(_ body: (Pixels, CGAffineTransform) -> Found) -> Found? {
        guard let (image, area) = state.withLock({ $0.end == nil ? $0.frame : nil }) else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt32.self) else { return nil }
        let size = CVImageBufferGetDisplaySize(image)
        return body(Pixels(start, width: Int(size.width), height: Int(size.height), row: CVPixelBufferGetBytesPerRow(image) / 4),
                    CGAffineTransform(scaleX: size.width / area.width, y: size.height / area.height).translatedBy(x: -area.minX, y: -area.minY))
    }

    // MARK: What macOS sends

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        take(sample)
    }

    /// A start that fails is reported here too, because `startCapture` returns before macOS has tried.
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        state.withLock { $0.hasEndedByItself = true }
        close(error)
    }

    func take(_ sample: CMSampleBuffer) {
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]])?.first ?? [:]
        let before = state.withLock { state in
            state.lastSample = ProcessInfo.processInfo.systemUptime
            // Idle means that nothing has changed. Anything else without a picture means that the screen went dark.
            if sample.imageBuffer == nil, info[.status] as? Int != SCFrameStatus.idle.rawValue { state.frame = nil }
            return state.frame?.image
        }
        guard let image = sample.imageBuffer, let part = Self.rect(info[.screenRect]) else { return }
        // It is the whole display, wherever that lies beside the others.
        let area = CGRect(origin: CGDisplayBounds(display).origin, size: part.size)
        let drawn = (info[.dirtyRects] as? [Any] ?? []).compactMap(Self.rect)
        let changes = before.map { Self.changes(from: $0, to: image, in: drawn) } ?? []
        let size = CVImageBufferGetDisplaySize(image)
        let points = CGAffineTransform(a: area.width / size.width, b: 0, c: 0, d: area.height / size.height,
                                       tx: area.minX, ty: area.minY)
        state.withLock { state in
            state.frame = (image, area)
            for (drawn, changed) in changes {
                state.stillness.add(drawn: drawn.applying(points), changed: changed.applying(points),
                                    at: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    private static func rect(_ value: Any?) -> CGRect? {
        // The documentation says it is an NSValue.
        (value as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? (value as? NSValue)?.rectValue
    }

    /// What looks different inside the rectangles that macOS reports, all in pixels. It reports too much: a browser draws
    /// a strip as wide as the page again for a single letter, and windows that are cut out of the picture count as well.
    private static func changes(from old: CVPixelBuffer, to new: CVPixelBuffer,
                                in reported: [CGRect]) -> [(drawn: CGRect, changed: CGRect)] {
        CVPixelBufferLockBaseAddress(old, .readOnly)
        CVPixelBufferLockBaseAddress(new, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(old, .readOnly)
            CVPixelBufferUnlockBaseAddress(new, .readOnly)
        }
        guard let oldPixels = CVPixelBufferGetBaseAddress(old)?.assumingMemoryBound(to: UInt32.self),
              let newPixels = CVPixelBufferGetBaseAddress(new)?.assumingMemoryBound(to: UInt32.self) else { return [] }
        // The same in both, because they come from the same stream.
        let row = CVPixelBufferGetBytesPerRow(new) / 4
        let picture = CGRect(origin: .zero, size: CVImageBufferGetDisplaySize(new))
        return reported.compactMap { drawn in
            let part = drawn.integral.intersection(picture)
            guard !part.isEmpty else { return nil }
            let columns = Int(part.minX)..<Int(part.maxX)
            var changed = CGRect.null
            for y in Int(part.minY)..<Int(part.maxY) {
                let a = oldPixels + y * row, b = newPixels + y * row
                // Whole rows first, because most are the same and this is the fastest way to know.
                guard memcmp(a + columns.lowerBound, b + columns.lowerBound, columns.count * 4) != 0,
                      let first = columns.first(where: { a[$0] != b[$0] }),
                      let last = columns.last(where: { a[$0] != b[$0] }) else { continue }
                changed = changed.union(CGRect(x: first, y: y, width: last - first + 1, height: 1))
            }
            return changed.isNull ? nil : (drawn, changed)
        }
    }
}
