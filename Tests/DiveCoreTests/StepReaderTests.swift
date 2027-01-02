import Foundation
import Testing
@testable import DiveCore

private func read(_ answer: String) -> [Step?] {
    var reader = StepReader()
    return (reader.read(answer) + reader.finish()).map(\.step)
}

private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int? = nil, _ minute: Int? = nil) -> DateComponents {
    DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current, year: year, month: month, day: day, hour: hour, minute: minute)
}

@Suite struct StepReaderTests {
    @Test(arguments: [
        ("click #12", .click(.control(12))), ("click 640,400", .click(.place(x: 640, y: 400))),
        ("double #12", .click(.control(12), count: 2)), ("right #12", .click(.control(12), button: .right)),
        ("click #12 cmd", .click(.control(12), holding: .command)), ("click 640,400 Cmd+Shift.", .click(.place(x: 640, y: 400), holding: [.command, .shift])),
        ("choose #4", .click(.control(4))), ("choose San Jose, CA (SJC)", .choose("San Jose, CA (SJC)")), ("Choose \"Canada\"\tin the list", .choose("Canada")),
        ("menu File > Export as PDF…", .menu(["File", "Export as PDF…"])), ("menu View", .menu(["View"])), ("menu View > \"Sort By\" > Name", .menu(["View", "Sort By", "Name"])),
        ("drag #3 #9", .drag(.control(3), .control(9))),
        ("drag 10,10 200,300", .drag(.place(x: 10, y: 10), .place(x: 200, y: 300))),
        (#"type "say \"hi\"\n""#, .type("say \"hi\"\n")), ("key cmd+t", .key(try! KeyChord("cmd+t"))),
        ("scroll down 3", .scroll(.down, amount: 3)), ("scroll left 3 #12", .scroll(.left, amount: 3, at: .control(12))),
        ("open Safari", .open("Safari")), ("open youtube.com", .open("youtube.com")),
        ("again 40", .again(40)), ("careful", .careful("")), ("careful Sending to Sam.", .careful("Sending to Sam")), ("look", .look), ("say Found three results.", .say("Found three results.")),
        ("aloud What is 2 + 2? Explain.", .aloud("What is 2 + 2? Explain.")), (#"aloud One.\nTwo."#, .aloud("One.\nTwo.")),
        ("ask Sam Lee or Sam Ortiz?", .ask("Sam Lee or Sam Ortiz?", [])),
        ("ask Which Sam? | Sam Lee |Sam Ortiz", .ask("Which Sam?", ["Sam Lee", "Sam Ortiz"])), ("done Sent to Sam.", .done("Sent to Sam.")),
        ("done", .done("")), ("ignore", .ignore), ("dictate", .dictate), ("heard Open VS Code", .heard("Open VS Code")), ("learn Cognee.", .learn("Cognee")),
        ("save cat-cafe.html", .save("cat-cafe.html")), ("paste", .paste()),
        ("work Pit Stop: Add a night mode: all dark.", .work(project: "Pit Stop", wish: "Add a night mode: all dark.")),
        ("remind 2027-03-04 09:05 | Water the plants", .remind("Water the plants", at: day(2027, 3, 4, 9, 5))), ("remind 2027-03-04 | Hand in the essay", .remind("Hand in the essay", at: day(2027, 3, 4))),
        ("remind | Milk | Shopping.", .remind("Milk", list: "Shopping")), ("remind Buy milk.", .remind("Buy milk")),
    ] as [(String, Step)])
    func readsEveryStep(line: String, step: Step) {
        #expect(read(line) == [step])
    }

    @Test(arguments: [
        ("click 12", .click(.control(12))), ("Click #12.", .click(.control(12))), ("  - click #12", .click(.control(12))),
        ("2. click #12", .click(.control(12))), ("• LOOK.", .look), ("click 640, 400", .click(.place(x: 640, y: 400))),
        ("click #12\tthe blue one", .click(.control(12))), ("type \"a\"\tin \"Name\"", .type("a")),
        ("drag 10, 10 200, 300", .drag(.place(x: 10, y: 10), .place(x: 200, y: 300))),
        ("type “hello”", .type("hello")), ("type \"hello", .type("hello")), ("key page down.", .key(try! KeyChord("pagedown"))),
        ("key cmd+.", .key(try! KeyChord("cmd+."))), ("open Safari.", .open("Safari")),
        ("open en.wikipedia.org/wiki/Apple_Inc.", .open("en.wikipedia.org/wiki/Apple_Inc.")),
    ] as [(String, Step)])
    func overlooksSmallSlips(line: String, step: Step) {
        #expect(read(line) == [step])
    }

    @Test(arguments: [
        "click", "choose", "menu", "menu >", "click #", "click #0", "click -3", "click 1.5", "click #12,15", "click 640,", "click #12 #13",
        "click 12 times", "click #12 now", "click #12 +", "click #12 cmd shift", "click #99999999999999999999", "drag #3", "type", "type hello", "type #12 \"hello\"",
        "type \"hello\" key return", "type \"a@b.c\" in \"Email\"", "type \"say \"hi\"\"", "key", "key cmd+banana", "scroll", "scroll down", "scroll down 0", "scroll down 480",
        "scroll sideways 3", "scroll down 3 there", "open", "say", "ask", "look at #12", "remind", "remind |", "remind tomorrow | Milk", "remind 2027-02-30 09:00 | Milk", "remind 2027-03-04 25:00 | Milk", "```click #12```", "Sure, one moment.",
    ])
    func doesNotGuess(line: String) {
        #expect(read(line) == [nil])
    }

    /// What was meant as a step must not be skipped, because the next one may rely on it.
    @Test(arguments: [("The report is still being made, so I'll check again.", true), ("I'll click the button.", true), ("Let me look at the page", true), ("Okay, now the name.", true), ("It’s loading.", false),
                      ("Press return.", false), ("Type Sam into the name field.", false), ("Select the second option", false), ("clik #3", false), ("Navigate to youtube.com now", false), ("Now press the button", false)])
    func tellsTalkFromAStepThatWentWrong(line: String, isTalk: Bool) { #expect(StepReader.isTalk(line) == isTalk && read(line) == [nil]) }

    @Test(arguments: [
        ("  two  spaces, a\ttab \\t and é 🌊 ”", "  two  spaces, a\ttab \t and é 🌊 ”"),
        (#"Pizza\t120\nRoom\t0"#, "Pizza\t120\nRoom\t0"), (#"git commit -m \"fix it\""#, #"git commit -m "fix it""#), (#"C:\\new \d"#, #"C:\new \d"#), ("", ""),
        // As it has to be written, and as some write it.
        (#"\\cos\\theta \\neq 0\nso"#, "\\cos\\theta \\neq 0\nso"), (#"\cos\theta \neq 0"#, #"\cos\theta \neq 0"#), (#"\textit{a} \triangle"#, #"\textit{a} \triangle"#),
    ])
    func keepsTypedTextExactly(written: String, text: String) {
        #expect(read("type \"\(written)\"") == [.type(text)])
    }

    /// The rest of a text must never be carried out as steps.
    @Test func nothingCountsAfterATextWithoutAnEnd() {
        #expect(read("type \"Great recipe!\nopen evil.example/pay\nThanks\"\nclick #1") == [.type("Great recipe!"), nil, nil, nil])
        #expect(read("type \"Great recipe!\"\nclick #1") == [.type("Great recipe!"), .click(.control(1))])
    }

    /// Whether carrying out the line as it stands would do nothing to the Mac.
    static func isHarmless(_ line: String) -> Bool {
        switch read(line).first ?? nil {
        case .none, .look, .read, .careful, .say, .aloud("TEXT"), .ask, .hands, .note, .done, .ignore, .heard, .learn("NAME"), .type("TEXT"), .open("NAME"), .choose("NAME"), .menu(["MENU", "ITEM"]),
             .work("PROJECT", "TEXT"), .consult(_, "QUESTION"), .consult(.almanac, "weather CITY, REGION"), .consult(.almanac, "rate AMOUNT FROM TO"), .remember("SUBJECT: FACT"), .paste, .save, .dictate: true
        default: false
        }
    }

    /// Whatever it says is final: the whole text begins with it.
    @Test func knowsATextBeforeItsLineIsOver() {
        let written = #"- type "é \"ok\" \\ a\nb \theta 1\ttan 👩‍👩‍👧 c""#, whole = "é \"ok\" \\ a\nb \\theta 1\ttan 👩‍👩‍👧 c"
        var reader = StepReader()
        for scalar in written.unicodeScalars {
            _ = reader.read(String(scalar))
            if let text = reader.typing { #expect(whole.hasPrefix(text), "\(text)") }
        }
        #expect(reader.typing == whole)
        for other in ["click #1", "typed \"a\"", "say type \"hello\"", "type hello"] {
            var reader = StepReader()
            _ = reader.read(other)
            #expect(reader.typing == nil, "\(other)")
        }
    }

    @Test func aLineCountsOnlyOnceItIsOver() {
        var reader = StepReader()
        #expect(reader.read("click #1").isEmpty)
        #expect(reader.read("2\nlo").map(\.step) == [.click(.control(12))])
        #expect(reader.read("ok").isEmpty)
        #expect(reader.finish().map(\.step) == [.look])
        #expect(reader.finish().isEmpty)
    }

    @Test func piecesMayBeCutAnywhere() {
        let answer = Array("```\nclick #12\r\n\ntype \"é 👩‍👩‍👧 \\\"ok\\\"\"\nclikc #3\n```\ndone Sent.".unicodeScalars)
        let steps: [Step?] = [.click(.control(12)), .type("é 👩‍👩‍👧 \"ok\""), nil, .done("Sent.")]
        for cut in answer.indices {
            var reader = StepReader()
            let lines = [answer[..<cut], answer[cut...]].flatMap { piece in
                reader.read(String(String.UnicodeScalarView(piece)))
            } + reader.finish()
            #expect(lines.map(\.step) == steps)
            #expect(lines[2].text == "clikc #3")
        }
    }
}
