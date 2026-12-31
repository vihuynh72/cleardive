import Foundation

/// What somebody answers who has not done the work: how to tell that it is done, and later on what is still missing.
public struct JobPlan: Codable, Equatable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public let claim, script: String
        public let kind: Job.Check.Kind
    }

    public let checks: [Check]
    public let assumed: [String]
    /// What no script can tell, such as how it looks, and what only the person can do.
    public var unchecked: [String]?
    /// What the words still ask for when all of this is true.
    public var rest: String?
    /// The numbers of checks that were there already and do not count any more.
    public var drop: [Int]?

    /// The question before the work begins.
    static func order(for words: String, known: [Job.Check] = [], lessons: [String] = [], about: [String] = []) -> String {
        func list(_ title: String, _ lines: [String]) -> String { lines.isEmpty ? "" : "\n\(title)\n\(lines.joined(separator: "\n"))\n" }
        return """
        \(words)

        That is what a person wants done in this project. They said it aloud, so words can be misheard, above all names. Somebody else will do the work, alone and over hours. Before they start, find out how to tell that it is done, and answer with checks.

        Read CLAUDE.md, the README and what else you need, and find out how the project is built and tested. When the words only name the project, or ask to finish it, its own plan or list of open points says what is wanted: take those in their order.

        \(list("What is known about them:", about.map { "- \($0)" }))\(list("Learned here before:", lessons.map { "- \($0)" }))\
        \(list("These worked here the last time. Take them over as they are, unless the project has changed:", known.map { "- keep: \($0.claim)\n\($0.script.indented)" }))
        \(rules)
        Give one to three of the kind "keep", two to eight "new" in the order in which it is best built, and one to three "secret". Run every script before you answer.
        """
    }

    /// For checks that say something else than they should.
    static func corrections(_ odd: [Job.Check]) -> String {
        let list = odd.map { check in
            check.kind == .keep ? "- \"\(check.claim)\" is there to stay true, but it fails now. It printed:\n\(check.output.indented)"
                : "- \"\(check.claim)\" is new, but it passes already, before anybody has done anything. So it does not test what the person wants."
        }
        return """
            The app has run your checks in a fresh copy of the project, and they do not all say what they should:
            \((list.isEmpty ? ["- None of them is new."] : list).joined(separator: "\n"))

            Find out why, correct them, and give the whole list again. What cannot be checked here goes into "unchecked".
            """
    }

    /// Why somebody looks at a job again.
    enum Reason {
        case allPass
        /// Whoever does the work says that something about the checks is wrong.
        case objection(String)
        /// The person has said more.
        case more
    }

    /// The question once there are checks.
    static func order(for job: Job, because reason: Reason) -> String {
        let list = job.checks.enumerated().map { number, check in
            "\(number + 1). \(check.claim) (\(check.passes ? "passes" : "fails"))\n\(check.script.indented)"
                + (check.passes || check.output.isEmpty ? "" : "\n   It printed:\n\(String(check.output.suffix(1500)).indented)")
        }.joined(separator: "\n")
        let rest = job.rest ?? "", known = (job.unchecked ?? []).map { "\n- \($0)" }.joined()
        let ask = switch reason {
        case .objection(let what):
            """
            Whoever does the work says this about the checks:
            \(what.indented)

            Find out whether that is right. When a check is wrong, or asks for something that cannot be had here, put its number into "drop", and give a better one for the same claim if there is one. When the checks are right, answer with an empty list.
            """
        case .more:
            """
            The last of their sentences is new, and all these checks are older. Answer with checks for what it adds or changes, and put the numbers of those that it makes wrong into "drop".
            """
        case .allPass:
            """
            They all pass, which proves little. Find what this person would miss, and answer with checks for it:
            - What does not do what their words ask for, and what worked before and is broken now. Use it the way they would: with odd input, with none, and a second time. Look too whether a test of the project was weakened.
            - What their words ask for and nobody has done.\(rest.isEmpty ? "" : " By the plan so far that is: \(rest)")
            Nothing about style, and nothing that they did not ask for. An empty list is a good answer, and then the work is done.
            """
        }
        return """
            \(job.said)

            That is what a person wants done in this project. Somebody else is at work on it, and you have not done any of it. `git diff \(Job.start)` shows what has changed since the beginning. These checks decide when it is done:
            \(list)\(known.isEmpty ? "" : "\n\nThey know already that nobody can check this here, so leave it out:\(known)")

            \(ask)

            \(rules)
            Only "new" and "secret" ones are asked for now. Run every script before you answer.
            """
    }

    /// What a check is. For every question, because each goes to somebody who was not there before.
    private static let rules = """
        This folder is a copy that nobody needs afterwards, so try in it what you like. There is no internet here, no screen and no keychain, only this Mac itself. A headless browser does not start for you, but it does where the app runs the checks.

        A check is a claim and a script.
        - The claim is one short sentence as the person would say it, such as "The contact form sends a mail".
        - The script is for bash and runs in the folder of the project. It ends with 0 when the claim is true, and otherwise with another number, after it has printed what is wrong. It has ten minutes. It starts what it needs, a server on a port of its own above 20000, and ends it. It does not rely on a file that the work could change to get around it.

        There are three kinds:
        - "keep": what is true today and has to stay true: the project's own tests, its linter, its build. Each passes today.
        - "new": what the work has to make true. Each fails today, and for the right reason. Check from the outside, the way a person would use it: start the program and look at what comes out. That a file or a function is there proves nothing. Where it is not plain to see that a script can pass at all, build the thing quickly in this copy and try it on that.
        - "secret": like "new", but whoever does the work never gets to see it. It tests the same claims with other examples, and catches somebody who writes code only to pass the others.
        Where what they want contradicts an old test, no check may hold on to that test.

        Where their words leave something open, decide what this person most likely wants, and put what you decided into "assumed", one short sentence each, the most important first. They are not there to answer.
        What no script can tell, such as how it looks, goes into "unchecked", and so does what only they can do, such as to publish it or to bring a key: a few words each, and only what matters to them.
        When their words ask for more than one person builds in a day, take the first part of it, and say in "rest" what is still to come. Otherwise "rest" is empty.
        """

    public static let schema = """
        {"type":"object","additionalProperties":false,"required":["checks","assumed","unchecked","rest"],"properties":{\
        "checks":{"type":"array","maxItems":16,"items":{"type":"object","additionalProperties":false,\
        "required":["claim","script","kind"],"properties":{\
        "claim":{"type":"string","description":"One short sentence for the person"},\
        "script":{"type":"string","description":"For bash"},\
        "kind":{"type":"string","enum":["keep","new","secret"]}}}},\
        "assumed":{"type":"array","maxItems":5,"items":{"type":"string"}},\
        "unchecked":{"type":"array","maxItems":3,"items":{"type":"string","description":"At most 10 words"}},\
        "rest":{"type":"string","description":"What is still to come after these checks. Empty when that is all"},\
        "drop":{"type":"array","items":{"type":"integer"},"description":"Only when you were asked about checks that are there: the numbers of those that do not count any more"}}}
        """
}

extension String {
    var indented: String { split(separator: "\n", omittingEmptySubsequences: false).map { "    \($0)" }.joined(separator: "\n") }
}
