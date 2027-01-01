import DiveCore
import Foundation

/// One request from the log: what was said, what was done for it, and how it ended.
struct PastRequest {
    let time: Date, heard: String
    /// Corrected where it was misheard.
    var words: String
    var steps: [String] = []
    /// Nil when it was stopped, or still goes on.
    var end: (time: Date, text: String)?
    var hasWorked = true

    /// With the times in a column of their own.
    var text: String {
        let lines = [(time.clock, "“\(words)”")] + steps.map { ("", $0) } + [end].compactMap { $0.map { ($0.time.clock, $0.text) } }
        return lines.map { time, text in
            time.padding(toLength: 7, withPad: " ", startingAt: 0) + text.replacing("\n", with: "\n       ")
        }.joined(separator: "\n")
    }
}

extension Date {
    /// Such as 3:41.
    var clock: String { formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) }
    /// Such as 2026-12-31, by the calendar here. In Greenwich an evening in America is already the next day.
    var day: String { formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
}

extension WorkLog {
    private struct Entry: Decodable { let time, request, what: String }

    /// What was asked for since midnight and led to something, oldest first.
    func today(_ now: Date = .now) -> [PastRequest] {
        let midnight = Calendar.current.startOfDay(for: now), times = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let decoder = JSONDecoder(), event = #/(\w+)\(("(?:[^"\\]|\\.)*")/#
        var requests: [PastRequest] = []
        // A file is for a day in Greenwich, so today can lie in two of them.
        for day in Set([midnight, now].map { $0.formatted(.iso8601.year().month().day()) }).sorted() {
            let lines = (try? Data(contentsOf: folder.appending(path: "\(day).jsonl")))?.split(separator: UInt8(ascii: "\n")) ?? []
            for entry in lines.compactMap({ try? decoder.decode(Entry.self, from: $0) }) {
                guard let time = try? times.parse(entry.time), time >= midnight,
                      let (_, name, quoted) = entry.what.prefixMatch(of: event)?.output else { continue }
                // The log writes a text the way Swift does. JSON knows all of that but the mark before an apostrophe.
                let text = (try? decoder.decode(String.self, from: Data(quoted.replacing("\\'", with: "'").utf8))) ?? String(quoted)
                if requests.last?.heard != entry.request || requests.last?.end != nil {
                    requests.append(PastRequest(time: time, heard: entry.request, words: entry.request))
                }
                switch name {
                case "heard": requests[requests.count - 1].words = text
                case "saying", "doing", "asking": requests[requests.count - 1].steps.append(text)
                case "finished", "failed":
                    requests[requests.count - 1].end = (time, text.isEmpty ? "Done" : text)
                    requests[requests.count - 1].hasWorked = name == "finished"
                default: break
                }
            }
        }
        return requests.filter { !$0.steps.isEmpty || $0.end != nil }
    }
}
