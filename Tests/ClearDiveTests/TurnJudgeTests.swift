import Foundation
import Testing
@testable import ClearDive

@Suite struct TurnJudgeTests {
    /// A voice of sorts: a buzz that gets louder and softer four times a second.
    private func buzz(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16_000)).map { i in
            let time = Double(i) / 16_000
            return Float(0.1 * (1 + sin(2 * .pi * 4 * time)) * (time * 120).truncatingRemainder(dividingBy: 1))
        }
    }

    @Test func isNeverSureWithoutAVoice() throws {
        let judge = try TurnJudge()
        #expect(judge.sure([]) < 0.1)
        #expect(judge.sure([Float](repeating: 0, count: 32_000)) < 0.1)
    }

    @Test func hearsOnlyTheLastSeconds() throws {
        let judge = try TurnJudge()
        let sound = buzz(seconds: 9) + [Float](repeating: 0, count: 6400)
        let answer = judge.sure(sound)
        #expect((0...1).contains(answer))
        #expect(judge.sure(Array(sound.suffix(TurnJudge.window))) == answer)
        #expect(judge.sure(buzz(seconds: 30) + sound) == answer)
    }
}
