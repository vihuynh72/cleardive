/// The permissions the app needs, in the order the setup card asks for them.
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

    /// One line on how to give a permission.
    public func advice(for permission: Permission, overrideList: Bool) -> String {
        switch permission {
        case .control where choseApps:
            "\"Choose Apps\" was picked. Select Clear Dive in the list, then turn on "
                + "\"Control Your Entire Mac and All Apps\""
        case .control where overrideList: "Press +, choose Clear Dive, then \"Override System Protections\""
        case .control: "Turn on the switch for Clear Dive"
        case .microphone: "Press Allow, or turn on the switch for Clear Dive"
        case .screen: "Turn on the switch for Clear Dive. The app then reopens"
        }
    }
}
