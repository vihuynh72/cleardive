import DiveCore
import Foundation

/// Writes down what the AI did, one line for each step, in a file for each day. It stays on this Mac.
struct WorkLog {
    private struct Line: Encodable {
        let time: Date
        let request, what: String
    }

    var folder = URL.applicationSupportDirectory.appending(path: "Clear Dive/log")

    func write(_ event: Pilot.Event, for request: String) {
        let day = Date.now.formatted(.iso8601.year().month().day())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let line = try? encoder.encode(Line(time: .now, request: request, what: "\(event)")) else { return }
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
