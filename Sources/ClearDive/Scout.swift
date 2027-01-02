import AppKit
import DiveCore

/// Finds out what somebody can use with a key, and tries a model before it is taken. Nothing that a server wrote gets into an error,
/// because it can repeat a part of the key.
struct Scout {
    let provider: Provider, key: String?, session: URLSession
    var spending: Spending?

    /// The best to begin with come first, and then those that see. Nil when the server has no list.
    func models() async throws -> [Engine]? {
        let isOpenRouter = provider.name == "OpenRouter"
        // Everybody gets its list of models, so that says nothing about the key.
        if isOpenRouter { _ = try await read(provider.address.appending(path: "key"), key) }
        guard let list = try await read(provider.address.appending(path: "models").appending(queryItems: provider.kind == .claudeAPI ? [.init(name: "limit", value: "1000")] : []), key) else { return nil }
        if provider.kind != .server {
            let all = provider.kind == .openAI ? Engine.openAI : Engine.claude(.claudeAPI), ids = list.compactMap { $0["id"] as? String }
            let open = all.filter { engine in ids.contains { $0.hasPrefix(engine.model) } }
            return open.isEmpty ? all : open
        }
        // Many say only how a model is called. OpenRouter has nearly all of them, and its list is public. It learns neither the key nor whose it is.
        let isKnown = Provider.all.contains(provider) && !isOpenRouter
        let others = isKnown ? try? await read(Provider.all[0].address.appending(path: "models"), nil) : nil
        let known = Dictionary((others ?? []).compactMap { about in (about["id"] as? String).map { (Engine.short($0), about) } }) { first, _ in first }
        let all = list.compactMap { Engine($0, from: provider, others: known) }
        return all.filter(isPick) + all.filter { !isPick($0) && $0.isBlind != true } + all.filter { !isPick($0) && $0.isBlind == true }
    }

    func isPick(_ engine: Engine) -> Bool { !provider.pick.isEmpty && engine.model.hasSuffix(provider.pick) }

    /// Nil when there is no list.
    private func read(_ url: URL, _ key: String?) async throws -> [[String: Any]]? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.allHTTPHeaderFields = provider.kind == .claudeAPI ? ClaudeAPI.headers(key) : key.map { ["Authorization": "Bearer \($0)"] }
        guard let (data, response) = try? await session.data(for: request, delegate: NoDetours()) else { throw DriverError.failed("\(provider.name) does not answer") }
        switch (response as! HTTPURLResponse).statusCode {
        case 200: break
        // Google and xAI say 400.
        case 400, 401, 403: throw DriverError.missing("\(provider.name) does not accept \(key == nil ? "anybody without a key" : "this key")")
        case 429, 500...: throw DriverError.failed("\(provider.name) is too busy now. Try again in a minute")
        default: return nil
        }
        let all = try? JSONSerialization.jsonObject(with: data)
        return ((all as? [String: Any])?["data"] ?? all) as? [[String: Any]]
    }

    /// Shows it a small made-up screen. Gives back the model as it works, and how long its first step took. Nil when that was no step.
    func attempt(_ engine: Engine) async throws -> (engine: Engine, seconds: Double?) {
        let engine = engine.with(effort: engine.effort, isBlind: engine.isBlind, prices: await prices(of: engine))
        // A server can refuse a level of thinking, or pictures, that its list or somebody else's promises.
        let ways = [engine, engine.with(effort: "low", isBlind: engine.isBlind), engine.with(effort: nil, isBlind: engine.isBlind), engine.with(effort: nil, isBlind: true)]
        let start = ContinuousClock.now
        var trouble: Error = CancellationError()
        for (i, way) in ways.enumerated() where i == 0 || engine.kind == .server && !ways[..<i].contains(way) {
            do { return (way, try await time(way)) } catch DriverError.failed(let why) where start.duration(to: .now) < .seconds(10) { trouble = DriverError.failed(why) }
        }
        throw trouble
    }

    /// The list of OpenRouter has the lowest price of all who run a model. This is the one of this provider, and the highest when there are several.
    private func prices(of engine: Engine) async -> [Price]? {
        guard let name = engine.listed, let (data, _) = try? await session.data(for: URLRequest(url: Provider.all[0].address.appending(path: "models/\(name)/endpoints"), timeoutInterval: 5)) else { return nil }
        let about = (try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])?["data"]
        let own = (about?["endpoints"] as? [[String: Any]] ?? []).filter {
            ($0["provider_name"] as? String)?.hasPrefix(provider.name.components(separatedBy: " ")[0]) == true && ($0["tag"] as? String)?.contains(#/priority|fast|highspeed|flex|spot/#) == false
        }
        let all = own.compactMap { $0["pricing"] as? [String: Any] }.flatMap(Price.list)
        return all.isEmpty ? nil : all
    }

    private func time(_ engine: Engine) async throws -> Double? {
        let driver = ChatDriver(engine, key, session, { true }, Prompt.system, spending), start = ContinuousClock.now
        let message = Prompt.start(names: []) + Prompt.look(at: Self.screen, after: [.said("click Save")])
        var reader = StepReader(), line: StepReader.Line?
        // To the end, where it says what it has used.
        for try await piece in driver.look(message, picture: Self.screen.picture?.jpeg) {
            line = line ?? reader.read(piece).first
        }
        return (line ?? reader.finish().first)?.step == nil ? nil : start.duration(to: .now) / .seconds(1)
    }

    private static let screen = {
        let size = CGSize(width: 320, height: 200), button = CGRect(x: 110, y: 80, width: 100, height: 40)
        let image = NSImage(size: size, flipped: true) { all in
            NSColor.white.setFill()
            all.fill()
            NSColor.systemBlue.setFill()
            button.fill()
            "Save".draw(at: CGPoint(x: 140, y: 90), withAttributes: [.foregroundColor: NSColor.white])
            return true
        }
        let jpeg = image.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .jpeg, properties: [:])
        return Scene(app: "Notes", title: "A new note", controls: [Control(kind: "button", name: "Save", frame: button)],
                     picture: jpeg.map { .init(jpeg: $0, size: size, area: CGRect(origin: .zero, size: size)) })
    }()
}
