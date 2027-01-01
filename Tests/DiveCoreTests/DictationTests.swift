@testable import DiveCore
import Testing

struct DictationTests {
    @Test(arguments: [
        ("I hope you're well.", [.write("I hope you're well.")]),
        ("Dear Sam, new line, I hope you're doing well. New paragraph, the second thing is the budget.",
         [.write("Dear Sam,\nI hope you're doing well.\n\nThe second thing is the budget.")]),
        ("Dear Sam Newline, I hope you're doing well.", [.write("Dear Sam\nI hope you're doing well.")]),
        ("That adds a new line of products to the store.", [.write("That adds a new line of products to the store.")]),
        ("It has to begin on a new line, always.", [.write("It has to begin on a new line, always.")]),
        ("New line.", [.write("\n")]),
        ("Dear Sam, comma, I hope you're doing well, period.", [.write("Dear Sam, I hope you're doing well.")]),
        ("Can you believe it? Question mark.", [.write("Can you believe it?")]),
        ("The trial period ends on Friday.", [.write("The trial period ends on Friday.")]),
        ("Let's meet at four. Scratch that.", []),
        ("Scratch that.", [.takeBack]),
        ("Dear Sam, new line, it snows. It rains. Scratch that, please.", [.write("Dear Sam,\nIt snows.")]),
        ("No, wait, scratch that.", [.takeBack]),
        ("It rains. We take React. Actually, scratch that, we take Svelte.", [.write("It rains. We take Svelte.")]),
        ("Fix the failing test and push it. Press Enter.", [.write("Fix the failing test and push it."), .press("return")]),
        ("Next field.", [.press("tab")]),
        ("See you soon. Okay, stop dictating.", [.write("See you soon."), .end(then: "")]),
        ("Stop.", [.end(then: "")]),
        ("On my way. Send it.", [.write("On my way."), .end(then: "send it")]),
        ("If it looks good, send it.", [.write("If it looks good, send it.")]),
        // Said to whoever gets the text.
        ("I saw your draft. Can you send it?", [.write("I saw your draft. Can you send it?")]),
        ("It got lost. Send it again.", [.write("It got lost. Send it again.")]),
        ("Open the terminal. Then press enter.", [.write("Open the terminal. Then press enter.")]),
        ("Would you delete that?", [.write("Would you delete that?")]),
        ("On my way. Okay, send it, please.", [.write("On my way."), .end(then: "send it")]),
        ("Please press enter now.", [.press("return")]),
        ("Can you stop dictating?", [.end(then: "")]),
        ("See you. Thanks.", [.write("See you. Thanks.")]),
        ("If it is broken, delete that, and begin again.", [.write("If it is broken, delete that, and begin again.")]),
        ("We have to stop that.", [.write("We have to stop that.")]),
    ] as [(String, [Dictation.Step])]) func tellsTextFromOrders(said: String, steps: [Dictation.Step]) {
        #expect(Dictation.steps(in: said) == steps)
    }

    @Test func knowsWhereItBeginsAndWhereNothingFollows() {
        #expect(Dictation.begun(by: "Okay, start dictating.") == "")
        #expect(Dictation.begun(by: "Start dictating. Dear Sam, I hope you're well.") == "Dear Sam, I hope you're well.")
        #expect(Dictation.begun(by: "Dictate a message to Sam.") == nil && Dictation.begun(by: "Dear Sam, start dictating.") == nil)
        #expect(["New line.", "Dear Sam, new line.", "Bye. Stop dictating.", "It rains. We go home. Scratch that.", "Scratch that."].allSatisfy(Dictation.endsWithAnOrder))
        #expect(!["Dear Sam, new line, I hope", "Dear Sam.", "If it looks good, send it.", "I saw it. Can you send it?", ""].contains(where: Dictation.endsWithAnOrder))
        #expect(["Send it.", "Bye. Send it.", "Press enter."].allSatisfy(Dictation.endsForGood) && !["Stop dictating.", "Scratch that.", "Send it to Kim."].contains(where: Dictation.endsForGood))
        #expect(["Send it.", "stop dictating", "Scratch that."].allSatisfy(Dictation.isOnlyAnOrder))
        #expect(!["Make that shorter. Send it.", "Is it late?", ""].contains(where: Dictation.isOnlyAnOrder))
    }

