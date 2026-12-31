import DiveCore
import Foundation
import Testing
@testable import ClearDive

@MainActor @Suite struct VoiceCheckTests {
    @Test func keepsScoreAndRecordings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let check = try VoiceCheck(apps: Apps(), folder: folder)
        guard case .reading("Scroll down", "", _) = check.state() else { Issue.record("nothing to read"); return }

        #expect(try check.hear("Skroll down.", again: "Scroll down", command: .scroll(.down, .normal),
                               sound: [Float](repeating: 0.1, count: 16_000)))
        #expect(try !check.hear("Scroll.", again: nil, command: nil, sound: []))
        while !check.isOver { _ = try check.hear("No.", again: "No", command: nil, sound: []) }
        guard case .did(let score, _, _) = check.state() else { Issue.record("no score"); return }
        #expect(score.hasPrefix("1 of "))

        let saved = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        #expect(saved.count { $0.hasSuffix(".wav") } == 1)
        let results = try #require(saved.first { $0.hasSuffix("results.json") })
        let list = try JSONDecoder().decode([VoiceCheck.Result].self, from: Data(contentsOf: folder.appending(path: results)))
        #expect(list.prefix(2).map(\.isRight) == [true, false])
    }

    @Test func everyCommandInTheListIsUnderstoodWhenHeardWell() {
        for (say, means) in ReadAloud.commands {
            #expect(CommandMatcher.match(say, isApp: { !$0.lowercased().hasPrefix("the ") }) == means, "\"\(say)\"")
        }
    }
}
