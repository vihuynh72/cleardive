import DiveCore
import Foundation

extension URLSession {
    /// A proxy that is set for the whole system would get to see what is meant for this Mac, so this goes around it.
    static let thisMac = {
        let setup = URLSessionConfiguration.ephemeral
        setup.connectionProxyDictionary = [:]
        return URLSession(configuration: setup)
    }()
}

/// The models there are to choose from, the chosen one, and what talks to it.
@MainActor
class Engines {
    private struct Saved: Codable {
        var chosen = Engine.claude(.claudePlan)[0]
        /// Added by the person.
        var servers: [Engine] = []
        /// The providers that may see the screen because the person said so.
        var trusted: Set<String> = []
        /// Whom the person has picked for hard parts.
        var thinker: Engine?

        /// The text of the screen goes along with a hard question, so only somebody who may see that is asked instead of the chosen one.
        var thinks: Engine {
            if let thinker, thinker.maySeeScreen || trusted.contains(thinker.provider) { return thinker }
            return chosen.kind == .claudePlan ? Engine.claude(.claudePlan).first { $0.model == "claude-opus-5-6" }! : chosen
        }

        static func read(_ defaults: UserDefaults) -> Saved {
            defaults.data(forKey: "engines").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        }
    }

    /// Talks to the chosen one. Every request takes it from here, so a switch counts from the next one on.
    private(set) lazy var source = makeSource(chosen)
    let keychain: Keychain, spending: Spending
    private let thisMac: URLSession, elsewhere: URLSession
    /// Safe to read from anywhere, although it is not marked so.
    nonisolated(unsafe) private let defaults: UserDefaults
    private var saved: Saved { didSet { defaults.set(try? JSONEncoder().encode(saved), forKey: "engines") } }
    private var local: [Engine] = []
    /// What runs on this Mac without a model that can see pictures.
    private(set) var idle: [String] = []

    init(defaults: UserDefaults = .standard, keychain: Keychain = Keychain(), thisMac: URLSession = .thisMac,
         elsewhere: URLSession = URLSession(configuration: .ephemeral)) {
        (self.defaults, self.keychain, self.thisMac, self.elsewhere) = (defaults, keychain, thisMac, elsewhere)
        saved = .read(defaults)
        // What these have cost was a guess, and the sum does not remember that.
        spending = Spending(defaults, isGuess: saved.servers.contains { $0.known == nil && !$0.hasLocalAddress })
    }

    /// The only place that knows what talks to which kind of engine. Tests put a pretend one here.
    func makeSource(_ engine: Engine) -> any DriverSource { makeSource(engine, Prompt.system) }

    private func makeSource(_ engine: Engine, _ system: String) -> any DriverSource {
        if engine.kind == .claudePlan { return ClaudePlan(model: engine.model, effort: engine.effort, system: system, keepsOneReady: system == Prompt.system) }
        return ChatSource(engine: engine, session: session(for: engine.address), key: { [keychain] in keychain.key(for: engine.provider) },
                          isTrusted: { [weak self] in self?.isTrusted(engine) ?? false }, system: system, spending: spending)
    }

    /// Who thinks about hard parts.
    var thinker: Engine { saved.thinks }
    /// Who can be picked for that.
    var thinkers: [Engine] { all.filter { $0.maySeeScreen || isTrusted($0) } }
    /// Nil leaves it to the chosen one, and to Opus on the plan.
    var pickedThinker: Engine? { get { saved.thinker } set { saved.thinker = newValue } }

    /// Talks to whoever thinks about hard parts, at "medium", "high" or "xhigh". As soon as that is somebody else, or they may not see
    /// the screen any more, the conversation is over.
    func makeThinker(effort: String) -> any DriverSource {
        let engine = thinker
        return Thinker(source: makeSource(engine.thinking(effort), Prompt.advice)) { [weak self] in
            self.map { Saved.read($0.defaults).thinks == engine } ?? false
        }
    }

    /// For questions that take thought while the chosen one goes on with the work.
    func makeAdviser(effort: Effort = .medium) -> (any DriverSource)? { makeThinker(effort: effort.rawValue) }

    /// Looks things up for the chosen one. It goes to Claude, whatever is chosen, and only on the plan.
    func makeFinder() -> Finder? { chosen.kind == .claudePlan ? finder : nil }
    /// Always the same, because one question often follows another, and it has somebody ready for the next.
    private lazy var finder = Finder()

    /// What is coming up in their calendars, for whoever may look things up.
    func makeAgenda() -> Agenda? { chosen.kind == .claudePlan ? agenda : nil }
    private lazy var agenda = Agenda(meetings: Meetings())

    var chosen: Engine { saved.chosen }

    /// Whether the chosen one gets pictures of the screen.
    var maySeeScreen: Bool { chosen.maySeeScreen || isTrusted(chosen) }
    nonisolated private func isTrusted(_ engine: Engine) -> Bool { Saved.read(defaults).trusted.contains(engine.provider) }

    /// The plan comes first, because it costs nothing extra. The chosen one is there even when its server is not running.
    var all: [Engine] {
        let keyed = [Engine.claude(.claudeAPI), Engine.openAI].filter { keychain.has($0[0].provider) }.joined()
        let list = Engine.claude(.claudePlan) + keyed + saved.servers + local
        return list.contains(chosen) ? list : list + [chosen]
    }

    /// Whom the person has given a key to, or added.
    var providers: [String] { Set(["Claude API", "OpenAI"].filter(keychain.has) + saved.servers.map(\.provider)).sorted() }

