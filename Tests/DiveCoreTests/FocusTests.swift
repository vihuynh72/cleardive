import Testing
@testable import DiveCore

@Suite struct FocusTests {
    private static func page(_ address: String, _ title: String = "A page") -> Focus.Place { .init(app: "com.apple.Safari", name: "Safari", title: title, address: address) }
    private static func app(_ id: String, _ name: String = "App", _ category: String = "") -> Focus.Place { .init(app: id, name: name, category: category) }
    private static let video = page("https://www.youtube.com/watch?v=secret", "(3) Graphs, lecture 4")

    /// After a first look at something else, because what is in front at the beginning is work.
    private static func focus(_ task: String = "") -> Focus {
        var focus = Focus(at: 0)
        focus.aim(at: task)
        _ = focus.see(app("com.apple.Pages"), at: 0)
        return focus
    }

    /// Without a task only the lists count.
    @Test(arguments: [
        (video, false), (page("https://m.youtube.com"), false), (page("https://x.com/home"), false), (page("https://store.steampowered.com"), false),
        (page("https://www.netflix.com"), false), (page("https://www.amazon.com/dp/1"), false), (app("com.apple.TV", "TV"), false), (app("com.hnc.Discord", "Discord"), false),
        (app("com.valvesoftware.steam", "Steam"), false), (app("org.example.Racer", "Racer", "public.app-category.racing-games"), false),
        (app("com.apple.Safari.WebApp.1", "Instagram"), false),
        (page("https://music.youtube.com"), true), (page("https://docs.aws.amazon.com"), true), (page("https://fox.com"), true), (page("https://notyoutube.com"), true),
        (page("https://www.nytimes.com"), true), (page("https://example.com/?next=youtube.com"), true), (app("com.apple.Music", "Music"), true),
        (app("com.apple.dt.Xcode", "Xcode", "public.app-category.developer-tools"), true),
    ])
    func knowsTheWellKnownOnes(place: Focus.Place, isWork: Bool) {
        var focus = Self.focus()
        #expect(focus.see(place, at: 0) == (isWork ? .work : .away))
    }

    @Test func coversAfterFourSecondsAndGoesBackAfterFive() {
        var focus = Self.focus()
        let sights = [100, 103.9, 104, 105.1, 108.9, 109].map { focus.see(Self.video, at: $0) }
        #expect(sights == [.away, .away, .covered(5), .covered(4), .covered(1), .over])
        #expect(focus.bringBack() && !focus.bringBack())
        // Whoever is back in time sees nothing, and the next time it begins again.
        #expect(focus.see(Self.video, at: 110) == .away && focus.see(Self.page("https://example.com"), at: 113) == .work && focus.see(Self.video, at: 115) == .away)
        #expect(focus.see(Self.video, at: 119) == .covered(5))
        // What they go on to by themselves is not covered for what was there before.
        #expect(focus.see(Self.page("https://reddit.com"), at: 120) == .away && !focus.bringBack())
        #expect(focus.summary(at: 52 * 60) == "52 minutes, brought back once")
    }

