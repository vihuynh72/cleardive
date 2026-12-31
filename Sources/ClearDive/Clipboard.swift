import AppKit
import DiveCore

/// A text that lies on the clipboard for one paste, or what an app copies for us. Afterwards the clipboard holds again what the
/// person has copied.
final class Clipboard: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let board: NSPasteboard, text: Answer.Text
    private let kept: [NSPasteboardItem]
    private var change: Int
    private let taken = DispatchSemaphore(value: 0)

    /// Nil where macOS would ask the person first whether their clipboard may be read.
    init?(_ text: Answer.Text, on board: NSPasteboard) {
        guard board.accessBehavior == .alwaysAllow else { return nil }
        (self.board, self.text) = (board, text)
        // An item belongs to its board, so it takes new ones to put them back.
        kept = (board.pasteboardItems ?? []).map { old in
            let new = NSPasteboardItem()
            for type in old.types { old.data(forType: type).map { _ = new.setData($0, forType: type) } }
            return new
        }
        change = board.clearContents()
        super.init()
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: (text.isFormatted ? [.html] : []) + [.string])
        // Clipboard managers leave alone what says this of itself.
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        board.writeObjects([item])
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        item.setString(type == .html ? Self.document(text.words) : text.words, forType: type)
        taken.signal()
    }

    /// Whether an app takes the text. That can last a moment, because it reads the clipboard only when it gets to the key.
    func isTaken() -> Bool {
        guard taken.wait(timeout: .now() + 1) == .success else { return false }
        // Some look at several kinds, one after the other.
        usleep(300_000)
        return true
    }

    /// What an app has copied since. Nil when nothing comes in time.
    func copied(within seconds: Double = 1.5) async -> String? {
        for _ in 0..<Int(seconds * 100) where board.changeCount == change { try? await Task.sleep(for: .milliseconds(10)) }
        guard board.changeCount != change else { return nil }
        // That was not the person, so it goes as well.
        change = board.changeCount
        return board.string(forType: .string)
    }

    func putBack() {
        // Whatever somebody has copied meanwhile stays.
        guard board.changeCount == change else { return }
        board.clearContents()
        if !kept.isEmpty { board.writeObjects(kept) }
    }

    /// Word uses the styles of the document only for what it takes to be its own. Other apps do not mind.
    private static func document(_ markdown: String) -> String {
        """
        <html xmlns:w="urn:schemas-microsoft-com:office:word"><head><meta charset="utf-8"><meta name="ProgId" content="Word.Document">\
        <meta name="Generator" content="Microsoft Word 15"></head><body>\(html(markdown))</body></html>
        """
    }

    /// Markdown as documents, mails and web pages take it.
    static func html(_ markdown: String) -> String {
        // Things to tick off stand on lines of their own, because a list would put a second mark before the box.
        let boxes = markdown.replacing(#/(?m)^\s*[-*] \[( |x|X)\] (.*)$/#) { "\n\($0.output.1 == " " ? "☐" : "☑\u{FE0E}") \($0.output.2)\n" }
        guard let text = try? AttributedString(markdown: boxes, options: .init(interpretedSyntax: .full)) else { return escaped(markdown) }
        var html = "", open: [(tag: String, number: Int)] = []
        func close(to count: Int) { while open.count > count { html += "</\(open.removeLast().tag)>" } }
        for run in text.runs {
            // The innermost comes first. A paragraph in a list or a table would only add space around it.
            let parts = Array((run.presentationIntent?.components ?? []).reversed())
            let tags = zip(parts, [nil] + parts.map(\.kind)).compactMap { part, around in tag(part.kind, in: around).map { ($0, part.identity) } }
            let same = zip(open, tags).prefix { $0.number == $1.1 }.count
            close(to: same)
            for (tag, number) in tags[same...] {
                html += "<\(tag)\(looks[tag] ?? "")>"
                open.append((tag, number))
            }
            var words = escaped(String(text[run.range].characters))
            let style = run.inlinePresentationIntent ?? []
            for (kind, tag) in [(.code, "code"), (.emphasized, "i"), (.stronglyEmphasized, "b")] as [(InlinePresentationIntent, String)]
                where style.contains(kind) { words = "<\(tag)>\(words)</\(tag)>" }
            if style.contains(.lineBreak) || style.contains(.softBreak) { words = "<br>" }
            html += run.link.map { "<a href=\"\(escaped($0.absoluteString))\">\(words)</a>" } ?? words
        }
        close(to: 0)
        return html
    }

    private static let looks = [
        "p": " class=\"MsoNormal\" style=\"margin:0 0 8pt 0\"", "li": " class=\"MsoNormal\"",
        "table": " border=\"1\" cellspacing=\"0\" cellpadding=\"6\" style=\"border-collapse:collapse\"",
    ]

    private static func tag(_ kind: PresentationIntent.Kind, in around: PresentationIntent.Kind?) -> String? {
        switch kind {
        case .header(let level): "h\(level)"
        case .paragraph: if case .listItem = around { nil } else { "p" }
        case .unorderedList: "ul"
        case .orderedList: "ol"
        case .listItem: "li"
        case .blockQuote: "blockquote"
        case .codeBlock: "pre"
        case .table: "table"
        case .tableHeaderRow, .tableRow: "tr"
        case .tableCell: if case .tableHeaderRow = around { "th" } else { "td" }
        case .thematicBreak: "hr"
        @unknown default: nil
        }
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}
