import Foundation

/// Something that a person wants done in one of their projects, and how far it has come. It is kept in a file, so that the
/// work goes on after a restart. A job can be older than the app, so everything that is added later has to be optional.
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
        /// Somebody who does not do the work finds out how to tell that it is done, or what is still missing.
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
        /// A question to somebody who has not done the work. The answer is a `JobPlan`.
        case ask(String, saves: Bool)
        /// Its state says how it ended.
        case end(saves: Bool)
    }

    /// The person's own words. Nobody rewrites them.
    public let words: String
    public var checks: [Check] = []
    /// What was decided for the person because their words left it open.
    public var assumed: [String] = []
    public var state = State.planning
    /// What the person has said afterwards, in their own words too.
    public private(set) var later: [String]?
    /// The project's own tests and the like, as they worked in the last job there, so that nobody has to find them again.
    private var known: [Check]?
    /// Rounds without a step forward since the last one.
    public private(set) var tries = 0
    /// Orders since somebody has said what has to be true.
    public private(set) var orders = 0
    /// What nobody could check, for the person to look at.
    public private(set) var unchecked: [String]?
    /// What the words still ask for once all checks pass.
    public private(set) var rest: String?
    /// How often somebody has looked for what is missing, in this part of the work, and how often at a check that seemed wrong.
    private var looks: Int?, objections: Int?
    /// How many parts are behind it.
    private var parts: Int?

    /// Nobody watches it, so it needs an end that it reaches in any case.
    public static let mostOrders = 40
    static let mostParts = 20
    /// A second look at the same part has brought nothing but small things.
    static let mostLooks = 1
    /// Where git finds the project as it was before the work, and the last state in which all was well.
    public static let start = "refs/clear-dive/start", good = "refs/clear-dive/good"
    /// And the project as the person has changed it meanwhile.
    public static let theirs = "refs/clear-dive/theirs"

    public init(words: String, after last: Job? = nil) {
        self.words = words
        known = last.map { $0.checks.filter { $0.kind == .keep && $0.passes } }
    }

    /// The question before the work begins. `about` is what is known about the person.
    public func firstQuestion(lessons: [String] = [], about: [String] = []) -> String {
        JobPlan.order(for: said, known: known ?? [], lessons: lessons, about: about)
    }

    /// Whether the last order needed more than one attempt, so that there is something to learn from it.
    public var hasStumbled: Bool { tries > 0 }

    public var passing: Int { checks.count(where: \.passes) }
    private var open: [Int] { checks.indices.filter { !checks[$0].passes && !checks[$0].isGivenUp } }
    var said: String { ([words] + (later ?? []).map { "Later they said: \($0)" }).joined(separator: "\n") }

    // MARK: - What has to be true

    /// All that has to be true when an answer counts, the new ones at the end.
    public func checks(with plan: JobPlan) -> [Check] {
        let left = Set(plan.drop ?? [])
        return checks.enumerated().filter { !left.contains($0.offset + 1) }.map(\.element)
            + plan.checks.map { Check(claim: $0.claim, script: $0.script, kind: $0.kind) }
    }

    /// What is new cannot be true yet, and what has to stay true must be.
    private static func isRight(_ check: Check) -> Bool { check.passes == (check.kind == .keep) }

    /// What to say to somebody whose checks cannot be used as they are, after these have run on the untouched project. Nil when
    /// they can, and later on, when one that passes already only means that nothing is missing there.
    public func corrections(to plan: JobPlan, _ tried: [Check]) -> String? {
        let odd = tried.filter { !Self.isRight($0) }
        guard checks.isEmpty, !odd.isEmpty || !tried.contains(where: { $0.kind != .keep }) else { return nil }
        return JobPlan.corrections(odd)
    }

    /// Takes such an answer, after everything that has to be true has run.
    public mutating func take(_ plan: JobPlan, _ tried: [Check]) -> Next {
        let isFirst = checks.isEmpty, wasLook = open.isEmpty, hadRest = !(rest ?? "").isEmpty
        let new = tried.suffix(plan.checks.count)
        // Nothing may get lost without a word, above all not the tests of the project.
        let odd = isFirst ? new.filter { !Self.isRight($0) }.map(\.claim) : []
        // A remark that nobody can show is none. But a better check for something that was built already may well pass.
        checks = tried.dropLast(plan.checks.count) + (wasLook ? new.filter(Self.isRight) : Array(new))
        assumed += plan.assumed.filter { !assumed.contains($0) }
        unchecked = (unchecked ?? []) + ((plan.unchecked ?? []) + odd).filter { unchecked?.contains($0) != true }
        // Whoever was only asked about a check has not thought about what is still to come.
        if wasLook { rest = plan.rest }
        state = .working
        if let first = open.first {
            if wasLook { (looks, objections) = (hadRest ? 0 : looks, 0) }
            if wasLook, hadRest { parts = (parts ?? 0) + 1 }
            (tries, orders) = (0, 1)
            return .order("\(brief(isFirst: isFirst))\nBegin with this one: \(told(first, checks))", saves: false)
        }
        if isFirst { return end(.stuck("I found no way to check when this is done."), saves: false) }
        guard wasLook else { return passed() }
        return end((rest ?? "").isEmpty ? .done : .stuck("Not done: \(rest!)"), saves: true)
    }

    /// The person has said more about it, or only that it should go on. Either way everything gets new attempts.
    public mutating func hear(_ text: String?) -> Next {
        if let text { later = (later ?? []) + [text] }
        for i in checks.indices { checks[i].isGivenUp = false }
        (state, tries, orders, looks, objections, parts) = (.planning, 0, 0, nil, nil, nil)
        if checks.isEmpty { return .ask(JobPlan.order(for: said), saves: false) }
        if text != nil { return .ask(JobPlan.order(for: self, because: .more), saves: false) }
        guard let first = open.first else { return passed() }
        (state, orders) = (.working, 1)
        return .order("\(brief(isFirst: false))\nBegin with this one: \(told(first, checks))", saves: false)
    }

    /// The person has changed the same files meanwhile. That is one more thing that has to be true, and all others with it.
    public mutating func bringTogether(_ files: [String]) -> Next {
        checks.removeAll { $0.script == Self.together }
        checks.append(Check(claim: "It fits with what you have changed meanwhile", script: Self.together, kind: .new))
        checks[checks.count - 1].output = "Both have changed: \(files.joined(separator: ", "))"
        return hear(nil)
    }

    private static let together = """
        git merge-base --is-ancestor \(theirs) HEAD || { echo 'The person has gone on with the project meanwhile. Merge \(theirs) into this branch, so that what both sides wanted stays. Where they really exclude each other, theirs counts.'; exit 1; }
        """

    /// An order for a session that was not there before. Some orders say everything anyway.
    public func told(again order: String) -> String {
        order.hasPrefix(words) ? order : "\(checks.isEmpty ? JobPlan.order(for: said) : brief(isFirst: false))\n\(order)"
    }

    /// Everything that a session has to know, because it may be a new one.
    private func brief(isFirst: Bool) -> String {
        let seen = checks.filter { $0.kind != .secret }, hidden = checks.count - seen.count
        let list = seen.enumerated().map { "\($0 + 1). \($1.claim)\($1.passes ? " (true already, and it has to stay so)" : "")\n\($1.script.indented)" }
        return """
            \(said)

            That is what a person wants done in this project. They said it aloud, so words can be misheard, above all names. You work on a copy of it, alone and for as long as it takes. They are not there to answer, so where something is open, decide what they most likely want and go on.\(isFirst ? "" : " Others have worked on it before you: look at the log of git, and at what is not committed yet.")

            It is done when these checks pass. The app runs them after each of your turns:
            \(list.joined(separator: "\n"))\(hidden == 0 ? "" : "\nThere are \(hidden) more that you do not see. They test the same things in another way.")

            - Go on until all of them pass. A summary of what comes next, an offer to go on, or a good place to report is no reason to stop.
            - Look whether something exists before you write it, and keep to the way this project does things.
            - Do not special-case the checks to make them pass. A test of the project changes only where their words make it wrong, and then "did" says so.
            - When a check is wrong or cannot pass here, answer with "stuck" and say why in "next". Somebody else then looks at it.
            - There is no internet here, no screen and no keychain, and nothing outside this folder can be read or changed. That is meant to be so. A headless browser starts only where the app runs the checks.
            - Commit every piece that stands by itself, the way this project writes its commits, and leave the commits that are there as they are.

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

        // What was given up can come right with something else.
        if tried.allSatisfy(\.passes) {
            checks = tried
            return passed()
        }
        // A check that can never pass would cost all attempts, so somebody else looks at it first. Often it is right.
        if !isForward, report.state == .stuck, !report.next.isEmpty, (objections ?? 0) < 2 {
            (state, objections) = (.planning, (objections ?? 0) + 1)
            return .ask(JobPlan.order(for: self, because: .objection(report.next)), saves: false)
        }
        tries = isForward ? 0 : tries + 1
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
        if tries == 0 { return .startAfresh("\(brief(isFirst: false))\nBegin with this one: \(told(first, tried))") }
        // It can have got this one right and broken another.
        let broken = lost.map { "This was true before and is not any more: \(told($0, tried))" }
        let wrong = (broken + open.filter { !tried[$0].passes }.prefix(1).map { told($0, tried) }).joined(separator: "\n\n")
        if tries == 3 {
            let last = [report.did, report.next].filter { !$0.isEmpty }.joined(separator: " ")
            return .startAfresh("""
                \(brief(isFirst: false))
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

    /// All checks pass. The one who has done the work is not asked whether that is all, but somebody else is.
    private mutating func passed() -> Next {
        guard (looks ?? 0) < Self.mostLooks || !(rest ?? "").isEmpty else { return end(.done, saves: true) }
        guard (parts ?? 0) < Self.mostParts else { return end(.stuck("Not done: \(rest!)"), saves: true) }
        (state, looks) = (.planning, (looks ?? 0) + 1)
        return .ask(JobPlan.order(for: self, because: .allPass), saves: true)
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
        return check.claim + (check.output.isEmpty ? "" : "\nIt printed:\n\(String(check.output.suffix(3000)).indented)")
    }
}
