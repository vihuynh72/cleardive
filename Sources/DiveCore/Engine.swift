import Foundation

/// A model that can do the work, and who runs it.
public struct Engine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The plan is the person's subscription, through the `claude` program.
        case claudePlan = "Claude plan", claudeAPI = "Claude API", openAI = "OpenAI"
        /// Any other server that speaks OpenAI's chat completions.
        case server
    }

    /// The way people say it, such as "Sonnet 5.6".
    public let name: String
    public let kind: Kind
    /// Such as http://127.0.0.1:11434/v1.
    public let address: URL
    public let model: String
    /// How much it thinks before it answers. Nil for not at all, and for servers that may not know the word.
    public let effort: String?
    /// All the levels that it has, and whether it takes no pictures. Nil where nobody knows.
    public let efforts: [String]?, isBlind: Bool?
    /// What it costs there, and what OpenRouter calls it.
    public let prices: [Price]?, listed: String?

    public init(name: String, kind: Kind, address: URL, model: String, effort: String? = nil, efforts: [String]? = nil, isBlind: Bool? = nil, prices: [Price]? = nil, listed: String? = nil) {
        (self.name, self.kind, self.address, self.model, self.effort) = (name, kind, address, model, effort)
        (self.efforts, self.isBlind, self.prices, self.listed) = (efforts, isBlind, prices, listed)
    }

    /// The first one is the default. Those with an effort always think, and at a low one only a little.
    public static func claude(_ kind: Kind) -> [Engine] {
        [("Sonnet 5.6", "claude-sonnet-5-6", "low"), ("Sonnet 5.5", "claude-sonnet-5-5", nil),
         ("Haiku 5.5", "claude-haiku-5-5", nil), ("Opus 5.6", "claude-opus-5-6", "low"),
         ("Fable 5.2", "claude-fable-5-2", "low")].map {
            Engine(name: $0, kind: kind, address: URL(string: "https://api.anthropic.com/v1")!, model: $1, effort: $2)
        }
    }

    public static let openAI = [("GPT-6 Luna", "gpt-6-luna", "none"), ("GPT-6.1 Terra", "gpt-6.1-terra", "none"),
                                ("GPT-6.2 Sol", "gpt-6.2-sol", "low")].map {
        Engine(name: $0, kind: .openAI, address: URL(string: "https://api.openai.com/v1")!, model: $1, effort: $2)
    }

    /// Whose key it takes. Two servers on one host differ in the port.
    public var provider: String { kind == .server ? host + (address.port.map { ":\($0)" } ?? "") : kind.rawValue }
    /// The same, as people call it.
    public var seller: String { kind == .server ? Provider.at(address)?.name ?? provider : provider }
    public var missingKey: DriverError { .missing("There is no key for \(seller). Add one in the menu, under Model.") }

    private var host: String { address.host()?.lowercased() ?? "" }
    public var hasLocalAddress: Bool { ["127.0.0.1", "localhost", "::1"].contains(host) }
    /// Ollama also passes requests on to its cloud, for models with a name that ends in "cloud", however that is written.
    public var isOnThisMac: Bool { hasLocalAddress && !model.contains(#/(?i)cloud\s*$/#) }
    public var isOllama: Bool { isOnThisMac && address.port == 11434 }

    /// Pictures of the screen go to Anthropic, OpenAI and servers on this Mac, and elsewhere only with the person's word.
    public var maySeeScreen: Bool { isOnThisMac || ["api.anthropic.com", "api.openai.com"].contains(host) }

    /// The first one that fits what a person says, such as "haiku", "sonnet five point five" or "the 5.5 one".
    public static func named(_ said: String, in engines: [Engine]) -> Engine? {
        let wanted = words(said).subtracting(["the", "1", "model"])
        // A bare number is more likely an answer or a page than a model, and "the plan" and "the API" can be anything.
        guard wanted.subtracting(["plan", "api"]).contains(where: { Int($0) == nil }) else { return nil }
        // "Five point six" is also heard as 56.
        return engines.first { wanted.isSubset(of: words("\($0.seller) \($0.name) \($0.name.replacing(".", with: ""))")) }
    }

    private static func words(_ text: String) -> Set<String> {
        let plain = text.lowercased().replacing(#/[a-z]+/#) { spellings[String($0.output)] ?? String($0.output) }
            .replacing("open ai", with: "openai")
            // "Five five" is a version too, and "the five point five one" is heard as 5.51.
            .replacing(#/\b(\d)(?: point |[ .-])(\d)(?: ?1)?(?!\w)/#) { "\($0.output.1).\($0.output.2)" }
        return Set(plain.matches(of: #/[a-z]+|\d+(?:\.\d+)?/#).map { String($0.output) })
    }

    /// Numbers, and what the recognizers write for some of the names.
    private static let spellings = [
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "lunar": "luna", "terror": "terra", "tara": "terra", "soul": "sol", "saul": "sol", "clawed": "claude",
        "quen": "qwen", "quin": "qwen", "quinn": "qwen", "gwen": "qwen", "gamma": "gemma", "op": "opus", "eye": "ai",
    ]
}
