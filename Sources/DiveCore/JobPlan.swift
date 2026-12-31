import Foundation

/// What is found out before the work begins: how to tell that it is done.
public struct JobPlan: Codable, Equatable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public let claim, script: String
        public let kind: Job.Check.Kind
    }

    public let checks: [Check]
    public let assumed: [String]

    /// What a session is asked before it may change anything.
    public static func order(for words: String) -> String {
        """
        \(words)

        That is what a person wants done in this project. Somebody else will do the work, alone and over hours. Before they start, find out how to tell that it is done, and answer with checks. You only look: change nothing in the project.

        Read CLAUDE.md, the README and what else you need, and find out how the project is built and tested. Try your checks before you answer.

        A check is a claim and a script.
        - The claim is one short sentence as the person would say it, such as "The contact form sends a mail".
        - The script is for bash and runs in the folder of the project. It ends with 0 when the claim is true, and otherwise with another number, after it has printed what is wrong. It has two minutes and no internet, only this Mac itself. It ends whatever it starts, and does not rely on a file that the work could change to get around it.

        There are three kinds:
        - "keep": what is true today and has to stay true: the project's own tests, its linter, its build. One to three of them. Each passes today.
        - "new": what the work has to make true, two to eight of them, in the order in which it is best built. Each fails today. Check from the outside, the way a person would use it: start the program and look at what comes out. That a file or a function is there proves nothing.
        - "secret": one to three more, which whoever does the work never gets to see. They test the same claims with other examples, and catch somebody who writes code only to pass the others. Each fails today.

        Where their words leave something open, decide what this person most likely wants, and put what you decided into "assumed", one short sentence each. They are not there to answer.
        """
    }

    /// For the second try, when nothing that could be used came out of the first one.
    public static let again = """
        None of the checks for something new can be used: each of them passes already, before anybody has done anything. So they do not test what the person wants. Look at what is there today, and answer again with checks that fail as long as the work is not done.
        """

    public static let schema = """
        {"type":"object","additionalProperties":false,"required":["checks","assumed"],"properties":{\
        "checks":{"type":"array","minItems":1,"maxItems":16,"items":{"type":"object","additionalProperties":false,\
        "required":["claim","script","kind"],"properties":{\
        "claim":{"type":"string","description":"One short sentence for the person"},\
        "script":{"type":"string","description":"For bash"},\
        "kind":{"type":"string","enum":["keep","new","secret"]}}}},\
        "assumed":{"type":"array","items":{"type":"string"}}}}
        """
}
