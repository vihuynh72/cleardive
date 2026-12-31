import Foundation
import Testing
@testable import ClearDive

@Suite struct RecordingsTests {
    @Test func keepsSoundAndTextAndForgetsThemLater() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recordings = Recordings(folder: folder)
        recordings.keep([Float](repeating: 0.1, count: 1600), heard: ["scroll town", "scroll down"], outcome: "scroll")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count { $0.hasSuffix(".wav") } == 1)
        let text = try #require(files.first { $0.hasSuffix(".json") })
        #expect(try String(contentsOf: folder.appending(path: text), encoding: .utf8).contains("scroll town"))

        recordings.removeOld(before: .now.addingTimeInterval(-60))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        recordings.removeOld(before: .now.addingTimeInterval(60))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func isOffUntilSwitchedOn() {
        #expect(UserDefaults.standard.object(forKey: Recordings.setting) == nil)
        #expect(!Recordings().isOn)
    }
}
