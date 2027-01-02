import Foundation

/// What a model costs, in dollars for a million tokens, when a question has at least `from` of them.
public struct Price: Codable, Equatable, Sendable {
    public let from: Int, input, cached, output: Double

    public init(from: Int = 0, _ input: Double, cached: Double? = nil, _ output: Double) { (self.from, self.input, self.cached, self.output) = (from, input, cached ?? input, output) }

    /// For a model whose price nobody knows. Nine of ten that OpenRouter lists cost no more (January 2027).
    public static let guess = [Price(4, 20)]

    /// As OpenRouter writes it, for one token. Some cost more for a long question or at certain hours. Empty when the price is open.
    public static func list(_ pricing: [String: Any]) -> [Price] {
        ([pricing] + (pricing["overrides"] as? [[String: Any]] ?? [])).compactMap { price in
            func dollars(_ key: String) -> Double? { (price[key] as? String).flatMap(Double.init).map { $0 * 1_000_000 } }
            guard let input = dollars("prompt"), let output = dollars("completion"), input >= 0, output >= 0 else { return nil }
            return Price(from: price["min_prompt_tokens"] as? Int ?? 0, input, cached: dollars("input_cache_read"), output)
        }
    }
}

extension Engine {
    /// The Claude plan and a server on this Mac cost nothing for an answer, and some models of others neither.
    public var isFree: Bool { kind == .claudePlan || hasLocalAddress || prices?.isEmpty == false && prices!.allSatisfy { $0.input == 0 && $0.output == 0 } }

    /// From the price lists of Claude, OpenAI, Groq and DeepSeek (at its busy hours), January 2027. OpenRouter does not have the last two.
    private static let lists: [String: [Price]] = [
        "claude-sonnet-5-6": [Price(2, cached: 0.1, 10)], "claude-sonnet-5-5": [Price(2, cached: 0.1, 10)], "claude-opus-5-6": [Price(4, cached: 0.2, 20)],
        "claude-haiku-5-5": [Price(0.1, cached: 0.01, 0.5), Price(from: 100_000, 0.5, cached: 0.05, 2.5)], "claude-fable-5-2": [Price(8, cached: 0.2, 40)],
        "gpt-6.1-terra": [Price(1, cached: 0.05, 5), Price(from: 272_000, 2, cached: 0.1, 7.5)], "gpt-6-luna": [Price(0.1, cached: 0.01, 0.5), Price(from: 272_000, 0.2, cached: 0.02, 0.75)],
        "gpt-6.2-sol": [Price(2, cached: 0.1, 10), Price(from: 272_000, 4, cached: 0.2, 15)], "qwen/qwen3.8-27b": [Price(0.8, 4)], "deepseek-flash": [Price(0.3, cached: 0.006, 1.2)],
    ]
    public var known: [Price]? { prices ?? Self.lists[model] }

    /// What an answer has cost, by the usage that the server has reported, in its own words. `least` are the tokens in and out as far as
    /// they can be told from the text. They count where it reports less, as for an answer that was cut off. `isSure` when nothing was guessed.
    public func cost(of usage: [String: Any], least: (input: Int, output: Int), isWhole: Bool) -> (dollars: Double, isSure: Bool) {
        // These two say it themselves. Behind OpenRouter another provider can ask for a part too.
        if seller == "OpenRouter", let cost = usage["cost"] as? Double { return (cost + ((usage["cost_details"] as? [String: Any])?["upstream_inference_cost"] as? Double ?? 0), true) }
        if seller == "xAI", let ticks = usage["cost_in_usd_ticks"] as? Double { return (ticks / 10_000_000_000, true) }
        func tokens(_ key: String) -> Int? { usage[key] as? Int }
        let cached = (usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? tokens("cache_read_input_tokens") ?? 0
        // Claude counts what is in the cache apart from the rest, and the others count it in.
        let stored = tokens("cache_creation_input_tokens") ?? 0, input = tokens("prompt_tokens") ?? tokens("input_tokens").map { $0 + cached + stored }, asked = input ?? least.input
        // Google leaves the thinking out of the answer, but not out of the sum.
        let said = max(tokens("completion_tokens") ?? tokens("output_tokens") ?? 0, (tokens("total_tokens") ?? 0) - asked, isWhole && input != nil ? 0 : least.output)
        let price = (known ?? Price.guess).filter { $0.from <= asked }.max { $0.input < $1.input } ?? Price.guess[0]
        // To keep something in its cache, Claude asks a quarter more.
        let dollars = Double(asked - cached + stored / 4) * price.input + Double(cached) * price.cached + Double(said) * price.output
        return (dollars / 1_000_000, known != nil && input != nil && isWhole)
    }
}
