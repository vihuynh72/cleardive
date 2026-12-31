/// The permissions the app needs, in the order the setup asks for them.
/// Screen recording comes last, because the app has to reopen after it is given.
public enum Permission: String, CaseIterable, Sendable {
    case control, microphone, screen

    /// The name of the list in System Settings. macOS 27.3 has the override list.
    public func title(overrideList: Bool) -> String {
        switch self {
        case .control: overrideList ? "System & App Protection Override" : "Accessibility"
        case .microphone: "Microphone"
        case .screen: "Screen & System Audio Recording"
        }
    }

    /// What it gives the app, for "Let it click and type" before and "It can click and type" afterwards.
    public var ability: String {
        switch self {
        case .control: "click and type"
        case .microphone: "hear you"
        case .screen: "see the window"
        }
    }

    /// "1 of 3"
    public var place: String { "\(Self.allCases.firstIndex(of: self)! + 1) of \(Self.allCases.count)" }
}

/// What macOS allows the app at one moment.
public struct PermissionReport: Equatable, Sendable {
    public let allowed: Set<Permission>
    /// Control was given for chosen apps only. macOS then calls the app trusted but drops its clicks.
    public let choseApps: Bool

    public init(trusted: Bool, trustedForAll: Bool, canPost: Bool, microphone: Bool, screen: Bool) {
        var allowed = Set<Permission>()
        if trustedForAll && canPost { allowed.insert(.control) }
        if microphone { allowed.insert(.microphone) }
        if screen { allowed.insert(.screen) }
        self.allowed = allowed
        choseApps = trusted && !trustedForAll
    }

    /// Reads what `text` wrote in another process.
    public init(text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        allowed = Set(words.compactMap(Permission.init))
        choseApps = words.contains("chosen-apps-only")
    }

    /// One name on each line.
    public var text: String {
        let names = Permission.allCases.filter(allowed.contains).map(\.rawValue)
        return (names + (choseApps ? ["chosen-apps-only"] : [])).joined(separator: "\n")
    }

    /// The first permission that is still missing.
    public var next: Permission? { Permission.allCases.first { !allowed.contains($0) } }

    /// The next thing to press for a permission, and below it what comes then or what it is for. With `isAsked`, macOS asks by
    /// itself, and there is no list.
    public func advice(for permission: Permission, overrideList: Bool, isAsked: Bool) -> (words: String, aside: String) {
        switch permission {
        case .control where choseApps: ("Press ⓘ beside Clear Dive", "Turn on “Control Your Entire Mac and All Apps”")
        case .control where overrideList: ("Press +, then choose Clear Dive", "Then press “Override System Protections”")
        case .control: ("Turn on Clear Dive", "Not in the list? Drag this strip into it")
        case .microphone: (isAsked ? "Press Allow" : "Turn on Clear Dive", "So that it hears you. No sound leaves this Mac")
        case .screen: ("Turn on Clear Dive", "So that it sees the window in front")
        }
    }
}
