extension Step {
    /// What is written down while the step is carried out. Empty for what is said in other ways.
    public func summary(in scene: Scene) -> String {
        switch self {
        case .click(let target, .right, _, _): "Right-clicking \(name(of: target, in: scene))"
        case .click(let target, _, let count, _): "\(count > 1 ? "Opening" : "Clicking") \(name(of: target, in: scene))"
        case .choose(let name): "Clicking \(Self.short(name))"
        case .menu(let path): "Choosing \(Self.short(path.last ?? ""))"
        case .again: "Clicking what looks the same"
        case .drag(let start, let end): "Dragging \(name(of: start, in: scene)) to \(name(of: end, in: scene))"
        case .type(let text): "Typing \(Self.short(text))"
        case .key(let chord): "Pressing \(chord.signs)"
        case .scroll(let direction, _, _): "Scrolling \(direction)"
        case .open(let name): "Opening \(name)"
        case .window(.full): "Making the window fill the screen"
        case .window(let place): "Putting the window \(place == .middle ? "in the middle" : ["left", "right"].contains(place.rawValue) ? "on the \(place)" : "at the \(place)")"
        case .work(let project, let wish): wish.lowercased() == "stop" ? "Stopping the work on \(project)" : "Starting to work on \(project)"
        case .remind: "Setting a reminder"
        case .aloud: "Reading aloud"
        case .consult(.thinker, _): Self.thinking
        case .consult(.finder, let question): "Looking up: \(Self.short(question))"
        case .consult(.almanac, let question): question.hasPrefix("rate") ? "Checking the rate" : "Checking the weather"
        case .paste(let text): "Putting in \(Self.short(text?.words ?? ""))"
        case .save(let name, _): "Opening \(name)"
        case .read: "Reading the page"
        case .careful, .look, .say, .ask, .hands, .level, .note, .done, .ignore, .heard, .learn, .remember, .dictate: ""
        }
    }

    private func name(of target: Target, in scene: Scene) -> String {
        guard case .control(let number) = target, scene.controls.indices.contains(number - 1) else { return "that spot" }
        let control = scene.controls[number - 1]
        return control.name.isEmpty ? "the \(control.kind)" : Self.short(control.name)
    }

    /// One line, and not a long one.
    private static func short(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 40 ? line.prefix(38) + "…" : line
    }
}

/// What the notch takes from a summary.
extension Step {
    /// The text that was put in.
    static func typed(in summary: String) -> String? {
        ["Typing ", "Putting in "].first(where: summary.hasPrefix).map { String(summary.dropFirst($0.count)) }
    }

    /// What a helper does once it knows the way.
    static let writing = "Writing it", thinking = "Thinking it through"

    /// Whether it is what a helper does. That can take a minute, and nothing else may happen meanwhile.
    static func asksAHelper(_ summary: String) -> Bool { [thinking, writing, "Checking the rate", "Checking the weather"].contains(summary) || summary.hasPrefix("Looking up: ") }
}
