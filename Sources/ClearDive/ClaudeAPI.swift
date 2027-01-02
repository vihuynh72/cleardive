import DiveCore

/// What Anthropic's Messages API wants differently.
enum ClaudeAPI {
    static func headers(_ key: String?) -> [String: String] { ["x-api-key": key ?? "", "anthropic-version": "2026-10-21"] }
    static func image(_ jpeg: String) -> [String: Any] {
        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg]]
    }

    /// Its thinking never goes back into the conversation. That needs all before it unchanged, and here old pictures go.
    static func body(_ messages: [[String: Any]], _ engine: Engine, _ system: String) -> [String: Any] {
        var messages = messages
        let cached = ["type": "ephemeral"], last = messages.count - 2
        // All before the newest question stays as it is from now on, so the next request finds it in the cache.
        if last > 0, let text = messages[last]["content"] {
            messages[last]["content"] = [["type": "text", "text": text, "cache_control": cached]]
        }
        var body: [String: Any] = [
            "model": engine.model, "max_tokens": system == Prompt.system ? 16_000 : 64_000, "stream": true, "messages": messages,
            "system": [["type": "text", "text": system, "cache_control": cached]],
        ]
        // Both words switch the thinking off, and each model takes only its own.
        let off = ["type": engine.model == "claude-sonnet-5-5" ? "between_tools" : "disabled"]
        if let effort = engine.effort { body["output_config"] = ["effort": effort] } else { body["thinking"] = off }
        return body
    }
}
