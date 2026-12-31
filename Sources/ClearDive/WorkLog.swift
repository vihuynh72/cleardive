import DiveCore
import Foundation

/// Writes down what the AI did, one line for each step, in a file for each day. It stays on this Mac, and is gone after two weeks.
struct WorkLog {
    private struct Line: Encodable {
        /// With milliseconds, because a request is done within one or two seconds.
        let time: String
        let request, what: String
    }

    var folder = URL.applicationSupportDirectory.appending(path: "Clear Dive/log")

    func removeOld(before day: Date = .now - 14 * 86_400) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "jsonl" && file.lastPathComponent < day.formatted(.iso8601.year().month().day()) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func write(_ event: Pilot.Event, for request: String) { write("\(event)", for: request) }

    func write(_ what: String, for request: String) {
        let day = Date.now.formatted(.iso8601.year().month().day())
        let time = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        guard let line = try? JSONEncoder().encode(Line(time: time, request: request, what: what)) else { return }
        let file = folder.appending(path: "\(day).jsonl")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data("\n".utf8))
    }
}
