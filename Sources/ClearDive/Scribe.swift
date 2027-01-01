import AppKit
import DiveCore

/// The field that has the keyboard.
protocol TextPlace: Sendable {
    /// Nil when nothing that takes text has it.
    func field() async -> Scribe.Field?
    /// Selects a text that stands in front of `kept`, which stands in front of the caret. False when that is not so.
    func select(_ text: String, before kept: String) async -> Bool
    /// Moves the caret behind `kept` once the text in front of that has arrived. False when it does not come.
    func skip(_ kept: String, after text: String) async -> Bool
    /// All that the field holds that was found last, also when something else has the keyboard by now. Nil for a long text.
    func text() async -> String?
}

/// Types what the person dictates into the field that has the keyboard, one sentence after the other.
@MainActor
final class Scribe {
    /// The field that has the keyboard.
    struct Field: Equatable, Sendable {
        /// What stands in front of the caret, or nil when the field does not say.
        var before: String?
        /// The key for a new line.
        var newLine = "return"
    }

    /// Whether it has something to type, and no field to type into.
    private(set) var waits = false { didSet { if waits != oldValue { onChange() } } }
    var onChange = {}
    var onTrouble: (String) -> Void = { _ in }
    /// The person has said that it is over, with what they want next, or nothing.
    var onEnd: (_ wish: String) -> Void = { _ in }
    /// The person has put a name right by hand.
    var onName: (String) -> Void = { _ in }
    /// How long after the end it looks for that, in seconds.
    var patience = 60

    private let runner: Runner, names: () -> SoundAlikes
    private let place: any TextPlace, corrected: (String) async -> String
    private var text = DictatedText()
    /// The last whole sentence as it was said, for the next one may correct it, and when something was typed.
    private var last = "", time = ContinuousClock.now
    /// Whether what was typed last is a sentence that may go on.
    private var hasDraft = false
    /// Whether there was a field at the last look.
    private var wasInAField = false
    private var work: Task<Void, Never>?, isOver = false
    /// What was said and is not typed yet.
    private var ahead: [String] = []
    private var learned: Set<String> = []

    init(runner: Runner, names: @escaping () -> SoundAlikes, place: any TextPlace, corrected: @escaping (String) async -> String) {
        (self.runner, self.names, self.place, self.corrected) = (runner, names, place, corrected)
        // Whoever has not clicked into a field yet should know it before they speak.
        work = Task { waits = await place.field() == nil }
    }

    /// `isMore` is for a sentence that the person has gone on with. It comes once more as a whole. A draft comes at every short
    /// pause, so that nobody waits for their words. The whole sentence takes its place.
    func hear(_ said: String, isMore: Bool = false, isDraft: Bool = false) {
        guard !isDraft else { return then { await self.draft(said, isInstead: isMore) } }
        // Without a field nothing goes on, and so not even the end would come.
        let steps = Dictation.steps(in: said)
        if waits, case .end(let wish) = steps.last {
            for case .write(let words) in steps { ahead.append(words) }
            return onEnd(wish)
        }
        ahead.append(said)
        then {
            await self.take(said, isMore: isMore)
            if !self.ahead.isEmpty { self.ahead.removeFirst() }
        }
    }

    /// It was not meant as text after all.
    func dropDraft() {
        then { if self.hasDraft, let field = await self.field() { await self.takeBack(in: field) } }
    }

    /// One thing after the other.
    private func then(_ act: @escaping @MainActor () async -> Void) {
        let earlier = work
        work = Task {
            await earlier?.value
            if !isOver { await act() }
        }
    }

