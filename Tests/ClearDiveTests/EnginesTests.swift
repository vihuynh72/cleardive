import AppKit
import DiveCore
import Synchronization
import Testing
@testable import ClearDive

private extension Engines {
    func addServer(at address: String, model: String, key: String) throws {
        try add(Engine(name: model.components(separatedBy: "/").last!, kind: .server, address: Self.place(address), model: model), key: key)
    }
}

extension ServerTests {
    @MainActor @Suite(.onAScreen) final class EnginesTests {
        private final class Memory: UserDefaults {
            private var kept: [String: Data] = [:]
            override func data(forKey key: String) -> Data? { kept[key] }
            override func set(_ value: Any?, forKey key: String) { kept[key] = value as? Data }
        }

        private final class PretendSource: DriverSource {
            let engine: Engine, isReady = Mutex(false)
            init(_ engine: Engine) { self.engine = engine }
            func warmUp() async { isReady.withLock { $0 = true } }
            func next() async throws -> any Driver { throw DriverError.missing("") }
        }

        private final class PretendEngines: Engines {
            override func makeSource(_ engine: Engine) -> any DriverSource { PretendSource(engine) }
        }

        private let memory = Memory(), keychain = Keychain(service: "app.cleardive.tests.\(UUID())"), picture = Data("a picture".utf8)
        private let example = "https://api.example.com/v1"
        deinit { for provider in ["Claude API", "OpenAI", "api.example.com", "localhost:8080"] { keychain.delete(provider) } }

        /// The way they are after a start of the app.
        private func engines() -> Engines { PretendEngines(defaults: memory, keychain: keychain, thisMac: PretendServer.session) }

        /// Takes no requests, so the test ends for whoever uses it.
        private let nobody = { let session = URLSession(configuration: .ephemeral); session.invalidateAndCancel(); return session }()

        @Test func keepsOneKeyForEachProvider() throws {
            for (key, provider) in [("first", "OpenAI"), ("second", "OpenAI"), ("", "OpenAI"), ("other", "Claude API")] {
                try keychain.save(key, for: provider)
            }
            #expect(keychain.key(for: "OpenAI") == "second" && keychain.key(for: "Claude API") == "other")
            keychain.delete("OpenAI")
            #expect(!keychain.has("OpenAI") && keychain.key(for: "OpenAI") == nil && keychain.has("Claude API"))
        }

