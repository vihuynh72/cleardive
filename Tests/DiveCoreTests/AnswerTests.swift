import Testing
@testable import DiveCore

@Suite struct AnswerTests {
    @Test func takesTheTextOutOfTheWords() {
        let answer = Answer("1. Click New.\n<<<\nimport bpy\n\nif x >> 3:\n    pass\n>>>\nIt is good when it is red.\n")
        #expect(answer.words == "1. Click New.\nIt is good when it is red.")
        #expect(answer.text == Answer.Text("import bpy\n\nif x >> 3:\n    pass"))
    }

    @Test func readsWhatModelsMakeOfIt() {
        #expect(Answer(" Press F12. \n") == Answer("Press F12."))
        #expect(Answer("Press F12.").text == nil)
        #expect(Answer("<<< markdown\n# Tasks\n>>>").text == Answer.Text("# Tasks", isFormatted: true))
        #expect(Answer("<<<\n```python\nx = 1\n```\n>>>").text == Answer.Text("x = 1"))
        // It was cut off, or the end was forgotten.
        #expect(Answer("Here:\n<<<\none\ntwo") == Answer("Here:\n<<<\none\ntwo\n>>>"))
        #expect(Answer("<<<").text == Answer.Text(""))
    }
}