    /// What found no field until now goes to the clipboard.
    func stop() {
        guard !isOver else { return }
        if waits, !ahead.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ahead.joined(separator: " "), forType: .string)
            onTrouble("No field was there for your text. It is on the clipboard now.")
        }
        (isOver, waits, ahead) = (true, false, [])
        // Most people read their text once it is all there.
        Task {
            for _ in 0..<patience where !text.all.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                learn(from: await place.text())
            }
        }
    }

    private func learn(from now: String?) {
        guard let now, !text.all.isEmpty else { return }
        for name in names().learned(from: text.all, to: now) where learned.insert(name).inserted { onName(name) }
    }

    /// The caret may be somewhere else from now on.
    func forget() { (text, last, hasDraft, wasInAField) = (DictatedText(), "", false, false) }

    private func draft(_ said: String, isInstead: Bool) async {
        // An order counts only once nothing can follow it.
        let steps = Dictation.steps(in: names().corrected(said))
        guard steps.count == 1, case .write(var words) = steps[0], let field = await field() else { return }
        // The answer is there when the sentence is over.
        Task { [words] in _ = await tidied(words) }
        // Whether it is a full stop is not known yet.
        while words.hasSuffix(".") { words.removeLast() }
        await type(text.write(words, isInstead: isInstead || hasDraft, before: field.before, isUntouched: isUntouched), in: field)
        hasDraft = true
    }

    private func take(_ said: String, isMore: Bool) async {
        // Before anything else is typed there.
        if !text.all.isEmpty { learn(from: await place.field()?.before) }
        var said = names().corrected(said), isInstead = isMore || hasDraft
        if !isMore, !last.isEmpty, Dictation.mayCorrectTheLast(said) {
            if hasDraft { text.joinTheLastTwo() }
            (said, isInstead) = ("\(last) \(said)", true)
        }
        (last, hasDraft) = ("", false)
        for step in Dictation.steps(in: said) {
            if case .end(let wish) = step {
                if isInstead, let field = await field() { await takeBack(in: field) }
                return onEnd(wish)
            }
            let words = if case .write(let words) = step { await tidied(words) } else { "" }
            guard let field = await waitForField() else { return }
            if case .write = step {
                await type(text.write(words, isInstead: isInstead, before: field.before, isUntouched: isUntouched), in: field)
                (last, isInstead) = (said, false)
                continue
            }
            // What was typed of it so far turns out to be the beginning of an order.
            if isInstead { await takeBack(in: field) }
            isInstead = false
            switch step {
            case .takeBack: await takeBack(in: await self.field() ?? field)
            case .press(let key):
                await run { [.press(try KeyChord(key))] }
                forget()
            default: break
            }
        }
        // All of it was taken back.
        if isInstead, let field = await field() { await takeBack(in: field) }
    }

    private func field() async -> Field? {
        var now = await place.field()
        if now == nil, wasInAField, isUntouched {
            // A list of proposals has opened for what was typed, and the app says that one of them has the keyboard.
            await run { [.press(try KeyChord("escape"))] }
            for _ in 0..<20 where now == nil {
                try? await Task.sleep(for: .milliseconds(10))
                now = await place.field()
            }
        }
        wasInAField = now != nil
        return now
    }

    /// With the corrections carried out that they have made in it.
    private func tidied(_ text: String) async -> String {
        var all = ""
        for piece in Dictation.pieces(of: text) {
            // The model does not care for the space behind it.
            let space = String(piece.text.reversed().prefix(while: \.isWhitespace).reversed())
            all += piece.mayBeWrong ? await corrected(String(piece.text.dropLast(space.count))) + space : piece.text
        }
        return all
    }

    /// Without a look at the text, a click or a key of the person can mean that the caret is elsewhere.
    private var isUntouched: Bool { runner.watch.map { $0.sincePress > time.duration(to: .now) } ?? true }

    private func takeBack(in field: Field) async {
        hasDraft = false
        guard let edit = text.takeBack(before: field.before, isUntouched: isUntouched) else { return }
        await type(edit, in: field)
    }

    private func type(_ edit: DictatedText.Edit, in field: Field) async {
        let old = edit.delete + edit.kept
        // In one go, wherever it stands. A field that does not allow that is changed from its end.
        let isSelected = !old.isEmpty && field.before != nil ? await place.select(edit.delete, before: edit.kept) : false
        await run {
            let count = isSelected ? edit.delete.isEmpty || !edit.type.isEmpty ? 0 : 1 : old.count
            var actions = [Action](repeating: .press(try KeyChord("delete")), count: count)
            for (i, line) in (isSelected ? edit.type : edit.type + edit.kept).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 { actions.append(.press(try KeyChord(field.newLine))) }
                if !line.isEmpty { actions.append(.type(String(line))) }
            }
            return actions
        }
        guard isSelected, !edit.kept.isEmpty, await !place.skip(edit.kept, after: edit.type) else { return }
        await run { [Action](repeating: .press(try KeyChord("right")), count: edit.kept.count) }
    }

    private func run(_ actions: () throws -> [Action]) async {
        // It can have been stopped while it looked for the field.
        guard !isOver else { return }
        do {
            // Typing needs no pointer, so the person may move it meanwhile.
            try await runner.run(actions(), ticket: runner.ticket(), givingPointerBack: true)
            time = .now
        } catch ActionError.refused(let reason) {
            forget()
            onTrouble(reason)
        } catch {
            // The person has used the keyboard at that very moment.
            forget()
        }
    }

    /// Nothing that was said is lost while the person looks for the right place.
    private func waitForField() async -> Field? {
        while !isOver {
            if let field = await field() {
                waits = false
                return field
            }
            waits = true
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }
}
