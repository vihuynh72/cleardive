/// A text as somebody would say it, for a voice that reads signs badly: "4–9 %" came out as "for nine percent".
public enum SpokenText {
    public static func of(_ text: String) -> String {
        text.replacing(#/(\d(?:\s?(?:AM|PM|am|pm|%|°[CF]?))?)\s?–\s?(?=[$€£]?\d)/#) { "\($0.output.1) to " }
            .replacing(#/~\s?(?=\d)/#, with: "about ")
            // "The 1980s" and "the 30s" are no times, so an s needs a point or a space before it.
            .replacing(#/\b(\d+\.\d+)\s?s\b|\b(\d+)\ss\b/#) { count($0.output.1 ?? $0.output.2!, "second") }
            .replacing(#/\b(\d+(?:\.\d+)?)\s?(min|h)\b/#) { count($0.output.1, $0.output.2 == "h" ? "hour" : "minute") }
    }

    private static func count(_ number: Substring, _ unit: String) -> String { "\(number) \(unit)\(number == "1" ? "" : "s")" }
}
