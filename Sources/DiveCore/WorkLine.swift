import Foundation

/// What a session of Claude Code answers when an order is over.
public struct WorkAnswer: Equatable, Sendable {
    /// In the form that it was asked for.
    public let json: Data
    /// Why the order broke off, in the words of Claude Code. Nil when it came to its end.
    public let trouble: String?

    public init(json: Data = Data(), trouble: String? = nil) { (self.json, self.trouble) = (json, trouble) }

    public func read<Form: Decodable>(_ form: Form.Type) -> Form? { try? JSONDecoder().decode(form, from: json) }
}

/// What it says about work that it was ordered to do.
public struct WorkReport: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case done, more, stuck
    }

    /// Its own words: what it did, and what is left or in the way. They prove nothing, so nobody goes by them alone.
    public var did, next: String
    public var state: State
    /// What nobody should try here again, and why.
    public var lesson: String?

    public init(did: String = "", next: String = "", state: State = .more, lesson: String? = nil) {
        (self.did, self.next, self.state, self.lesson) = (did, next, state, lesson)
    }

    /// What Claude Code is told to answer with.
    public static let schema = """
        {"type":"object","additionalProperties":false,"required":["did","state","next"],"properties":{\
        "did":{"type":"string","description":"What you did, in at most 15 words"},\
        "state":{"type":"string","enum":["done","more","stuck"],"description":"done: the order is carried out. \
        more: work is left. stuck: a check is wrong, or you cannot go on alone"},\
        "next":{"type":"string","description":"The next step, or what keeps you from going on. Empty when done"},\
        "lesson":{"type":"string","description":"Only when something about this project, and not about the fence, made an attempt fail: \
        one sentence that begins with Do not, and why"}}}
        """
}

/// One line that a session of Claude Code writes while it works by itself, as far as it matters to somebody who watches.
public enum WorkLine: Equatable, Sendable {
    /// It has started. With a reason when it is not fenced in as it was asked to be, or would not run on the plan.
    case began(wrong: String?)
    /// What it does now, in a few words.
    case doing(String)
    /// How much of the plan is used, from 0 to 1, and until when the rest is for the person. Nil when there is enough for both.
    case used(Double, until: Date?)
    /// Nothing more goes until then, or not without paying.
    case usedUp(until: Date?)
    case ended(WorkAnswer)

    /// Nil for everything else.
    public init?(_ line: some DataProtocol, at now: Date = .now) {
        guard let line = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { return nil }
        switch line["type"] as? String {
        case "system" where line["subtype"] as? String == "init":
            self = .began(wrong: Self.wrong(line))
        case "assistant":
            let content = (line["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            guard let what = content.lazy.compactMap(Self.doing).first else { return nil }
            self = .doing(what)
        case "rate_limit_event":
            guard let info = line["rate_limit_info"] as? [String: Any], let used = Self.used(info, now) else { return nil }
            self = used
        case "result":
            self = .ended(Self.answer(line))
        default:
            return nil
        }
    }

    /// The first line of a session says what it really runs with. An update could change what an option means.
    private static func wrong(_ line: [String: Any]) -> String? {
        if line["permissionMode"] as? String != "dontAsk" { return "it would stop and ask" }
        if line["sandbox_enabled"] as? Bool != true { return "it has no fence" }
        if (line["mcp_servers"] as? [Any])?.isEmpty != true { return "it can reach other services" }
        // With a key it would cost money.
        return ["none", "oauth"].contains(line["apiKeySource"] as? String ?? "") ? nil : "it does not run on your Claude plan"
    }

    private static func doing(_ part: [String: Any]) -> String? {
        guard part["type"] as? String == "tool_use", let input = part["input"] as? [String: Any] else { return nil }
        switch part["name"] as? String {
        // Not every model describes what it runs.
        case "Bash": return input["description"] as? String ?? (input["command"] as? String).map { "Run \($0.split(separator: "\n").first?.prefix(50) ?? "")" }
        case "Edit", "Write": return (input["file_path"] as? String).map { "Edit \(URL(filePath: $0).lastPathComponent)" }
        default: return nil
        }
    }

    private static func used(_ info: [String: Any], _ now: Date) -> WorkLine? {
        func time(_ value: Any?) -> Date? { (value as? Double).map(Date.init(timeIntervalSince1970:)) }
        if info["status"] as? String == "rejected" || info["isUsingOverage"] as? Bool == true { return .usedUp(until: time(info["resetsAt"])) }
        // There can be a window of some hours and one of a week.
        let windows = (info["unifiedWindows"] as? [String: [String: Any]] ?? [:]).values.compactMap { window in
            (window["utilization"] as? Double).map { (used: $0, free: free($0, until: time(window["resetsAt"]), now)) }
        }
        return windows.map(\.used).max().map { .used($0, until: windows.compactMap(\.free).max()) }
    }

    /// For every day until it starts afresh, a tenth of the plan stays with the person, and the last tenth in any case. So what
    /// they would not have used up is there for the work. Nil when it may go on now.
    private static func free(_ used: Double, until end: Date?, _ now: Date) -> Date? {
        guard let end else { return used < 0.9 ? nil : now + 1800 }
        let day = used < 0.9 ? end - (1 - used) * 10 * 86_400 : end
        return day > now ? day : nil
    }

    /// Only `is_error` says whether it went well. An order that failed can call itself a success.
    private static func answer(_ line: [String: Any]) -> WorkAnswer {
        guard line["is_error"] as? Bool == false else {
            let why = line["result"] as? String ?? (line["terminal_reason"] as? String ?? "unknown").replacingOccurrences(of: "_", with: " ")
            return WorkAnswer(trouble: why)
        }
        let form = line["structured_output"].flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
        return form.map { WorkAnswer(json: $0) } ?? WorkAnswer(trouble: "no report")
    }
}