    /// Those that still need a key come last. Then `choose` says so.
    func named(_ said: String) -> Engine? { Engine.named(said, in: all + Engine.claude(.claudeAPI) + Engine.openAI) }

    /// Without its key the old one stays.
    func choose(_ engine: Engine) throws {
        guard engine != chosen else { return }
        guard [.claudePlan, .server].contains(engine.kind) || keychain.has(engine.provider) else { throw engine.missingKey }
        saved.chosen = engine
        source = makeSource(engine)
        Task { [source] in await source.warmUp() }
    }

    /// Lets the chosen server see the screen, or no longer. It counts from the next picture on, also for a running request.
    func toggleSight() { saved.trusted.formSymmetricDifference([chosen.provider]) }

    /// Where a server is. Elsewhere it has to be https, or anybody on the way could read along.
    @discardableResult
    static func place(_ address: String) throws -> URL {
        guard let url = URL(string: address), url.host()?.isEmpty == false,
              url.scheme?.lowercased() == "https" || Engine(name: "", kind: .server, address: url, model: "").hasLocalAddress else {
            throw DriverError.failed("It begins with https://, or with http://localhost for a server on this Mac")
        }
        return url
    }

    func session(for address: URL) -> URLSession { Engine(name: "", kind: .server, address: address, model: "").hasLocalAddress ? thisMac : elsewhere }

    /// Keeps the key, and takes the model for the next request.
    func add(_ engine: Engine, key: String) throws {
        try keychain.save(key, for: engine.provider)
        if engine.kind == .server {
            saved.servers.removeAll { $0.address == engine.address && $0.model == engine.model }
            saved.servers.append(engine)
        }
        try choose(engine)
    }

    /// The servers that were added for it go too.
    func removeKey(for provider: String) {
        keychain.delete(provider)
        saved.servers.removeAll { $0.provider == provider }
        saved.trusted.remove(provider)
        if saved.thinker?.provider == provider { saved.thinker = nil }
        if chosen.provider == provider { try? choose(Saved().chosen) }
    }

    /// Looks for Ollama and LM Studio, and offers what they have that can see pictures. True when that has changed.
    @discardableResult
    func refresh() async -> Bool {
        var found: [Engine] = []
        let ollama = URL(string: "http://127.0.0.1:11434")!, studio = URL(string: "http://127.0.0.1:1234")!
        let inOllama = await ask(ollama, "api/tags")["models"] as? [[String: Any]], inStudio = await ask(studio, "api/v1/models")["models"] as? [[String: Any]]
        for model in inOllama ?? [] {
            // With a remote host, Ollama only passes on what it is sent.
            guard model["remote_host"] == nil, let id = model["name"] as? String else { continue }
            let about = await ask(ollama, "api/show", ["model": id])
            guard (about["capabilities"] as? [String] ?? []).contains("vision") else { continue }
            // As little as it can: told not to think, a model that always does writes its thoughts into the answer.
            let levels = (about["thinking"] as? [String: Any])?["values"] as? [Any] ?? [false]
            let names = levels.map { $0 as? Bool == false ? "none" : "\($0)" }
            found.append(Engine(name: id.replacing(":latest", with: ""), kind: .server, address: ollama.appending(path: "v1"),
                                model: id, effort: Engine.least(of: names), efforts: names))
        }
        for model in inStudio ?? [] {
            // Its server cannot be told not to think, so a model that thinks unasked would be slow at every look.
            guard let id = model["key"] as? String, let can = model["capabilities"] as? [String: Any],
                  can["vision"] as? Bool == true,
                  (can["reasoning"] as? [String: Any])?["default"] as? String ?? "off" == "off" else { continue }
            found.append(Engine(name: model["display_name"] as? String ?? id, kind: .server, address: studio.appending(path: "v1"), model: id))
        }
        let empty = [("Ollama", inOllama, ollama), ("LM Studio", inStudio, studio)].filter { _, models, server in models != nil && !found.contains { $0.address.port == server.port } }.map(\.0)
        // What is known about the chosen one can have grown since it was chosen.
        if let new = found.first(where: { $0.address == chosen.address && $0.model == chosen.model }) { try? choose(new) }
        defer { (local, idle) = (found, empty) }
        return local != found || idle != empty
    }

    /// Empty when nobody answers.
    private func ask(_ server: URL, _ path: String, _ question: [String: String]? = nil) async -> [String: Any] {
        var request = URLRequest(url: server.appending(path: path), timeoutInterval: 2)
        request.httpMethod = question == nil ? "GET" : "POST"
        request.httpBody = question.flatMap { try? JSONEncoder().encode($0) }
        guard let (data, _) = try? await thisMac.data(for: request) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

/// A conversation that knows when somebody else is to be asked.
private struct Thinker: DriverSource {
    let source: any DriverSource, isWanted: @Sendable () -> Bool
    func warmUp() async { await source.warmUp() }
    func next() async throws -> any Driver { Talk(driver: try await source.next(), isWanted: isWanted) }

    private final class Talk: Driver {
        private let driver: any Driver, isWanted: @Sendable () -> Bool
        init(driver: any Driver, isWanted: @escaping @Sendable () -> Bool) { (self.driver, self.isWanted) = (driver, isWanted) }
        deinit { driver.end() }
        func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> { driver.look(message, picture: picture) }
        func end() { driver.end() }
        var isRunning: Bool { driver.isRunning && isWanted() }
    }
}
