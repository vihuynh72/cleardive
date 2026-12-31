import DiveCore
import Foundation
import Testing
@testable import ClearDive

@Suite final class PastRequestTests {
    private let log = WorkLog(folder: FileManager.default.temporaryDirectory.appending(path: "requests-\(UUID())"))

    deinit { try? FileManager.default.removeItem(at: log.folder) }

    @Test func aRequestIsReadBackWithItsSteps() {
        // Misheard, corrected, and corrected again by the person in the middle of the work.
        for event in [.looking(1), .heard("open the top story"), .doing("Clicking A", careful: false), .steppedBack()] as [Pilot.Event] {
            log.write(event, for: "open the tub story")
        }
        for event in [.doing("Clicking \"B\"", careful: true), .asking("Which one?", ["This", "That"]), .finished("It's open\nand long")] as [Pilot.Event] {
            log.write(event, for: "no, the second one")
        }
        // Nothing came of this one, and the last one was asked for twice.
        log.write(.ignored, for: "so I said to him")
        log.write(.failed("It is gone"), for: "no, the second one")
        let requests = log.today()
        #expect(requests.map(\.words) == ["open the top story", "no, the second one", "no, the second one"])
        #expect(requests.map(\.steps) == [["Clicking A"], ["Clicking \"B\"", "Which one?"], []])
        #expect(requests.map(\.end?.text) == [nil, "It's open\nand long", "It is gone"])
        let (start, end) = (requests[1].time.clock, requests[1].end?.time.clock ?? "")
        #expect(requests[1].text == """
            \(start.padding(toLength: 7, withPad: " ", startingAt: 0))“no, the second one”
                   Clicking "B"
                   Which one?
            \(end.padding(toLength: 7, withPad: " ", startingAt: 0))It's open
                   and long
            """)
    }

    /// The log begins a new file at midnight in Greenwich, which can be in the middle of the day here.
    @Test func todayBeginsAtMidnightHere() throws {
        let midnight = Calendar.current.startOfDay(for: .now), times = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        try FileManager.default.createDirectory(at: log.folder, withIntermediateDirectories: true)
        var files: [String: String] = [:]
        for hour in [-1, 0.5, 11, 22] {
            let time = midnight.addingTimeInterval(hour * 3600), day = time.formatted(.iso8601.year().month().day())
            files[day, default: ""] += #"{"time":"\#(time.formatted(times))","request":"\#(hour)","what":"finished(\"x\")"}"# + "\n"
        }
        for (day, text) in files { try text.write(to: log.folder.appending(path: "\(day).jsonl"), atomically: true, encoding: .utf8) }
        #expect(log.today(midnight.addingTimeInterval(22.5 * 3600)).map(\.words) == ["0.5", "11.0", "22.0"])
    }
}
