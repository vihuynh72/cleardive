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

        static func read(_ defaults: UserDefaults) -> Saved {
            defaults.data(forKey: "engines").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        }
    }

    /// Talks to the chosen one. Every request takes it from here, so a switch counts from the next one on.
    private(set) lazy var source = makeSource(chosen)
    let keychain: Keychain
    private let thisMac: URLSession, elsewhere: URLSession
    /// Safe to read from anywhere, although it is not marked so.
    nonisolated(unsafe) private let defaults: UserDefaults
    private var saved: Saved { didSet { defaults.set(try? JSONEncoder().encode(saved), forKey: "engines") } }
    private var local: [Engine] = []

    init(defaults: UserDefaults = .standard, keychain: Keychain = Keychain(), thisMac: URLSession = .thisMac,
         elsewhere: URLSession = URLSession(configuration: .ephemeral)) {
        (self.defaults, self.keychain, self.thisMac, self.elsewhere) = (defaults, keychain, thisMac, elsewhere)
        saved = .read(defaults)
    }

    /// The only place that knows what talks to which kind of engine. Tests put a pretend one here.
    func makeSource(_ engine: Engine) -> any DriverSource {
        if engine.kind == .claudePlan { return ClaudePlan(model: engine.model, effort: engine.effort, system: Prompt.system) }
        return ChatSource(engine: engine, session: engine.hasLocalAddress ? thisMac : elsewhere,
                          key: { [keychain] in keychain.key(for: engine.provider) },
                          isTrusted: { [weak self] in self?.isTrusted(engine) ?? false })
    }

    /// The strongest one, for questions that take thought while the chosen one goes on with the work. Only on the plan, where
    /// that costs nothing extra.
    func makeAdviser() -> (any DriverSource)? {
        guard chosen.kind == .claudePlan else { return nil }
        return ClaudePlan(model: "claude-opus-5-6", effort: "low", system: Prompt.advice, keepsOneReady: false)
    }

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

    func addServer(at address: String, model: String, key: String) throws {
        let engine = Engine(name: model.components(separatedBy: "/").last!, kind: .server, address: try Self.place(address), model: model)
        guard !engine.name.isEmpty else { throw DriverError.failed("It takes the name of a model") }
        try keychain.save(key, for: engine.provider)
        saved.servers.removeAll { $0.address == engine.address && $0.model == model }
        saved.servers.append(engine)
        try choose(engine)
    }

    /// The servers that were added for it go too.
    func removeKey(for provider: String) {
        keychain.delete(provider)
        saved.servers.removeAll { $0.provider == provider }
        saved.trusted.remove(provider)
        if chosen.provider == provider { try? choose(Saved().chosen) }
    }

    /// Looks for Ollama and LM Studio, and offers what they have that can see pictures. True when that has changed.
    @discardableResult
    func refresh() async -> Bool {
        var found: [Engine] = []
        let ollama = URL(string: "http://127.0.0.1:11434")!, studio = URL(string: "http://127.0.0.1:1234")!
        for model in await ask(ollama, "api/tags")["models"] as? [[String: Any]] ?? [] {
            // With a remote host, Ollama only passes on what it is sent.
            guard model["remote_host"] == nil, let id = model["name"] as? String else { continue }
            let about = await ask(ollama, "api/show", ["model": id])
            guard (about["capabilities"] as? [String] ?? []).contains("vision") else { continue }
            // As little as it can: told not to think, a model that always does writes its thoughts into the answer.
            let levels = (about["thinking"] as? [String: Any])?["values"] as? [Any] ?? [false]
            let names = levels.map { $0 as? Bool == false ? "none" : "\($0)" }
            let effort = ["none", "minimal", "low", "medium"].first(where: names.contains)
            found.append(Engine(name: id.replacing(":latest", with: ""), kind: .server, address: ollama.appending(path: "v1"),
                                model: id, effort: effort))
        }
        for model in await ask(studio, "api/v1/models")["models"] as? [[String: Any]] ?? [] {
            // Its server cannot be told not to think, so a model that thinks unasked would be slow at every look.
            guard let id = model["key"] as? String, let can = model["capabilities"] as? [String: Any],
                  can["vision"] as? Bool == true,
                  (can["reasoning"] as? [String: Any])?["default"] as? String ?? "off" == "off" else { continue }
            found.append(Engine(name: model["display_name"] as? String ?? id, kind: .server, address: studio.appending(path: "v1"), model: id))
        }
        defer { local = found }
        return local != found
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
