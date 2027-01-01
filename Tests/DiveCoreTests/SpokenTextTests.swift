import Testing
@testable import DiveCore

@Suite struct SpokenTextTests {
    @Test(arguments: [
        ("Tomorrow: 28–38 °F, dry.", "Tomorrow: 28 to 38 °F, dry."), ("No, 4–9% rain.", "No, 4 to 9% rain."), ("You are free 9 AM – 1 PM.", "You are free 9 AM to 1 PM."), ("It costs $20–$30.", "It costs $20 to $30."),
        ("It's ~15 min by car.", "It's about 15 minutes by car."), ("1 min, then 21 min and 2 h", "1 minute, then 21 minutes and 2 hours"), ("0.8s per look, or 0.1 s", "0.8 seconds per look, or 0.1 seconds"),
        // These are no ranges and no times.
        ("Call 408-555-0142 on 2026-12-31", "Call 408-555-0142 on 2026-12-31"), ("Sam – 3 new messages", "Sam – 3 new messages"), ("The 1980s, the 30s and 5 stars", "The 1980s, the 30s and 5 stars"), ("Room 4B, 3 hints", "Room 4B, 3 hints"),
    ])
    func isWhatSomebodyWouldSay(written: String, spoken: String) { #expect(SpokenText.of(written) == spoken) }
}
