import Foundation

/// What was learned while working on a project, one line for each thing, in a text file that the person can read and change.
/// It goes to everybody who works there later.
struct Lessons {
    let file: URL

    static let most = 20

    var all: [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).map(String.init)
    }

    /// The oldest one makes room, because lessons outlive their reason.
    func add(_ lesson: String) {
        let lesson = lesson.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !lesson.isEmpty, !all.contains(lesson) else { return }
        try? ((all + [lesson]).suffix(Self.most).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
