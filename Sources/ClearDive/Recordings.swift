import AVFoundation
import DiveCore

/// Keeps what was said to the app, so that somebody can find out why it was misheard. Off until it is switched on,
/// only on this Mac, and gone after three days.
struct Recordings {
    private struct Entry: Codable {
        let time: Date
        let sound: String
        /// What each recognizer heard, the main one first.
        let heard: [String]
        let outcome: String
    }

    static let setting = "keepsRecordings"

    var folder = URL.applicationSupportDirectory.appending(path: "Clear Dive/heard")
    var isOn: Bool { UserDefaults.standard.bool(forKey: Self.setting) }

    func keep(_ sound: [Float], heard: [String], outcome: String, at time: Date = .now) {
        removeOld()
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let name = format.string(from: time)
        let entry = Entry(time: time, sound: name + ".wav", heard: heard, outcome: outcome)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try SpeechConverter.write(sound, to: folder.appending(path: entry.sound))
            try encoder.encode(entry).write(to: folder.appending(path: name + ".json"))
        } catch {
            // A recording that cannot be kept must never get in the way of the request itself.
        }
    }

    func removeOld(before time: Date = .now.addingTimeInterval(-3 * 24 * 3600)) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for file in files {
            let made = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
            if let made, made < time { try? FileManager.default.removeItem(at: file) }
        }
    }
}
