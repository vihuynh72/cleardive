import Foundation

/// Something that a person wants done in one of their projects, and how far it has come. It is kept in a file, so that the
/// work goes on after a restart.
public struct Job: Codable, Equatable, Sendable {
    /// One thing that has to be true in the end.
    public struct Check: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// It is true today and has to stay so, such as the project's own tests.
            case keep
            /// It becomes true with the work.
            case new
            /// Like `new`, but the session does not get to see it. Otherwise it could write code that only passes the checks.
            case secret
        }

        /// In a sentence for the person, such as "The contact form sends a mail".
        public let claim: String
        /// For a shell. It ends with 0 when the claim is true, and prints what is wrong when it is not.
        public let script: String
        public let kind: Kind
        public var passes = false
        /// The end of what it printed when it failed last.
        public var output = ""
        /// Several attempts at it came to nothing.
        public var isGivenUp = false

        public init(claim: String, script: String, kind: Kind) { (self.claim, self.script, self.kind) = (claim, script, kind) }
    }

    public enum State: Codable, Equatable, Sendable {
        /// Somebody finds out how to tell that it is done.
        case planning
        case working
        case done
        /// It does not get any further by itself, and why.
        case stuck(String)
        case stopped
    }

    /// What has to happen next.
    public enum Next: Equatable, Sendable {
        /// `saves` when the last round was a step forward.
        case order(String, saves: Bool)
        /// Back to what was saved last, and a new session with the strongest model.
        case startAfresh(String)
        /// Its state says how it ended.
        case end(saves: Bool)
    }

    /// The person's own words. Nobody rewrites them.
    public let words: String
    public var checks: [Check] = []
    /// What was decided for the person because their words left it open.
    public var assumed: [String] = []
    public var state = State.planning
    /// Rounds without a step forward since the last one.
    public private(set) var tries = 0
    public private(set) var orders = 0

    /// Nobody watches it, so it needs an end that it reaches in any case.
    public static let mostOrders = 40

    public init(words: String) { self.words = words }

    public var passing: Int { checks.count(where: \.passes) }
    private var open: [Int] { checks.indices.filter { !checks[$0].passes && !checks[$0].isGivenUp } }

    // MARK: - Before the work

    /// Takes the checks after they have run on the untouched project. One that says the wrong thing there is worth nothing:
    /// what is new cannot be true yet, and what has to stay true must be. False when nothing is left to work for.
    public mutating func begin(with tried: [Check]) -> Bool {
        checks = tried.filter { $0.passes == ($0.kind == .keep) }
        return checks.contains { $0.kind != .keep }
    }

    public mutating func firstOrder() -> String {
        (state, tries, orders) = (.working, 0, orders + 1)
        return start + "\nBegin with this one: \(checks[open[0]].claim)"
    }

    /// An order for a session that was not there before. Some orders say everything anyway.
    public func told(again order: String) -> String {
        order.hasPrefix(words) ? order : "\(state == .planning ? JobPlan.order(for: words) : start)\n\(order)"
    }

    /// Everything that a session has to know, because it may be a new one.
    private var start: String {
        let seen = checks.filter { $0.kind != .secret }, hidden = checks.count - seen.count
        let list = seen.enumerated().map { "\($0 + 1). \($1.claim)\n\(Self.indented($1.script))" }.joined(separator: "\n")
        return """
            \(words)

            That is what a person wants done in this project. You work on a copy of it, alone and for as long as it takes. They are not there to answer, so where something is open, decide what they most likely want and go on.

            It is done when these checks pass. The app runs them after each of your turns:
            \(list)\(hidden == 0 ? "" : "\nThere are \(hidden) more that you do not see. They test the same things in another way.")

            - Look whether something exists before you write it, and keep to the way this project does things.
            - Do not special-case the checks to make them pass. When one is wrong, say why in "next".
            - There is no internet here, and nothing outside this folder can be read or changed. That is meant to be so. When you need something from there, say in "next" what it is.
            - Do not commit. The app saves your work whenever it has come a step further.

            """
    }

    // MARK: - After each round

    /// Takes the checks after they have run on what the session has made of the project, and says how it goes on.
    /// `report` is what the session said about its turn, which decides nothing.
    public mutating func take(_ tried: [Check], after report: WorkReport) -> Next {
        let gained = tried.indices.filter { tried[$0].passes && !checks[$0].passes }
        let lost = tried.indices.filter { !tried[$0].passes && checks[$0].passes }
        let isForward = !gained.isEmpty && lost.isEmpty
        if isForward { checks = tried } else { for i in open { checks[i].output = tried[i].output } }
        tries = isForward ? 0 : tries + 1

        // What was given up can come right with something else.
        if tried.allSatisfy(\.passes) { return end(.done, saves: true) }
        if tries > 3 {
            // Nobody gets this one right for now. The others may still work without it.
            checks[open[0]].isGivenUp = true
            tries = 0
        }
        guard let first = open.first else { return end(.stuck(missing), saves: isForward) }
        guard orders < Self.mostOrders else { return end(.stuck("It took more than \(Self.mostOrders) rounds. \(missing)"), saves: isForward) }
        orders += 1

        if isForward {
            return .order("\(passing) of \(checks.count) checks pass now, and your work is saved. Next: \(told(first, tried))", saves: true)
        }
        if tries == 0 { return .startAfresh(start + "\nBegin with this one: \(told(first, tried))") }
        // It can have got this one right and broken another.
        let broken = lost.map { "This was true before and is not any more: \(told($0, tried))" }
        let wrong = (broken + open.filter { !tried[$0].passes }.prefix(1).map { told($0, tried) }).joined(separator: "\n\n")
        if tries == 3 {
            let last = [report.did, report.next].filter { !$0.isEmpty }.joined(separator: " ")
            return .startAfresh("""
                \(start)
                Begin with this one: \(checks[first].claim)
                Somebody else has tried it three times, and what they changed is gone. Take another way than they did.\(last.isEmpty ? "" : " Their last words: \(last)")
                This was wrong in the end:
                \(wrong)
                """)
        }
        return .order("""
            The app has run the checks after your turn, and this is wrong:

            \(wrong)

            Find the cause, fix it, and run it yourself to see that it holds.
            """, saves: false)
    }

    /// In the middle of the work the plan can be used up, or the person says stop.
    private mutating func end(_ how: State, saves: Bool) -> Next {
        state = how
        return .end(saves: saves)
    }

    private var missing: String {
        "Not done: " + checks.filter { !$0.passes }.map(\.claim).joined(separator: ", ")
    }

    /// A check with what it printed. Of a secret one only the claim, or it would be secret no longer.
    private func told(_ number: Int, _ tried: [Check]) -> String {
        let check = tried[number]
        guard check.kind != .secret else { return check.claim }
        return check.claim + (check.output.isEmpty ? "" : "\nIt printed:\n\(Self.indented(String(check.output.suffix(3000))))")
    }

    private static func indented(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { "    \($0)" }.joined(separator: "\n")
    }
}
