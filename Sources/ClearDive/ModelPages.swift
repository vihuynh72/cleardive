import DiveCore
import Foundation

/// What somebody adds at the moment. The key is only in here until a model is taken, and then in the keychain.
@MainActor
final class Newcomer {
    let scout: Scout
    /// Nil while it looks for them.
    var models: [Engine]?
    /// Why there are none, what to find among them, and how the trial of one went.
    var trouble = "", wanted = "", verdict = ""
    var engine: Engine?, isTried = false
    init(_ scout: Scout) { self.scout = scout }
}

/// The way from a key to a model: the key, whose it is when that is not clear, the models, and a trial.
extension Drawer {
    private static let place = "It stays in the keychain of this Mac", choose = "Choose a provider"

    func askForKey(_ provider: Provider? = nil) {
        let why = provider.map { $0.site.isEmpty ? "" : "You get one at \($0.site). " } ?? "From OpenRouter, Google, Groq or another one. "
        ask("Paste \(provider.map { "the key for \($0.name)" } ?? "a key")", [Self.choose], why + Self.place, true) { [self] text in
            // A key that says whose it is never goes to somebody else.
            if text != Self.choose, let provider = .of(key: text) ?? provider { return look(at: provider, text) }
            unclear = text == Self.choose ? "" : text
            show(.providers)
        }
    }

    private func ask(_ thing: String, _ answers: [String] = [], _ why: String = "", _ isSecret: Bool = false, _ use: @escaping (String) throws -> Void) {
        close()
        acts.ask(thing, answers, why, isSecret, use)
    }

    private func show(_ page: Page) {
        open()
        for page in [.model, page] { go(to: page) }
    }

    private func look(at provider: Provider, _ key: String) {
        let new = Newcomer(Scout(provider: provider, key: key.isEmpty ? nil : key, session: engines.session(for: provider.address), spending: engines.spending))
        (newcomer, unclear) = (new, "")
        show(.newcomers)
        Task {
            do { new.models = try await new.scout.models() ?? [] } catch { new.trouble = error.localizedDescription }
            change()
        }
    }

    private func attempt(_ engine: Engine, _ new: Newcomer) {
        (new.engine, new.verdict, new.isTried) = (engine, "Trying it with a small made-up screen", false)
        if newcomer !== new {
            show(.newcomers)
            newcomer = new
        }
        go(to: .trial)
        Task {
            do {
                let trial = try await new.scout.attempt(engine)
                // Another one was clicked meanwhile.
                guard new.engine == engine else { return }
                new.engine = trial.engine
                new.verdict = trial.seconds.map { "Works\(trial.engine.isBlind == true ? " without pictures" : ""), \($0.formatted(.number.precision(.fractionLength(1)))) s for a step" }
                    ?? "Answers, but not in a way that Clear Dive understands"
                if trial.seconds != nil { try engines.add(trial.engine, key: new.scout.key ?? "") }
            } catch { if new.engine == engine { new.verdict = error.localizedDescription } }
            new.isTried = true
            change()
        }
    }

    // MARK: - The pages

    var providers: Sheet {
        Sheet(title: unclear.isEmpty ? Self.choose : "Whose key is it?", list: Provider.all.map { provider in
            let isKept = engines.keychain.has(provider.id)
            return .row("key", provider.name, value: isKept ? "has a key" : provider.site, end: .page) { [self] in
                if let key = unclear.isEmpty ? engines.keychain.key(for: provider.id) : unclear { look(at: provider, key) } else { askForKey(provider) }
            }
        }, bottom: [.line, .row("server.rack", "My own server") { [self] in
            let key = unclear
            ask("Address of the server", [], "Such as https://example.com/v1") { [self] text in
                let address = try Engines.place(text), name = Engine(name: "", kind: .server, address: address, model: "").provider
                let provider = Provider.at(address) ?? Provider(name: name, address: address)
                if !key.isEmpty { return look(at: provider, key) }
                ask("Key for the server", ["No key"], Self.place, true) { [self] in look(at: provider, $0 == "No key" ? "" : $0) }
            }
        }])
    }

    var newcomers: Sheet {
        guard let new = newcomer else { return Sheet(title: "Add a model") }
        let provider = new.scout.provider
        var sheet = Sheet(title: provider.name)
        guard new.trouble.isEmpty else {
            sheet.top = [.text(new.trouble, icon: "exclamationmark"), .row("key", "Paste another key") { self.askForKey(provider) }]
            return sheet
        }
        guard let models = new.models else { sheet.top = [.text("Looking for its models", icon: "circle.dotted")]; return sheet }
        guard !models.isEmpty else {
            sheet.top = [.text("It does not say which models it has"), .row("character.cursor.ibeam", "Type the name of the model") { [self] in
                ask("Name of the model") { [self] in attempt(Engine(name: $0.components(separatedBy: "/").last!, kind: .server, address: provider.address, model: $0), new) }
            }]
            return sheet
        }
        let fit = models.filter { new.wanted.isEmpty || "\($0.name) \($0.model)".localizedCaseInsensitiveContains(new.wanted) }, most = 12
        if models.count > most {
            sheet.top = [.row("magnifyingglass", "Find a model", value: new.wanted.isEmpty ? "\(models.count) models" : "\(fit.count) with “\(new.wanted)”") { [self] in
                ask("Which model?", [], "A part of its name, such as gemini") { [self] in
                    (new.wanted, newcomer) = ($0, new)
                    show(.newcomers)
                }
            }]
        }
        sheet.list = fit.prefix(most).map { engine in
            let what = engine.isBlind == true ? "works without pictures" : new.scout.isPick(engine) ? "quick, and it sees" : ""
            return .row(engine.isBlind == true ? "eye.slash" : "eye", engine.name, value: what, end: .page) { self.attempt(engine, new) }
        }
        return sheet
    }

    var trial: Sheet {
        guard let new = newcomer, let engine = new.engine else { return Sheet(title: "Add a model") }
        let isTaken = engines.chosen == engine
        var sheet = Sheet(title: engine.name, top: [.text(new.verdict, icon: !new.isTried ? "circle.dotted" : isTaken ? "checkmark" : "exclamationmark", isQuiet: false)])
        if new.isTried, !isTaken {
            sheet.top.append(.row("plus", "Keep it anyway") { self.change { try? self.engines.add(engine, key: new.scout.key ?? "") } })
        } else if new.isTried, engine.isBlind != true, !engine.maySeeScreen { sheet.top.append(sight) }
        return sheet
    }

    var sight: Item { .row("eye", "May see my screen", end: .isOn(engines.maySeeScreen)) { self.change(self.engines.toggleSight) } }

    var thinkers: Sheet {
        let picked = engines.pickedThinker == engines.thinker ? engines.thinker : nil, own = engines.chosen.kind == .claudePlan ? "Opus 5.6" : "the chosen model"
        return Sheet(title: "For hard parts", top: [.text("Thinks about what takes knowledge or planning, while the chosen model goes on. It reads what is on your screen, so only models that may see it stand here")],
                     list: [.choice("Automatic", value: own, isChosen: picked == nil) { self.change { self.engines.pickedThinker = nil } }] + engines.thinkers.map { engine in
                         .choice(engine.name, value: engine.seller, isChosen: engine == picked) { self.change { self.engines.pickedThinker = engine } }
                     })
    }
}
