/// Finds an app by the name a person says, which is often not its full name.
public struct AppNames<App: Equatable> {
    private var full: [String: App] = [:]
    private var short: [String: [App]] = [:]

    /// An app can have several names. Where two apps share one, the last of them has it.
    public init(_ apps: [(name: String, app: App)]) {
        for (name, app) in apps {
            let words = Self.words(name)
            guard !words.isEmpty else { continue }
            full[words.joined()] = app
            // "Keynote" for Keynote Creator Studio, "Chrome" for Google Chrome.
            var parts = Set((1..<max(words.count, 1)).flatMap { [words.prefix($0).joined(), words.suffix($0).joined()] })
            // "VS Code" for Visual Studio Code.
            if words.count > 2 { parts.insert(words.dropLast().map { String($0.prefix(1)) }.joined() + words.last!) }
            for part in parts { short[part, default: []].append(app) }
        }
    }

    /// Nil for a name that no app has, or that is short for more than one.
    public subscript(name: String) -> App? {
        let words = Self.words(name)
        return find(words) ?? (words.first == "apple" ? find(words.dropFirst()) : nil)
    }

    private func find(_ words: some Collection<String>) -> App? {
        let said = words.joined()
        let matches = short[said] ?? []
        return full[said] ?? matches.first.flatMap { one in matches.allSatisfy { $0 == one } ? one : nil }
    }

    /// Joined without spaces afterwards, because "Face Time" and "what's app" are heard that way.
    private static func words(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" }
            // "VS Code" is heard as "versus code".
            .map { $0 == "versus" ? "vs" : String($0) }
    }
}