        /// A hard question holds the text of the screen, so it goes only to somebody who may see that.
        @Test func somebodyElseCanThinkAboutHardParts() async throws {
            let engines = engines()
            #expect(engines.thinker.name == "Opus 5.6" && engines.thinkers.allSatisfy { $0.kind == .claudePlan })
            try engines.addServer(at: example, model: "big", key: "not-a-real-key")
            let big = engines.chosen
            #expect(engines.thinker == big)
            engines.toggleSight()
            try engines.choose(try #require(engines.named("haiku")))
            engines.pickedThinker = big
            #expect(self.engines().thinker == big && engines.thinkers.last == big)
            let talk = try await engines.makeThinker(effort: "high").next()
            #expect(talk.isRunning)
            // Without its key it may think no more, and it does not get the next question either.
            engines.removeKey(for: big.provider)
            #expect(engines.thinker.name == "Opus 5.6" && engines.pickedThinker == nil && !talk.isRunning)
            try engines.addServer(at: example, model: "big", key: "")
            try engines.choose(try #require(engines.named("haiku")))
            engines.pickedThinker = big
            #expect(engines.thinker.name == "Opus 5.6")
        }

        @Test func aSwitchCountsAtOnceAndStays() async throws {
            let engines = engines()
            // Without its key a model is not chosen.
            let luna = try #require(engines.named("GPT"))
            #expect(throws: luna.missingKey) { try engines.choose(luna) }
            #expect((engines.source as? PretendSource)?.engine.model == "claude-sonnet-5-6")
            try engines.choose(try #require(engines.named("haiku")))
            let source = try #require(engines.source as? PretendSource)
            for _ in 0..<1000 where !source.isReady.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
            #expect(source.engine.model == "claude-haiku-5-5" && source.isReady.withLock { $0 })
            #expect(self.engines().chosen == engines.chosen)
        }

        @Test func aServerGetsItsOwnKeyAndPicturesOnlyWhileItMay() async throws {
            PretendServer.answers.withLock { $0 = [:] }
            let engines = Engines(defaults: memory, keychain: keychain, thisMac: nobody, elsewhere: PretendServer.session)
            try engines.addServer(at: example, model: "big", key: "key of the example")
            // The conversation goes on while the person gives their word and takes it back.
            let driver = try await engines.source.next()
            for may in [false, true, false] {
                if engines.maySeeScreen != may { engines.toggleSight() }
                _ = try? await driver.look("Hello", picture: picture).reduce("", +)
                let sent = PretendServer.asked.withLock { $0.last! }
                #expect(sent.body.contains(picture.base64EncodedString()) == may)
                #expect(sent.headers?["Authorization"] == "Bearer key of the example")
            }
            // It never got an answer, and nothing that goes along may be empty.
            #expect(PretendServer.asked.withLock { $0.last!.body.contains(#"{"content":"look","role":"assistant"}"#) })
        }

        @Test func offersWhatRunsOnThisMacAndCanSee() async throws {
            PretendServer.answers.withLock { $0 = [
                "/api/tags": #"{"models":[{"name":"a:8b"},{"name":"b:latest"},{"name":"c"},{"name":"d","remote_host":"far"}]}"#,
                #"/api/show {"model":"a:8b"}"#: #"{"capabilities":["vision"],"thinking":{"values":["high","low"]}}"#,
                #"/api/show {"model":"b:latest"}"#: #"{"capabilities":["completion","vision"]}"#,
                #"/api/show {"model":"c"}"#: #"{"capabilities":["completion"]}"#,
                #"/api/show {"model":"d"}"#: #"{"capabilities":["vision"]}"#,
                "/api/v1/models": """
                    {"models":[{"key":"x/e","display_name":"E","capabilities":{"vision":true}},{"key":"f"},
                    {"key":"g","capabilities":{"vision":true,"reasoning":{"default":"on"}}}]}
                    """,
            ].mapValues { [.init(text: $0)] } }
            let engines = engines()
            #expect(await engines.refresh())
            let local = engines.all.filter(\.isOnThisMac)
            #expect(local.map(\.name) == ["a:8b", "b", "E"] && local.map(\.effort) == ["low", "none", nil])
            #expect(await !engines.refresh() && engines.idle.isEmpty)
            // The one in use stays in the list when its server is not running.
            try engines.choose(local[0])
            #expect(self.engines().all.last == local[0])
            #expect(URLSession.thisMac.configuration.connectionProxyDictionary?.isEmpty == true)
            PretendServer.answers.withLock { $0 = ["/api/tags": [.init(text: #"{"models":[]}"#)]] }
            #expect(await engines.refresh() && engines.idle == ["Ollama"])
        }

        @Test func asksOllamaForRoomAndSendsNoOldLists() async throws {
            PretendServer.answers.withLock { $0 = ["/api/chat": [.init(text: """
                {"message":{"role":"assistant","content":"","thinking":"Hm."},"done":false}
                {"message":{"role":"assistant","content":"click #12"},"done":false}
                {"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}\n
                """)]] }
            PretendServer.asked.withLock { $0 = [] }
            let engine = Engine(name: "G", kind: .server, address: URL(string: "http://localhost:11434/v1")!, model: "g", effort: "none")
            let source = Engines(defaults: memory, keychain: keychain, thisMac: PretendServer.session, elsewhere: nobody).makeSource(engine)
            for _ in 0..<3 { await source.warmUp() }
            #expect(PretendServer.asked.withLock { $0.count } == 1)
            let driver = try #require(try await source.next() as? ChatDriver)
            for look in ["Controls:\n1 link Home\n12 button Send\nThe person said: Send it", "Controls:\n1 link Back"] {
                #expect(try await driver.look(look, picture: picture).reduce("", +) == "click #12")
            }
            let sent = PretendServer.asked.withLock { Data($0.last!.body.utf8) }
            #expect(try JSONSerialization.jsonObject(with: sent) as? NSDictionary == [
                "model": "g", "stream": true, "think": false, "options": ["num_ctx": 16_384], "truncate": false, "shift": false,
                "messages": [
                    ["role": "system", "content": Prompt.system],
                    ["role": "user", "content": "Controls:\n12 button Send\nThe person said: Send it\n(This picture is not shown.)"],
                    ["role": "assistant", "content": "click #12"],
                    ["role": "user", "content": "Controls:\n1 link Back", "images": [picture.base64EncodedString()]],
                ],
            ])
            #expect(driver.request([]).timeoutInterval == 100)
        }

        @Test func theListFollowsTheKeysAndTheChoice() throws {
            let engines = engines(), plan = ["Sonnet 5.6", "Sonnet 5.5", "Haiku 5.5", "Opus 5.6", "Fable 5.2"]
            func names() -> [String] { engines.all.map(\.name) }
            #expect(names() == plan && engines.providers.isEmpty)
            try keychain.save("not-a-real-key", for: "OpenAI")
            #expect(names() == plan + ["GPT-6 Luna", "GPT-6.1 Terra", "GPT-6.2 Sol"] && engines.providers == ["OpenAI"])
            try engines.choose(try #require(engines.all.first { $0.name == "GPT-6 Luna" }))
            #expect(engines.chosen.name == "GPT-6 Luna")
            engines.removeKey(for: "OpenAI")
            #expect(engines.chosen.name == "Sonnet 5.6" && names() == plan)
            // What was allowed before does not count for a server that is added again.
            for _ in 0..<2 {
                try engines.addServer(at: example, model: "org/big", key: "not-a-real-key")
                #expect(engines.chosen.name == "big" && !engines.maySeeScreen)
                engines.toggleSight()
                #expect(engines.maySeeScreen)
                engines.removeKey(for: engines.chosen.provider)
                #expect(names() == plan)
            }
        }

        @Test func takesOnlySafeAddressesAndTellsPortsApart() throws {
            let engines = engines()
            for address in ["http://api.example.com/v1", "https://", "https://:8080/v1", "localhost:8080/v1"] {
                #expect(throws: DriverError.self) { try engines.addServer(at: address, model: "m", key: "") }
            }
            try engines.addServer(at: "Http://LocalHost:8080/v1", model: "first", key: "key of the first")
            try engines.addServer(at: "http://localhost:9090/v1", model: "second", key: "")
            #expect(keychain.has("localhost:8080") && !keychain.has("localhost:9090") && engines.maySeeScreen)
            engines.removeKey(for: "localhost:9090")
            #expect(engines.providers == ["localhost:8080"])
        }
    }
}
