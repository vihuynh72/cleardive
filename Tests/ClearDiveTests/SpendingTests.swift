import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

extension ServerTests {
    @Suite final class SpendingTests {
        private let name = "app.cleardive.tests.\(UUID())", end = #"{"choices":[{"delta":{"content":"look"},"finish_reason":"stop"}]}"#
        deinit { UserDefaults.standard.removePersistentDomain(forName: name) }
        private func spending(_ day: String = "2027-01-31") throws -> Spending { try Spending(UserDefaults(suiteName: name)!, now: { [date = Date("\(day)T12:00:00Z", strategy: .iso8601)] in date }) }
        private func driver(_ provider: String, _ spending: Spending, _ prices: [Price]? = nil) -> ChatDriver {
            let address = Provider.all.first { $0.name == provider }?.address ?? URL(string: "http://localhost:8080/v1")!
            let engine = provider == "Claude API" ? Engine.claude(.claudeAPI)[0] : Engine(name: "m", kind: .server, address: address, model: "m", prices: prices)
            return ChatDriver(engine, "not-a-real-key", PretendServer.session, { true }, Prompt.system, spending)
        }
        private func ask(_ driver: ChatDriver, _ events: String...) async throws {
            let answer = PretendServer.Answer(text: events.map { "data: \($0)\n" }.joined())
            PretendServer.answers.withLock { all in all = Dictionary(uniqueKeysWithValues: ["/v1/messages", "/v1/chat/completions", "/api/v1/chat/completions", "/openai/v1/chat/completions"].map { ($0, [answer]) }) }
            _ = try await driver.look("Hello", picture: nil).reduce("", +)
        }

        @Test func countsWhatEachServerReports() async throws {
            let prices = [Price(1, cached: 0.1, 10), Price(from: 2_000_000, 2, 20)], counts = #""prompt_tokens":1000000,"completion_tokens":100000"#
            let servers: [(String, [Price]?, String, String)] = [
                ("OpenRouter", nil, #""usage":{"cost":0.25,"cost_details":{"upstream_inference_cost":null}}"#, "$0.25"), ("xAI", nil, #""usage":{"cost_in_usd_ticks":5000000000}"#, "$0.50"),
                ("Mistral", prices, #""usage":{\#(counts),"prompt_tokens_details":{"cached_tokens":500000}}"#, "$1.55"), ("Groq", prices, #""x_groq":{"usage":{\#(counts)}}"#, "$2.00"),
                ("Mistral", prices, #""usage":{"prompt_tokens":2000000,"completion_tokens":0,"total_tokens":2100000}"#, "$6.00"), ("Mistral", nil, #""usage":{\#(counts)}"#, "about $6.00"),
                ("Mistral", [Price(0, 0)], #""usage":{\#(counts)}"#, "$0.00"), ("this Mac", nil, #""usage":{\#(counts)}"#, "$0.00"), ("Claude API", nil, #""message":{"usage":{"input_tokens":100000,"cache_read_input_tokens":1000000,"cache_creation_input_tokens":400000}},"usage":{"output_tokens":100000}"#, "$2.30"),
            ]
            for (i, (provider, prices, usage, sum)) in servers.enumerated() {
                let spending = try spending("20\(30 + i)-01-31")
                try await ask(driver(provider, spending, prices), end, "{\(usage)}")
                #expect(spending.standing == "\(sum) of $10")
            }
            // Nothing reported, or cut off: what was sent and written is counted, as a guess.
            let sum = try spending()
            try await ask(driver("Mistral", sum, [Price(1000, 1000)]), end)
            #expect(sum.standing.hasPrefix("about $") && sum.standing != "about $0.00 of $10")
        }

        @Test func stopsBeforeTheNextQuestionAtTheCap() async throws {
            let spending = try spending(), paid = driver("OpenRouter", spending), told = Mutex<[String]>([])
            spending.onNear.withLock { $0 = { text in told.withLock { $0.append(text) } } }
            for cost in [7.5, 1, 1, 1] { try await ask(paid, end, #"{"usage":{"cost":\#(cost)}}"#) }
            PretendServer.asked.withLock { $0 = [] }
            await #expect(throws: DriverError.limit("Your keys have cost $10.50 of $10 this month, so the cap is reached, but Claude on your plan or a model on this Mac goes on for free")) { try await ask(paid, end) }
            #expect(PretendServer.asked.withLock { $0.isEmpty } && told.withLock { $0 } == ["Your keys have cost $8.50 of $10 this month"])
            try await ask(driver("OpenRouter", spending, [Price(0, 0)]), end)
            #expect([25, 50, 5].map { _ in spending.nextCap(); return String(spending.standing.dropFirst(11)) } == ["25", "50", "5"])
            #expect(try self.spending().standing == "$10.50 of $5" && self.spending("2027-02-02").standing == "$0.00 of $5")
        }

        @Test func aTrialCountsAtThePriceOfItsHost() async throws {
            let hosts = [("Cheap", "cheap", 1), ("Groq", "groq", 3), ("Groq", "groq/fast", 9)].map { #"{"provider_name":"\#($0)","tag":"\#($1)","pricing":{"prompt":"0.00000\#($2)","completion":"0.00001"}}"# }
            let spending = try spending(), answer = #"data: {"choices":[{"delta":{"content":"click #1"},"finish_reason":"stop"}],"usage":{"prompt_tokens":1000000,"completion_tokens":0}}"# + "\n"
            PretendServer.answers.withLock { $0 = ["/api/v1/models/org/m/endpoints": [.init(text: #"{"data":{"endpoints":[\#(hosts.joined(separator: ","))]}}"#)], "/openai/v1/chat/completions": [.init(text: answer)]] }
            let trial = try await Scout(provider: Provider.all[2], key: nil, session: PretendServer.session, spending: spending).attempt(Engine(name: "m", kind: .server, address: Provider.all[2].address, model: "m", listed: "org/m"))
            #expect(trial.engine.prices == [Price(3, 10)] && spending.standing == "$3.00 of $10")
        }
    }
}
