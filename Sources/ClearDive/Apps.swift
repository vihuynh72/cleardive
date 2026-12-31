import AppKit
import DiveCore
import UniformTypeIdentifiers

/// Opens apps and well-known sites by name, and remembers which app was in front before.
@MainActor
final class Apps {
    /// An app under one of the names that people know it by.
    private struct Named: Equatable, Sendable {
        let name: String, url: URL
        static func == (a: Self, b: Self) -> Bool { a.url == b.url }
    }

    private var names = AppNames<Named>([])
    private var front: URL?
    private var before: URL?

    init() {
        take(Self.read())
        front = NSWorkspace.shared.frontmostApplication?.bundleURL
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let url = app?.bundleURL
            MainActor.assumeIsolated { self?.cameToFront(url) }
        }
    }

    /// All names of all apps.
    private(set) var all: [String] = []

    /// Those that are open now, as the Dock shows them.
    var open: [String] { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName) }

    func has(_ name: String) -> Bool { find(name) != nil }

    func fullName(of name: String) -> String? { find(name)?.name }

    /// An app goes before a site of the same name.
    private func find(_ name: String) -> Named? { names[name] ?? Site(name).map { Named(name: $0.name, url: $0.address) } }

    @discardableResult
    func open(_ name: String) async throws -> NSRunningApplication {
        guard let found = find(name) else { throw ActionError.refused("There is no app called \"\(name)\".") }
        return try await found.url.isFileURL ? show(found.url) : visit(found.url)
    }

    /// In the browser that is in front, or else in the one that opens links on this Mac.
    func visit(_ page: URL) async throws -> NSRunningApplication {
        let workspace = NSWorkspace.shared
        if let front = workspace.frontmostApplication?.bundleURL, workspace.urlsForApplications(toOpen: page).contains(front) {
            return try await workspace.open([page], withApplicationAt: front, configuration: .init())
        }
        return try await workspace.open(page, configuration: .init())
    }

    /// The document at a path, such as "~/Downloads/plan.pdf". Nil for programs, scripts and installers: what is on the screen can
    /// talk a model into opening one. Only the name is looked at, because macOS asks the person before an app may see more.
    static func document(at path: String) -> URL? {
        guard path.hasPrefix("/") || path.hasPrefix("~/") else { return nil }
        let file = URL(filePath: (path as NSString).expandingTildeInPath)
        let kinds: [UTType] = [.compositeContent, .text, .image, .audiovisualContent, .spreadsheet, .presentation, .epub, .calendarEvent]
        guard let type = UTType(filenameExtension: file.pathExtension), !type.conforms(to: .script) else { return nil }
        return kinds.contains(where: type.conforms) ? file : nil
    }

    /// In the app that opens such documents on this Mac.
    func show(document: URL) async throws -> NSRunningApplication { try await NSWorkspace.shared.open(document, configuration: .init()) }

    /// Makes a text a document and opens it: a page in the browser that is in front, and anything else in its own app.
    func make(_ name: String, of text: String) async throws -> NSRunningApplication {
        let file = try Self.write(text, as: name)
        return try await file.pathExtension.lowercased() == "html" ? visit(file) : show(document: file)
    }

    /// An older one of the same name goes to the Trash.
    static func write(_ text: String, as name: String, in folder: URL = Project.made) throws -> URL {
        guard let file = document(at: folder.appending(path: (name as NSString).lastPathComponent).path),
              let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .text) || type.conforms(to: .calendarEvent) else {
            throw ActionError.refused("\"\(name)\" is no name for a text, such as plan.html, plan.csv or plan.md.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func openLast() async throws {
        guard let before else { throw ActionError.refused("No other app has been in front yet.") }
        _ = try await show(before)
    }

    /// Reads the folders again, for apps that were added or removed.
    func refresh() {
        Task { take(await Task.detached { Self.read() }.value) }
    }

    private func take(_ found: [Named]) {
        // Some run from another folder.
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { app in
            app.bundleURL.flatMap { url in app.localizedName.map { Named(name: $0, url: url) } }
        }
        let apps = running + found
        names = AppNames(apps.map { ($0.name, $0) })
        all = Set(apps.map(\.name)).sorted()
    }

    nonisolated private static func read() -> [Named] {
        let files = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        let found = folders.flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }.map { "\(folder)/\($0)" }
        }
        let apps = (found + ["/System/Library/CoreServices/Finder.app"]).map { URL(fileURLWithPath: $0) }
        // The menu bar and the Finder can each show another name than the file has. The file's own name counts most.
        let others = apps.flatMap { url in
            let about = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
            return ["CFBundleDisplayName", "CFBundleName"].compactMap { about?[$0] as? String }.map { name in
                // Some begin with a sign that nobody can see.
                Named(name: String(String.UnicodeScalarView(name.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint })), url: url)
            }
        }
        return others + apps.map { Named(name: $0.deletingPathExtension().lastPathComponent, url: $0) }
    }

    private func cameToFront(_ app: URL?) {
        guard let app, app != front, app != Bundle.main.bundleURL else { return }
        before = front
        front = app
    }

    /// Through Launch Services, because macOS lets an app in the background bring up others only this way.
    private func show(_ app: URL) async throws -> NSRunningApplication {
        try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}