    @Test func asksOnceForEachPage() {
        var focus = Self.focus("my algorithms class")
        #expect(focus.wayBack == "Back to your algorithms class")
        #expect(focus.see(Self.video, at: 0) == .ask && focus.see(Self.video, at: 9) == .away)
        #expect(focus.question(about: Self.video) == "Task: my algorithms class\nSite: youtube.com\nTitle: (3) Graphs, lecture 4")
        focus.take("Yes.", about: Self.video)
        // A new message in the title is no new page.
        #expect(focus.see(Self.page("https://youtube.com", "(4) Graphs, lecture 4"), at: 10) == .work)
        let feed = Self.page("https://youtube.com", "Cats"), other = Self.page("https://example.com", "Graphs")
        #expect(focus.see(feed, at: 11) == .ask)
        focus.take("no", about: feed)
        #expect(focus.see(feed, at: 15) == .covered(5) && focus.see(other, at: 16) == .ask)
        focus.take("no", about: other)
        #expect(focus.see(other, at: 20) == .covered(5))
        // Apps that nobody knows, and servers on this Mac, are never asked about.
        for place in [Self.app("org.example.Tool"), Self.page("http://localhost:3000"), Self.page("http://127.0.0.1")] { #expect(focus.see(place, at: 21) == .work) }
        #expect(focus.see(Self.app("com.valvesoftware.steam", "Steam"), at: 30) == .ask)
    }

    @Test(arguments: [nil, "", "maybe", "Yes, because the title says so", "yes no"]) func theListsDecideWithoutAnAnswer(answer: String?) {
        var focus = Self.focus("essay")
        let other = Self.page("https://example.com")
        _ = focus.see(other, at: 0)
        focus.take(answer, about: other)
        #expect(focus.see(other, at: 5) == .work)
        _ = focus.see(Self.video, at: 6)
        focus.take(answer, about: Self.video)
        #expect(focus.see(Self.video, at: 10) == .covered(5))
        // On the next visit somebody may know it.
        #expect(focus.see(other, at: 11) == .ask && focus.see(Self.video, at: 12) == .ask)
    }

    @Test func whatIsNeededOnceStaysWork() {
        var focus = Self.focus("essay")
        _ = focus.see(Self.video, at: 0)
        focus.allow(Self.video)
        #expect(focus.see(Self.page("https://m.youtube.com", "Something else"), at: 9) == .work)
        #expect(focus.see(Self.page("https://reddit.com"), at: 9) == .ask)
    }

    @Test(arguments: ["app.cleardive.ClearDive", "dev.vihuynh72.dictation", "com.apple.finder", "com.apple.systempreferences", "com.apple.loginwindow"])
    func someAreLeftAlone(id: String) {
        var focus = Self.focus("essay")
        #expect(!Focus.looks(at: id) && [0, 10, 20].allSatisfy { focus.see(Self.app(id, "Discord"), at: $0) == .none })
    }

    @Test func saysHowItWent() {
        var focus = Self.focus()
        #expect([30, 60, 3600, 7800].map { focus.summary(at: $0) } == ["", "1 minute", "1 hour", "2 hours and 10 minutes"] && focus.standing(at: 59) == "" && focus.standing(at: 720) == "12 min")
        #expect(focus.wayBack == "Back to work" && focus.words == "Focus is on" && Self.video.words == "You are on YouTube" && Self.app("a", "Steam").words == "You are in Steam")
    }

    @Test func whatIsInFrontAtTheBeginningIsWork() {
        var focus = Focus(at: 0)
        let news = Self.page("https://news.example.com")
        #expect(focus.see(news, at: 0) == .work)
        focus.aim(at: "essay")
        #expect(focus.see(news, at: 1) == .work && focus.see(Self.page("https://other.example.com"), at: 2) == .ask)
        // Unless it is on the lists. Then there is a minute to get to work.
        focus = Focus(at: 0)
        #expect([0, 5, 59].allSatisfy { focus.see(Self.video, at: $0) == .away } && focus.see(Self.video, at: 60) == .covered(5) && focus.wayBack == "Open what you want to work on")
        #expect(focus.see(news, at: 61) == .work && focus.wayBack == "Back to work")
    }

    @Test(arguments: [
        ("I'm working on my essay for English.", "my essay for English"), ("uh, math homework", "math homework"), ("I need to finish the slides", "the slides"), ("my essay, no, the lab report", "the lab report"),
        ("My essay. No, wait, the lab report.", "the lab report"), ("Um, so today I have to study for my bio exam", "my bio exam"), ("The slides right now", "the slides"), ("I’m writing.", "writing"),
        ("My taxes. They are due tomorrow.", "my taxes"), ("Well, I think I want to get my taxes done", "my taxes"), ("have to finish the poster", "the poster"), ("open source contributions", "open source contributions"),
        ("an essay with no title", "an essay with no title"), ("No, my essay", "my essay"),
    ])
    func findsTheGoal(said: String, goal: String) { #expect(Focus.answer(in: said) == .goal(goal)) }

    @Test(arguments: [(["Nothing.", "no goal", "I don't know", "I don’t know yet.", "Skip", "Nothing special", "I'm just working"], .nothing), (["Open Canvas", "What's the weather tomorrow?", "go to my mail"], .request),
                      (["I need to", "I'm working on", "My goal is to"], .unfinished)] as [([String], Focus.Answer)])
    func knowsWhatIsNoGoal(all: [String], answer: Focus.Answer) { for said in all { #expect(Focus.answer(in: said) == answer, "\(said)") } }

    @Test func findsTheTabAgain() {
        let tabs = ["Essay", "", "Essay plan - Google Docs", "(2) Inbox"]
        #expect(Focus.tab(of: "Essay plan - Google Docs - Google Chrome", among: tabs) == 2)
        #expect(Focus.tab(of: "(1) Inbox", among: tabs) == 3 && Focus.tab(of: "YouTube", among: tabs) == nil)
    }
}
