import Testing
@testable import DiveCore

@Suite struct SiteTests {
    @Test func findsASiteHoweverItsNameIsHeard() {
        for name in ["YouTube", "you tube", "youtube", "You-Tube"] { #expect(Site(name)?.name == "YouTube", "\(name)") }
        #expect(Site("Hacker News")?.address.absoluteString == "https://news.ycombinator.com")
    }

    /// Those can be a link on the page.
    @Test(arguments: ["the docs", "docs", "news", "the video", "maps", ""]) func takesNoPartOfAName(_ name: String) {
        #expect(Site(name) == nil)
    }
}