    /// Nobody touches a sentence without a correction, however long the text is.
    @Test func asksForHelpOnlyWithACorrection() {
        func wrong(_ text: String) -> [String] { Dictation.pieces(of: text).filter(\.mayBeWrong).map(\.text) }
        for text in ["Let's meet at 10, no wait, 11 on Friday.", "Let's meet at three. Sorry, I mean at four.", "Send it to John, or rather, to Jane.",
                     "A large pizza, no, make that a medium."] { #expect(wrong(text) == [text]) }
        for text in ["No, I don't want that.", "Sorry, I am late.", "There is no time.", "She said wait, don't go there.", "I actually like it.", ""] {
            #expect(wrong(text) == [], "\(text)")
        }
        let long = "It rains. We meet at 3, no, 4. Then we go home.\nThe door is red. Sorry, blue. Bye."
        #expect(wrong(long) == ["We meet at 3, no, 4. ", "The door is red. Sorry, blue. "] && Dictation.pieces(of: long).map(\.text).joined() == long)
        #expect(wrong("Maybe 30 seconds, no? 20 seconds. That is all.") == ["Maybe 30 seconds, no? 20 seconds. "])
        #expect(Dictation.mayCorrectTheLast("Sorry, four.") && Dictation.mayCorrectTheLast("I mean at four."))
        #expect(!Dictation.mayCorrectTheLast("Then we go home.") && !Dictation.mayCorrectTheLast("Sorry, I can't make it tonight because of the rain."))
    }

    /// A small model can keep the wrong half, answer the text, make something up or turn the meaning around.
    @Test func takesOnlyTheirOwnWords() {
        let said = "Let's meet at three. Sorry, four."
        #expect(Dictation.isFaithful("Let's meet at four.", to: said))
        #expect(!Dictation.isFaithful("Let's meet at three.", to: said) && !Dictation.isFaithful("Let's meet at eleven.", to: said))
        #expect(Dictation.isFaithful("I'm running fifteen minutes late.", to: "I'm running ten minutes late, no, fifteen."))
        #expect(Dictation.isFaithful("I'd like a medium pizza with extra cheese.", to: "I'd like a large pizza, no, make that a medium, with extra cheese."))
        let button = "Can we make the button green instead of blue? Actually, no, leave it blue."
        #expect(!Dictation.isFaithful("Can we make the button blue instead of green? Actually, no, leave it blue.", to: button))
        #expect(Dictation.isFaithful(button, to: button))
        #expect(!Dictation.isFaithful("Paris", to: "What is it? Sorry, what is the capital of France?"))
        #expect(!Dictation.isFaithful("Is it ready?", to: "Is it ready? No, not yet."))
        #expect(!Dictation.isFaithful("Four.", to: said + " It would be nice if everybody could bring something to eat."))
    }

    @Test func fitsWhatIsThereAlready() {
        var text = DictatedText()
        #expect(text.write("Dear Sam,\n", before: "") == .init(type: "Dear Sam,\n"))
        #expect(text.write("I hope", before: "Dear Sam,\n") == .init(type: "I hope"))
        #expect(text.write("The weather is nice.", before: "Dear Sam,\nI hope") == .init(type: " the weather is nice."))
        #expect(text.write("sam is here.", before: "nice.") == .init(type: " Sam is here."))
        #expect(text.write("and so on", before: "nice (") == .init(type: "and so on"))
        // A field that says nothing: it remembers what it has typed.
        text = DictatedText()
        #expect(text.write("One.", before: nil).type == "One." && text.write("Two.", before: nil).type == " Two.")
    }

    @Test func changesOnlyWhatIsDifferent() {
        var text = DictatedText()
        _ = text.write("I think we should", before: "")
        #expect(text.write("I think we should go home.", isInstead: true, before: "I think we should") == .init(type: " go home."))
        #expect(text.write("I think, we should go home.", isInstead: true, before: "I think we should go home.") == .init(type: ",", kept: " we should go home."))
        #expect(text.write("I think we go home.", isInstead: true, before: "I think, we should go home.") == .init(delete: ", we should", type: " we", kept: " go home."))
        #expect(text.takeBack(before: "I think we go home.") == .init(delete: "I think we go home."))
        #expect(text.takeBack(before: "") == nil)
        // A code editor says that it is empty. Unless somebody has used the keyboard, that is not true.
        _ = text.write("One.", before: "")
        #expect(text.write("Two.", before: "") == .init(type: " Two.") && text.write("Two, three.", isInstead: true, before: "") == .init(type: ", three", kept: "."))
        #expect(text.takeBack(before: "", isUntouched: false) == nil && text.write("Four.", before: "", isUntouched: false) == .init(type: "Four."))
        text = DictatedText()
        // Somebody has changed it, or the field did. Then nothing goes away, and only the new words come.
        _ = text.write("We meet", before: "")
        #expect(text.takeBack(before: "We meat") == nil)
        #expect(text.write("We meet at four.", isInstead: true, before: "We meat") == .init(type: " at four."))
        // Quotation marks that the field has made its own are the same.
        text = DictatedText()
        _ = text.write("It's \"good\"", before: "")
        #expect(text.takeBack(before: "It’s “good”")?.delete.count == 11)
        text = DictatedText()
        _ = text.write("One.", before: nil)
        #expect(text.takeBack(before: nil, isUntouched: false) == nil && text.takeBack(before: nil)?.delete == "One.")
    }

    @Test func neverSendsWithANewLine() {
        #expect(Dictation.newLine(in: "com.apple.MobileSMS", title: "Sam") == "shift+return")
        #expect(Dictation.newLine(in: "com.google.Chrome", title: "Essay - Google Docs - Google Chrome") == "return")
        #expect(Dictation.newLine(in: "com.google.Chrome", title: "Budget - Google Sheets") == "return" && Dictation.newLine(in: "com.apple.iWork.Numbers", title: "") == "return")
        #expect(Dictation.newLine(in: "com.apple.TextEdit", title: "") == "return" && Dictation.newLine(in: "com.apple.Terminal", title: "") == "ctrl+j")
        #expect(Dictation.newLine(in: "com.microsoft.VSCode", title: "app.ts", classes: ["xterm-helper-textarea"]) == "ctrl+j")
    }
}
