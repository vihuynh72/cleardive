import Foundation

/// Somebody who runs models for whoever has a key.
public struct Provider: Equatable, Sendable {
    public let name: String, address: URL
    /// How its keys begin. Empty when that does not tell, because keys of several begin with "sk-" or with nothing special.
    public let begins: [String]
    /// Where somebody gets a key.
    public let site: String
    /// How the name of the model ends that is the best to begin with, because it is quick and sees.
    public let pick: String
    /// The levels of thinking that it takes, where its models have more of them elsewhere.
    public let levels: [String]?

    public init(name: String, address: URL, begins: [String] = [], site: String = "", pick: String = "", levels: [String]? = nil) {
        (self.name, self.address, self.begins, self.site, self.pick, self.levels) = (name, address, begins, site, pick, levels)
    }

    public var kind: Engine.Kind { Engine.Kind(rawValue: name) ?? .server }
    /// The same as `Engine.provider`.
    public var id: String { kind == .server ? address.host()! : name }

    /// From the documentation of each, January 2027, the picks too: the model that it names for quick work among those that see. Google
    /// calls Helium "best-in-class intelligence with speed", Together begins with Qwen3.5 9B for pictures, Kimi K3.2 Flash and Mistral 5
    /// Nano are made for a short wait, Grok 4.3 alone can go without thinking, and Groq, Cerebras and DeepSeek have few that see.
    public static let all = [
        ("OpenRouter", "https://openrouter.ai/api/v1", ["sk-or-"], "openrouter.ai/keys", "google/gemini-helium"),
        ("Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai", ["AIza", "AQ."], "aistudio.google.com/apikey", "gemini-helium"),
        ("Groq", "https://api.groq.com/openai/v1", ["gsk_"], "console.groq.com/keys", "qwen3.8-27b"),
        ("Claude API", "https://api.anthropic.com/v1", ["sk-ant-"], "platform.claude.com", ""),
        ("OpenAI", "https://api.openai.com/v1", ["sk-proj-", "sk-svcacct-"], "platform.openai.com/api-keys", ""),
        ("Mistral", "https://api.mistral.ai/v1", [], "console.mistral.ai", "mistral-5-nano"),
        ("xAI", "https://api.grok.com/v1", ["xai-"], "console.x.ai", "grok-4.3"),
        ("DeepSeek", "https://api.deepseek.com", [], "platform.deepseek.com", "deepseek-flash"),
        ("Together", "https://api.together.ai/v1", ["tgp_v1_"], "api.together.ai", "Qwen3.5-9B"),
        ("Fireworks", "https://api.fireworks.ai/inference/v1", ["fw_"], "app.fireworks.ai", "kimi-k3p2-flash"),
        ("Cerebras", "https://api.cerebras.ai/v1", ["csk-"], "cloud.cerebras.ai", "qwen-3.8-27b"),
        ("Moonshot", "https://api.moonshot.ai/v1", [], "platform.kimi.ai", "kimi-k3.2-flash"),
    ].map { name, address, begins, site, pick in
        Provider(name: name, address: URL(string: address)!, begins: begins, site: site, pick: pick,
                 levels: ["Groq", "Together", "Cerebras"].contains(name) ? ["none", "low", "medium", "high"] : nil)
    }

    public static func of(key: String) -> Provider? { all.first { $0.begins.contains(where: key.hasPrefix) } }
    public static func at(_ address: URL) -> Provider? { all.first { $0.address.host() == address.host()?.lowercased() } }
}

extension Engine {
    /// What a server says about one of its models. Nil for one that does not talk. Each says in its own way what a model can do, and
    /// where it does not, `others` helps: what OpenRouter says, by `short`.
    public init?(_ about: [String: Any], from provider: Provider, others: [String: [String: Any]] = [:]) {
        guard let id = about["id"] as? String,
              !id.contains(#/(?i)whisper|tts|embed|moderation|guard|rerank|imagi|image|banana|veo-|lyria|-live|audio|transcri|orpheus|ocr|:batch/#) else { return nil }
        let shape = about["architecture"] as? [String: Any] ?? about, can = about["capabilities"] as? [String: Any], thinks = about["reasoning"] as? [String: Any]
        if can?["completion_chat"] as? Bool == false || (shape["output_modalities"] as? [String])?.contains("text") == false { return nil }
        let other = others[Self.short(id)].flatMap { Engine($0, from: provider) }
        let sees = (shape["input_modalities"] as? [String])?.contains("image") ?? can?["vision"] as? Bool ?? about["supports_image_in"] as? Bool
        let own = thinks?["supported_efforts"] as? [String] ?? (about["effort"] as? [String: Any])?["supported_levels"] as? [String]
            ?? about["reasoning_efforts"] as? [String] ?? can?["reasoning_effort"] as? [String] ?? (thinks?["mandatory"] as? Bool == false ? ["none"] : nil)
        let efforts = (own ?? other?.efforts).map { all in all.count < 2 ? all : provider.levels?.filter { $0 != "none" || all.contains("none") } ?? all }
        let name = (about["name"] as? String)?.components(separatedBy: ": ").last ?? other?.name ?? id.components(separatedBy: "/").last!
        self.init(name: name, kind: .server, address: provider.address, model: id, effort: efforts.flatMap(Self.least), efforts: efforts,
                  isBlind: sees.map { !$0 } ?? other?.isBlind,
                  prices: provider.name == "OpenRouter" ? (about["pricing"] as? [String: Any]).map(Price.list).flatMap { $0.isEmpty ? nil : $0 } : nil,
                  listed: others[Self.short(id)]?["id"] as? String)
    }

    /// The same for "qwen/qwen3.8-27b" and "qwen-3.8-27b", and for "kimi-k3p2-flash" and "Kimi-K3.2-Flash".
    public static func short(_ id: String) -> String {
        id.lowercased().components(separatedBy: "/").last!.replacing(#/(\d)p(\d)/#) { "\($0.1)\($0.2)" }.filter { $0.isLetter || $0.isNumber }
    }

    /// As little thinking as a model can do, for quick steps.
    public static func least(of efforts: [String]) -> String? { ["none", "minimal", "low", "medium"].first(where: efforts.contains) }

    /// The same model at "medium", "high" or "xhigh". Where it lacks the level it takes the nearest, as DeepSeek and Fireworks do
    /// themselves, and where it has none it stays as it is.
    public func thinking(_ wanted: String) -> Engine {
        let nearest = ["medium": ["medium", "high", "low"], "high": ["high", "xhigh", "medium"], "xhigh": ["xhigh", "high", "medium"]][wanted] ?? []
        // All models of Claude and OpenAI that stand here have these three.
        guard let level = nearest.first(where: { kind != .server || efforts?.contains($0) == true }) else { return self }
        return with(effort: level, isBlind: isBlind)
    }

    public func with(effort: String?, isBlind: Bool?, prices: [Price]? = nil) -> Engine {
        Engine(name: name, kind: kind, address: address, model: model, effort: effort, efforts: efforts, isBlind: isBlind, prices: prices ?? self.prices, listed: listed)
    }
}
