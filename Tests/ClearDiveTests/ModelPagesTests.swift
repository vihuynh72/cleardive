import DiveCore
import Foundation
import Testing
@testable import ClearDive

extension ServerTests {
    @MainActor @Suite(.onAScreen) final class ModelPagesTests {
        /// Nothing warms up, because that would still be asking the pretend server during the next test.
        private final class ColdEngines: Engines {
            private struct Nobody: DriverSource {
                func warmUp() async {}
                func next() async throws -> any Driver { throw DriverError.missing("") }
            }
            override func makeSource(_ engine: Engine) -> any DriverSource { Nobody() }
        }

        private let name = "app.cleardive.tests.\(UUID())", notch = NotchModel(), key = "gsk_not-a-real-key"
        private lazy var defaults = UserDefaults(suiteName: name)!
        private lazy var engines = ColdEngines(defaults: defaults, keychain: Keychain(service: name), thisMac: PretendServer.session, elsewhere: PretendServer.session)
        private var asked: [String] = [], use: (String) throws -> Void = { _ in }
        private lazy var drawer = {
            notch.announce = { _ in }
            let drawer = Drawer(notch: notch, setup: SetupGuide(notch: notch), engines: engines, jobs: Jobs(folder: FileManager.default.temporaryDirectory.appending(path: name), projects: { [] }), defaults: defaults, isReady: { true })
            drawer.acts.ask = { [unowned self] thing, _, _, _, then in
                asked.append(thing)
                use = then
            }
            return drawer
        }()
        deinit {
            for provider in ["api.groq.com", "localhost:8080"] { Keychain(service: name).delete(provider) }
            UserDefaults.standard.removePersistentDomain(forName: name)
        }

        private var lines: [String] {
            drawer.way.last.map { drawer.sheet(of: $0).items.compactMap { if case .text(let text, _, _) = $0 { text } else { $0.name } } } ?? []
        }
        private func press(_ name: String) { drawer.act(named: name)?() ?? { Issue.record("nothing is called \(name) in \(lines)") }() }
        private func soon(_ line: String) async -> Bool {
            for _ in 0..<1000 where !lines.contains(line) { try? await Task.sleep(for: .milliseconds(2)) }
            return lines.contains(line)
        }
        private func serve(_ path: String, _ models: String, _ answer: String = "click #1") {
            PretendServer.answers.withLock { $0 = ["\(path)/models": [.init(text: models)], "\(path)/chat/completions": [
                .init(text: "data: {\"choices\":[{\"delta\":{\"content\":\"\(answer)\"},\"finish_reason\":\"stop\"}]}\n\n")]] }
        }

        @Test func aKeyIsAllThatItTakes() async throws {
            serve("/openai/v1", #"{"data":[\#((1...14).map { #"{"id":"m\#($0)"}"# }.joined(separator: ",")),{"id":"qwen/qwen3.8-27b"}]}"#)
            drawer.askForKey()
            try use(key)
            #expect(await soon("qwen3.8-27b"))
            #expect(lines.count == 13 && lines.first == "Find a model" && !engines.keychain.has("api.groq.com"))
            press("Find a model")
            try use("M14")
            #expect(lines == ["Find a model", "m14"])
            press("m14")
            #expect(await soon("May see my screen"))
            #expect(lines[0].hasPrefix("Works, ") && engines.chosen.model == "m14" && !engines.maySeeScreen && engines.keychain.key(for: "api.groq.com") == key)
            press("May see my screen")
            #expect(engines.maySeeScreen)
            for page in ["back", "back", "For hard parts", "Haiku 5.5", "back"] { press(page) }
            #expect(engines.thinker.name == "Haiku 5.5" && lines.contains("Groq") && asked == ["Paste a key", "Which model?"])
            // The key is there already.
            press("Add a model")
            try use("Choose a provider")
            press("Groq")
            #expect(await soon("qwen3.8-27b") && asked.count == 3)
        }

        @Test func asksWhoseKeyItIsAndTakesAServerWithoutAList() async throws {
            PretendServer.answers.withLock { $0 = ["/models": [.init(status: 401)]] }
            drawer.askForKey()
            try use("sk-not-a-real-key")
            press("DeepSeek")
            #expect(await soon("DeepSeek does not accept this key"))
            serve("/v1", "{}", "I would click it.")
            press("Paste another key")
            try use(key)
            #expect(drawer.newcomer?.scout.provider.name == "Groq")
            drawer.askForKey()
            try use("Choose a provider")
            press("My own server")
            #expect(throws: DriverError.self) { try use("http://example.com/v1") }
            try use("http://localhost:8080/v1")
            try use("No key")
            #expect(await soon("Type the name of the model"))
            press("Type the name of the model")
            try use("org/small")
            #expect(await soon("Keep it anyway"))
            #expect(lines[0] == "Answers, but not in a way that Clear Dive understands" && engines.chosen.kind == .claudePlan)
            press("Keep it anyway")
            #expect(engines.chosen.name == "small" && lines.count == 1)
            #expect(asked == ["Paste a key", "Paste the key for DeepSeek", "Paste a key", "Address of the server", "Key for the server", "Name of the model"])
        }
    }
}
