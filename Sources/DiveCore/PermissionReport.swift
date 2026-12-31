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

    /// What it is for.
    public var reason: String {
        switch self {
        case .control: "To click, scroll and type"
        case .microphone: "To hear what you want"
        case .screen: "To see what it is working on"
        }
    }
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

    /// How to give a permission in System Settings, in at most two short lines with the aside. With `isAsked`, macOS asks by
    /// itself instead.
    public func advice(for permission: Permission, overrideList: Bool, isAsked: Bool) -> (words: String, aside: String) {
        switch permission {
        case .control where choseApps: ("Press ⓘ beside Clear Dive, turn on\nControl Your Entire Mac and All Apps", "")
        case .control where overrideList: ("Press + and choose Clear Dive,\nthen Override System Protections", "")
        case .control: ("Turn on the switch for Clear Dive", "Not in the list? Drag the icon into it")
        case .microphone where isAsked: ("Press Allow when macOS asks", "")
        case .microphone: ("Turn on the switch for Clear Dive", "")
        case .screen: ("Turn on the switch for Clear Dive", "It then reopens by itself")
        }
    }
}
