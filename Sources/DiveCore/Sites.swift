import Foundation

/// Well-known places on the web by the names people say, so that no model has to be asked for their address.
public struct Site: Equatable, Sendable {
    public let name: String
    public let address: URL

    /// Nil for a place that is not in the list. Only a whole name counts, because "the docs" can be a link on the page.
    public init?(_ name: String) {
        guard let site = Self.known[Self.key(name)] else { return nil }
        self = site
    }

    private init(name: String, address: String) { (self.name, self.address) = (name, URL(string: "https://" + address)!) }

    /// Without spaces, because "You Tube" and "linked in" are heard that way.
    private static func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

    private static let known = Dictionary(uniqueKeysWithValues: all.map { (key($0.name), $0) })

    public static let all: [Site] = [
        "Airbnb": "airbnb.com", "Amazon": "amazon.com", "Canva": "canva.com", "ChatGPT": "chatgpt.com", "Claude": "claude.ai",
        "Coursera": "coursera.org", "Discord": "discord.com/app", "Disney Plus": "disneyplus.com", "Dropbox": "dropbox.com/home",
        "eBay": "ebay.com", "Facebook": "facebook.com", "Figma": "figma.com/files", "Gemini": "gemini.google.com",
        "GitHub": "github.com", "Gmail": "mail.google.com", "Google": "google.com", "Google Calendar": "calendar.google.com",
        "Google Classroom": "classroom.google.com", "Google Docs": "docs.google.com", "Google Drive": "drive.google.com",
        "Google Maps": "google.com/maps", "Google Meet": "meet.google.com", "Google Sheets": "sheets.google.com",
        "Google Slides": "slides.google.com", "Google Translate": "translate.google.com", "Hacker News": "news.ycombinator.com",
        "Hulu": "hulu.com", "Indeed": "indeed.com", "Instagram": "instagram.com", "Khan Academy": "khanacademy.org",
        "LeetCode": "leetcode.com", "LinkedIn": "linkedin.com", "Netflix": "netflix.com", "Notion": "notion.so",
        "Outlook": "outlook.live.com", "Overleaf": "overleaf.com", "Perplexity": "perplexity.ai", "Pinterest": "pinterest.com",
        "Prime Video": "primevideo.com", "Quizlet": "quizlet.com", "Reddit": "reddit.com", "SoundCloud": "soundcloud.com",
        "Spotify": "open.spotify.com", "Stack Overflow": "stackoverflow.com", "Substack": "substack.com",
        "TikTok": "tiktok.com", "Twitch": "twitch.tv", "Twitter": "x.com", "WhatsApp": "web.whatsapp.com",
        "Wikipedia": "wikipedia.org", "X": "x.com", "Yelp": "yelp.com", "YouTube": "youtube.com",
        "YouTube Music": "music.youtube.com",
    ].map(Site.init(name:address:))
}
