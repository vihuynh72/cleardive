import DiveCore
import Foundation
import Testing
@testable import ClearDive

extension ServerTests {
    @Suite struct ScoutTests {
        private let key = "not-a-real-key"
        private func scout(_ name: String) throws -> Scout {
            Scout(provider: try #require(Provider.all.first { $0.name == name }), key: key, session: PretendServer.session)
        }
        private func serve(_ answers: [String: [PretendServer.Answer]]) {
            PretendServer.answers.withLock { $0 = answers }
            PretendServer.asked.withLock { $0 = [] }
        }
        private func says(_ text: String) -> PretendServer.Answer { .init(text: "data: {\"choices\":[{\"delta\":{\"content\":\"\(text)\"},\"finish_reason\":\"stop\"}]}\n\n") }

        @Test func listsWhatAKeyCanUse() async throws {
            // Groq says no more than the names. The second list is the public one.
            serve(["/openai/v1/models": [.init(text: #"{"data":[{"id":"whisper-large-v3"},{"id":"gpt-oss-20b"},{"id":"new"},{"id":"qwen/qwen3.8-27b"}]}"#)],
                   "/api/v1/models": [.init(text: #"{"data":[{"id":"openai/gpt-oss-20b","architecture":{"input_modalities":["text"]}}]}"#)]])
            let groq = try scout("Groq"), models = try await groq.models()
            #expect(models?.map(\.model) == ["qwen/qwen3.8-27b", "new", "gpt-oss-20b"] && models?.last?.isBlind == true && models?.first.map(groq.isPick) == true)
            #expect(PretendServer.asked.withLock { $0.map { $0.headers?["Authorization"] } } == ["Bearer \(key)", nil])
            serve(["/v1/models": [.init(text: #"{"data":[{"id":"gpt-6-luna"},{"id":"gpt-6.1-terra-2026-12-01"},{"id":"sora"}]}"#)]])
            #expect(try await scout("OpenAI").models()?.map(\.name) == ["GPT-6 Luna", "GPT-6.1 Terra"])
            // Together sends the bare list, and some servers have none.
            serve(["/v1/models": [.init(text: #"[{"id":"org/a"}]"#), .init(status: 404)]])
            #expect(try await scout("Together").models()?.map(\.name) == ["a"])
            #expect(try await scout("Together").models() == nil)
        }

        @Test func aWrongKeyIsNotRepeated() async throws {
            let list = PretendServer.Answer(text: #"{"data":[]}"#)
            for (name, path, status, error) in [
                ("Google Gemini", "/v1beta/openai/models", 400, .missing("Google Gemini does not accept this key")),
                // Its list is there for everybody.
                ("OpenRouter", "/api/v1/key", 401, .missing("OpenRouter does not accept this key")),
                ("Mistral", "/v1/models", 503, .failed("Mistral is too busy now. Try again in a minute")),
                ("Mistral", "/elsewhere", 200, .failed("Mistral does not answer")),
            ] as [(String, String, Int, DriverError)] {
                serve([path: [.init(status: status, text: "Incorrect key: \(key)")], "/api/v1/models": [list]])
                await #expect(throws: error) { try await scout(name).models() }
            }
        }

        @Test func triesAModelBeforeItIsTaken() async throws {
            let groq = try scout("Groq"), path = "/openai/v1/chat/completions"
            let engine = Engine(name: "Q", kind: .server, address: groq.provider.address, model: "q", effort: "none")
            serve([path: [says("click #1")]])
            var trial = try await groq.attempt(engine)
            #expect(trial.engine == engine && trial.seconds != nil)
            #expect(PretendServer.asked.withLock { $0[0].body.contains("data:image/jpeg;base64,") && $0[0].body.contains("The person said: click Save") })
            serve([path: [says("Sure! I have clicked the button for you.")]])
            #expect(try await groq.attempt(engine).seconds == nil)
            // It refuses this level of thinking, and then pictures at every level.
            serve([path: [.init(status: 400), says("click #1")]])
            #expect(try await groq.attempt(engine).engine.effort == "low")
            serve([path: [.init(status: 400), .init(status: 400), .init(status: 400), says("click #1")]])
            trial = try await groq.attempt(engine)
            #expect(trial.engine.isBlind == true && trial.seconds != nil)
            #expect(PretendServer.asked.withLock { !$0.last!.body.contains("image_url") && $0.last!.body.contains("is not shown") })
            serve([path: [.init(status: 401, text: key)]])
            await #expect(throws: DriverError.missing("Groq does not accept the key. Add a new one in the menu, under Model.")) { try await groq.attempt(engine) }
            #expect(PretendServer.asked.withLock { $0.count } == 1)
        }

        @Test func thinksLongerAndReadsParts() async throws {
            serve(["/v1/chat/completions": [.init(text: #"data: {"choices":[{"delta":{"content":[{"type":"thinking","thinking":[]},{"type":"text","text":"First"}]},"finish_reason":"stop"}]}"# + "\n")]])
            let engine = Engine(name: "Q", kind: .server, address: URL(string: "https://api.together.ai/v1")!, model: "q", effort: "none")
            let driver = ChatDriver(engine, key, PretendServer.session, { true }, Prompt.advice), request = driver.request([])
            #expect(try await driver.look("How?", picture: nil).reduce("", +) == "First")
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(request.timeoutInterval == 300 && body.contains("You advise a quick model") && body.contains(#""reasoning":{"enabled":false}"#) && !body.contains("reasoning_effort"))
        }
    }
}
