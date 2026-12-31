import AppKit
import DiveCore

/// The names and words this person has taught the app, one on each line of a text file that they can read and change.
struct Words {
    var file = URL.applicationSupportDirectory.appending(path: "Clear Dive/words.txt")

    var all: [String] {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Finds them in a text by their sound.
    @MainActor var alikes: SoundAlikes {
        SoundAlikes(all) {
            NSSpellChecker.shared.checkSpelling(of: $0, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    func forget(_ name: String) {
        let rest = all.filter { $0 != name }
        try? (rest + [""]).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// A name that is there already changes nothing.
    func learn(_ name: String) {
        // It goes into every request from now on, so nothing that reads like an order may get in.
        guard name.count <= 40, name.split(separator: " ").count <= 4,
              name.allSatisfy({ $0.isLetter || $0.isNumber || " -'.&+".contains($0) }) else { return }
        let words = all
        guard !words.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (words + [name, ""]).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
