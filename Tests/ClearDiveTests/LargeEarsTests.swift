import Foundation
import Testing
@testable import ClearDive

/// Downstroke, with a pretend model that gets the whole question.
private final class PretendPort: @unchecked Sendable {
    let name = "dev.vihuynh72.cleardive.test.\(UUID().uuidString)"
    private let port: CFMessagePort

    /// `answer` runs on a thread of its own and can keep it waiting.
    init(_ answer: @escaping (Data) -> String?) {
        let box = Unmanaged.passRetained(answer as AnyObject)
        var context = CFMessagePortContext(version: 0, info: box.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        port = CFMessagePortCreateLocal(nil, name as CFString, { _, _, question, box in
            let answer = Unmanaged<AnyObject>.fromOpaque(box!).takeUnretainedValue() as! (Data) -> String?
            return answer(question! as Data).map { Unmanaged.passRetained(Data($0.utf8) as CFData) }
        }, &context, nil)
        CFMessagePortSetDispatchQueue(port, DispatchQueue(label: "PretendPort"))
    }

    deinit { CFMessagePortInvalidate(port) }
}

/// One after the other, because who asks waits behind everybody else who does.
@Suite(.serialized) struct LargeEarsTests {
    private func read(_ count: Int, _ name: String) async -> String {
        await LargeEars(name: name).read([Float](repeating: 0.5, count: count)) { "small" }
    }

    @Test func theLargeOneGetsTheSoundAndItsTextCounts() async {
        let port = PretendPort { $0 == Data([1, 0, 0x40, 0, 0x80, 0xFF, 0x7F]) ? "Café, please" : "wrong" }
        #expect(await LargeEars(name: port.name).read([0.5, -1, 1]) { "small" } == "Café, please")
    }

    /// The sentence that is being spoken comes right behind it.
    @Test func itIsWokenWithoutASound() async {
        let port = PretendPort { $0 == Data([1]) ? "" : "\($0.count)" }, large = LargeEars(name: port.name)
        large.getReady()
        #expect(await large.read([0.5, 1]) { "small" } == "5")
    }

    @Test func theSmallOneReadsWhenItCannot() async {
        #expect(await read(1, "dev.vihuynh72.cleardive.test.nobody") == "small")
        for answer in [nil, ""] {
            let port = PretendPort { _ in answer }
            #expect(await read(1, port.name) == "small")
        }
    }

    @Test func itWaitsNoLongerThanTheLimit() async {
        let free = DispatchSemaphore(value: 0), port = PretendPort { _ in free.wait(); return "late" }
        defer { for _ in 0..<2 { free.signal() } }
        // The second question waits behind the first one, which still has no answer.
        for _ in 0..<2 {
            let time = await ContinuousClock().measure { #expect(await read(1600, port.name) == "small") }
            #expect(time < .seconds(0.9))
        }
    }

    @Test func aMinuteFitsIntoOneQuestion() async {
        let port = PretendPort { "\($0.count)" }
        #expect(await read(960_000, port.name) == "1920001")
    }

    @Test func everybodyGetsTheirOwnAnswer() async {
        let port = PretendPort { question in
            Thread.sleep(forTimeInterval: 0.02)
            return "\(question.count)"
        }
        async let one = read(1, port.name), two = read(2, port.name)
        #expect(await [one, two] == ["3", "5"])
    }
}
