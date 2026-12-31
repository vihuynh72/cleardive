import Testing
@testable import DiveCore

@Suite struct PermissionReportTests {
    func report(trusted: Bool = true, forAll: Bool = true, canPost: Bool = true,
                microphone: Bool = true, screen: Bool = true) -> PermissionReport {
        PermissionReport(trusted: trusted, trustedForAll: forAll, canPost: canPost,
                         microphone: microphone, screen: screen)
    }

    @Test func asksInOrderAndSkipsWhatIsAllowed() {
        #expect(report(trusted: false, forAll: false, microphone: false, screen: false).next == .control)
        #expect(report(microphone: false, screen: false).next == .microphone)
        #expect(report(screen: false).next == .screen)
        #expect(report(trusted: false, forAll: false).next == .control)
        #expect(report().next == nil)
    }

    @Test func chosenAppsAreNotControl() {
        let chosen = report(forAll: false)
        #expect(chosen.choseApps)
        #expect(chosen.next == .control)
        #expect(chosen.advice(for: .control, overrideList: true, isAsked: false).words.contains("Control Your Entire Mac"))
        #expect(!report(trusted: false, forAll: false).choseApps)
    }

    @Test func trustWithoutPostingIsNotControl() {
        let silent = report(canPost: false)
        #expect(silent.next == .control)
        #expect(!silent.choseApps)
    }

    /// The bar has room for no more.
    @Test func adviceIsTwoShortLinesAtMost() {
        for (report, overrideList) in [(report(forAll: false), true), (PermissionReport(text: ""), true), (PermissionReport(text: ""), false)] {
            for (permission, isAsked) in zip(Permission.allCases + [.microphone], [false, false, false, true]) {
                let advice = report.advice(for: permission, overrideList: overrideList, isAsked: isAsked)
                let lines = [advice.words, advice.aside].joined(separator: "\n").split(separator: "\n")
                #expect((1...2).contains(lines.count) && lines.allSatisfy { $0.count <= 38 }, "\(advice)")
            }
        }
    }

    @Test func survivesThePrintedForm() {
        for each in [report(), report(forAll: false, screen: false), report(microphone: false), PermissionReport(text: "")] {
            #expect(PermissionReport(text: each.text + "\n") == each)
        }
        #expect(report().text == "control\nmicrophone\nscreen")
    }
}
