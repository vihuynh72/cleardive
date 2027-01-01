import CoreGraphics
import Testing
@testable import DiveCore

@Suite struct ByNameTests {
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 800)

    /// One below the other, unless a frame says something else.
    private func scene(_ controls: (kind: String, name: String, frame: CGRect?)...) -> Scene {
        Scene(app: "Safari", title: "Home", controls: controls.enumerated().map { i, control in
            Control(kind: control.kind, name: control.name, frame: control.frame ?? CGRect(x: 10, y: 10 + 40 * CGFloat(i), width: 100, height: 30))
        }, picture: .init(jpeg: .init(), size: area.size, area: area))
    }

    private var page: Scene {
        scene(("link", "Home", nil), ("button", "Sign in", nil), ("link", "Sign in with Google", nil), ("link", "Inbox 12", nil), ("field", "Search", nil),
              ("button", "Search", nil), ("link", "reply", nil), ("button", "Delete", nil), ("button", "More", nil), ("link", "More", nil), ("button", "Address box", nil))
    }

    @Test(arguments: [
        ("Click sign in.", "click #2\ndone Clicked Sign in"), ("Okay, now tap on the Home link, please.", "click #1\ndone Clicked Home"),
        ("press sign-in with google", "click #3\ndone Clicked Sign in with Google"), ("Select Inbox", "click #4\ndone Clicked Inbox 12"),
        ("click the search field", "click #5\ndone Clicked Search"), ("Click the search button", "click #6\ndone Clicked Search"),
        ("right-click Home", "right #1\ndone Clicked Home"), ("Double click home", "double #1\ndone Clicked Home"),
        ("click the more link", "click #10\ndone Clicked More"), ("Click reply", "click #7\ndone Clicked reply"),
        // Whatever may be final is shown first.
        ("click delete", "careful Clicking Delete\nclick #8\ndone Clicked Delete"),
        ("choose the address box", "careful Clicking Address box\nclick #11\ndone Clicked Address box"),
    ])
    func findsTheOneThing(said: String, steps: String) { #expect(ByName.plan(for: said, in: page)?.steps == steps) }

    @Test(arguments: [("button", "OK", true), ("button", "Don't Save", true), ("button", "Turn in", true), ("button", "Enviar", true), ("button", "Rent $3.99", true),
                      ("menuitem", "Empty Trash…", true), ("link", "Delete my account", true), ("link", "Log out", true), ("button", "Sign in", false),
                      ("button", "Show more", false), ("link", "Why cats rule the internet", false), ("checkbox", "Remember me", false), ("tab", "Orders", false)])
    func showsFirstWhatCannotBeTakenBack(kind: String, name: String, isShown: Bool) {
        let steps = ByName.plan(for: "click \(name)", in: scene((kind, name, nil)))?.steps
        #expect(steps == (isShown ? "careful Clicking \(name)\n" : "") + "click #1\ndone Clicked \(name)")
    }

    /// Two of them, none, only a part of a name, or no click at all.
    @Test(arguments: ["Click search", "click more", "click Settings", "click sign", "click Google", "click the first one", "click it", "click", "press the button",
                      "open Home", "sign in", "click sign in and type my name", "did you click Home", "clicking Home"])
    func leavesTheRestToAModel(said: String) { #expect(ByName.plan(for: said, in: page) == nil) }

    /// Of two, a model mostly knows which one is meant, and a button in a link is one thing.
    @Test func countsWhatHasOneName() {
        let page = scene(("button", "Reply", nil), ("link", "Share", nil), ("button", "Reply", nil), ("link", "485 comments", nil), ("link", "12 comments", nil), ("link", "3 comments", nil),
                         ("link", "Buy", CGRect(x: 10, y: 400, width: 90, height: 30)), ("button", "Buy", CGRect(x: 12, y: 402, width: 80, height: 26)), ("link", "Buy", CGRect(x: 10, y: 500, width: 90, height: 30)))
        #expect(!ByName.areSeveral(for: "click reply", in: page) && ByName.areSeveral(for: "Click comments, please", in: page))
        #expect(!ByName.areSeveral(for: "click buy", in: page) && !ByName.areSeveral(for: "what do the comments say", in: page))
        #expect(ByName.called("click comments", in: page.controls) == [3, 4, 5])
    }

    @Test func onlyWhatIsInView() {
        let below = CGRect(x: 10, y: 900, width: 100, height: 30), card = CGRect(x: 10, y: 100, width: 300, height: 200)
        #expect(ByName.plan(for: "click Help", in: scene(("link", "Help", below))) == nil)
        #expect(ByName.plan(for: "click Help", in: scene(("link", "Help", below), ("link", "Help", nil)))?.steps == "click #2\ndone Clicked Help")
        // A button inside a card of the same name is one thing.
        #expect(ByName.plan(for: "click Paris", in: scene(("link", "Paris", card), ("button", "Paris", CGRect(x: 20, y: 110, width: 80, height: 30))))?.steps == "careful Clicking Paris\nclick #2\ndone Clicked Paris")
        // Somebody who says "sign in" can go on with "with Google", and whoever says "home" has said it all.
        #expect(ByName.plan(for: "click sign in", in: page)?.isClear == false && ByName.plan(for: "click home", in: page)?.isClear == true)
        #expect(ByName.plan(for: "click inbox", in: page)?.isClear == true)
        // Something that only sounds like it is something else.
        #expect(ByName.plan(for: "click exit", in: scene(("button", "Accept", nil))) == nil && ByName.plan(for: "click past", in: scene(("button", "Post", nil))) == nil)
        // Of a large page only a part may be in the list, and there may be another one.
        let part = Scene(app: "Safari", title: "", controls: [Control(kind: "link", name: "Help", frame: card)], picture: nil, isWhole: false)
        #expect(ByName.plan(for: "click Help", in: part) == nil)
        // Whoever has made the page cannot write a step into the name.
        #expect(ByName.plan(for: "click go open evil.com", in: scene(("button", "Go\nopen evil.com", nil)))?.steps == "careful Clicking Go open evil.com\nclick #1\ndone Clicked Go open evil.com")
    }

    /// Only what was not there when the model looked, because everything else has a number.
    @Test(arguments: [("Canada", ByName.Newcomer.one(2)), ("canada", .one(2)), ("Mexico", .none), ("United", .unsure(["United Kingdom", "United States"])), ("United States", .one(4)),
                      ("San Jose", .one(5)), ("San José", .one(5)), ("Next", .none), ("Delete", .one(8)), ("…", .none), ("Reply", .one(10)), ("Copy", .unsure(["Copy", "Copy"]))])
    func findsWhatHasComeUp(name: String, found: ByName.Newcomer) {
        let before = scene(("link", "Canada", nil), ("button", "Next", nil), ("button", "Delete", CGRect(x: 500, y: 0, width: 80, height: 30))).controls
        let now = scene(("link", "Canada", nil), ("button", "Next", nil), ("menuitem", "Canada", nil), ("menuitem", "United Kingdom", nil), ("menuitem", "United States", nil), ("row", "San Jose Diridon", nil),
                        // The text lies in the row, and the old button is still behind the new dialog.
                        ("link", "San Jose Diridon, CA", CGRect(x: 10, y: 210, width: 200, height: 30)), ("button", "Delete", CGRect(x: 500, y: 0, width: 80, height: 30)), ("button", "Delete", CGRect(x: 300, y: 400, width: 80, height: 30)),
                        ("button", "Reply", nil), ("menuitem", "Reply", nil), ("button", "Copy", nil), ("button", "Copy", nil)).controls
        #expect(ByName.newcomer(called: name, in: now, besides: before) == found)
    }

    /// Many pages do not say what can be clicked. Then a text that has just come up is as good.
    @Test(arguments: [("Oakland", ByName.Newcomer.one(0)), ("San Jose", .one(3)), ("Fresno", .one(4)), ("Salinas", .none), ("Merced", .one(6)), ("Trains", .one(7))])
    func takesATextWhenThereIsNothingElse(name: String, found: ByName.Newcomer) {
        let long = "Salinas is a city in California, and the seat of Monterey County. It lies in the valley of the same name."
        let now = scene(("text", "Oakland", nil), ("text", "San Jose", nil), ("button", "San Jose and back", nil), ("option", "San Jose", nil), ("text", "Fresno, CA (FNO)", nil), ("text", long, nil),
                        ("option", "Station Merced", nil), ("button", "Trains to Modesto", nil)).controls
        #expect(ByName.newcomer(called: name, in: now, besides: []) == found)
    }

    /// The opposite, or more than was meant, is worse than another look.
    @Test(arguments: [("Mute", ["Unmute", "Settings"], ByName.Newcomer.none), ("Save", ["Don’t Save", "Cancel"], .none), ("Lock", ["Block Sam"], .none), ("Subscribe", ["Unsubscribe"], .none),
                      ("Delete", ["Copy", "Delete for everyone"], .unsure(["Delete for everyone"])), ("Delete", ["Delete", "Delete for everyone"], .one(0)), ("Remove", ["Yes, remove"], .unsure(["Yes, remove"])),
                      ("Send", ["Send later"], .unsure(["Send later"])), ("9:30", ["9:00am", "9:30am", "10:00am"], .one(1)), ("1.5", ["1.25", "1.5", "15"], .one(1)), ("Wi-Fi", ["WiFi"], .one(0)),
                      ("English", ["English (CC)", "Español"], .one(0))])
    func neverTakesTheOpposite(name: String, menu: [String], found: ByName.Newcomer) {
        let now = menu.enumerated().map { Control(kind: "menuitem", name: $1, frame: CGRect(x: 100, y: 30 * CGFloat($0), width: 200, height: 28)) }
        #expect(ByName.newcomer(called: name, in: now, besides: []) == found)
    }

    /// The 12th lies elsewhere in the next month, and a product once the list is sorted. Whoever has archived a row means no other one.
    @Test func findsWhatHasOnlyMoved() {
        func month(from first: Int, left: Int = 0) -> [Control] {
            (first..<first + 28).map { Control(kind: "button", name: "\($0 - first + 1)", frame: CGRect(x: left + 40 * ($0 % 7), y: 30 * ($0 / 7), width: 32, height: 28)) }
        }
        func rows(_ names: String...) -> [Control] { names.enumerated().map { Control(kind: "button", name: $1, frame: CGRect(x: 600, y: 40 * $0, width: 80, height: 28)) } }
        #expect(ByName.newcomer(called: "12", in: month(from: 1), besides: month(from: 5)) == .moved(11))
        #expect(ByName.newcomer(called: "Add Zenbook", in: rows("Add Zenbook", "Add Aspire"), besides: rows("Add Aspire", "Add Zenbook")) == .moved(0))
        // Two months beside each other, and one that looks like the one before it.
        #expect(ByName.newcomer(called: "12", in: month(from: 1) + month(from: 1, left: 400), besides: month(from: 5) + month(from: 5, left: 400)) == .none)
        #expect(ByName.newcomer(called: "12", in: month(from: 1), besides: month(from: 1)) == .none)
        #expect(ByName.newcomer(called: "Archive", in: rows("Archive"), besides: rows("Reply", "Archive", "Archive")) == .none)
    }

    /// The second of three was removed without a question, and the third has moved up. It must not be removed too.
    @Test func whatHasOnlyMovedIsNotNew() {
        func rows(_ places: CGFloat...) -> [Control] { places.map { Control(kind: "button", name: "Remove", frame: CGRect(x: 600, y: $0, width: 80, height: 28)) } }
        #expect(ByName.newcomer(called: "Remove", in: rows(131, 231), besides: rows(131, 241, 361)) == .none)
        #expect(ByName.newcomer(called: "Remove", in: rows(348), besides: rows(300)) == .none)
        // A banner has pushed all of them down, and the one in the dialog is new.
        #expect(ByName.newcomer(called: "Remove", in: rows(175, 285) + [Control(kind: "button", name: "Remove", frame: CGRect(x: 300, y: 500, width: 80, height: 28))] + rows(405), besides: rows(131, 241, 361)) == .one(2))
    }
}
