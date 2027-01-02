import DiveCore
import SwiftUI

/// All that the notch is drawn from. It holds only what has happened, so the same moment always looks the same, and a
/// film of the notch can be checked picture by picture.
struct NotchMoment {
    struct Event {
        let at: Double
        let state: NotchState
        let copy: NotchCopy
        /// The AI's cursor is at work.
        let isCursorOut: Bool
        /// How far the drawer reaches below the words.
        var drawer: CGFloat = 0
    }

    /// In seconds since the reference date, like all times here.
    var now: Double
    /// The latest states, oldest first. Never empty.
    var events: [Event]
    /// How loud the voice was at a time that has passed, from 0 to 1.
    var level: (Double) -> Double
    var layout: NotchLayout
    /// The work that goes on by itself.
    var jobs: [NotchCopy.Job] = []
    var reduceMotion = false
    /// The pointer has brought its icons, which stand where the sign is.
    var isCovered = false
}

/// The black shape around the notch and what stands on it.
///
/// At the left of the camera there is the time, and at the right the sign: the voice of the person, a light that runs while there is
/// work, and then how it ended.
struct NotchFace: View {
    let moment: NotchMoment

    var body: some View {
        Canvas { context, size in NotchDrawing(m: moment, middle: size.width / 2).draw(context) }
    }

    /// The measures in points. Every open state has the same width and the same left edge; only the height changes, by whole lines.
    static let wing: CGFloat = 56.5, margin: CGFloat = 16, sign: CGFloat = 20

    /// How wide a line may be.
    static func room(in closed: CGSize) -> CGFloat { closed.width + 2 * (wing - margin) }

    static func font(_ face: NotchCopy.Face) -> NSFont {
        switch face {
        case .main: Ink.main
        case .quiet: Ink.quiet
        case .block: Ink.block
        case .figure: Ink.number
        }
    }

    static func width(_ text: String, _ face: NotchCopy.Face) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font(face)]).size().width
    }

    static func size(of state: NotchState, _ copy: NotchCopy, drawer: CGFloat = 0, in layout: NotchLayout) -> CGSize {
        state == .asleep ? layout.asleep : CGSize(width: layout.closed.width + 2 * wing, height: layout.closed.height + copy.height + drawer)
    }
}

struct NotchDrawing {
    let m: NotchMoment
    let middle: CGFloat

    private var last: Int { m.events.count - 1 }
    private var current: NotchMoment.Event { m.events[last] }
    private var old: NotchMoment.Event? { last > 0 ? m.events[last - 1] : nil }
    private var age: Double { m.now - current.at }
    private var closed: CGSize { m.layout.closed }
    private var left: CGFloat { middle - closed.width / 2 - NotchFace.wing + NotchFace.margin }

    // MARK: Time

    /// How far the words of the current state are written, from 0 to 1. It is worked out one frame ahead, so that the first
    /// frame already shows some of them, and nine tenths are there after 0.07 s.
    private var written: CGFloat { m.reduceMotion ? 1 : Self.easeOut((age + 1 / 60) / 0.2) }

    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))
    private static func easeOut(_ part: Double) -> CGFloat { curve.value(at: min(max(part, 0), 1)) }

    /// How much of the first `seconds` of the current state are over, from 0 to 1.
    private func part(of seconds: Double, from start: Double = 0) -> Double { min(max((age - start) / seconds, 0), 1) }

    /// A value that gets a new target with every event, and leaves for it from where it is at that time.
    private func follow(at now: Double, _ event: Int, over seconds: Double, ahead: Double = 0,
                        _ target: (_ event: Int, _ now: Double) -> CGFloat) -> CGFloat {
        let end = target(event, now), part = m.reduceMotion ? 1 : Self.easeOut((now - m.events[event].at + ahead) / seconds)
        guard event > 0, part < 1 else { return end }
        let start = follow(at: m.events[event].at, event - 1, over: seconds, ahead: ahead, target)
        return start + (end - start) * part
    }

    /// The same for the black, which is further ahead than the words, because they have to stand on it at once.
    private func shape(_ target: (NotchMoment.Event) -> CGFloat) -> CGFloat {
        follow(at: m.now, last, over: 0.2, ahead: 1 / 30) { i, _ in target(m.events[i]) }
    }

    // MARK: The black

    private func size(_ event: NotchMoment.Event) -> CGSize { NotchFace.size(of: event.state, event.copy, drawer: event.drawer, in: m.layout) }
    private func isOpen(_ event: NotchMoment.Event) -> CGFloat { event.state == .asleep ? 0 : 1 }
    /// The corners of the drawer run along with those of its rows.
    private func round(_ event: NotchMoment.Event) -> CGFloat { event.drawer > 0 ? Shelf.inset + Shelf.corner : 10 }

    func draw(_ c: GraphicsContext) {
        let width = (2 * shape { size($0).width }).rounded() / 2, height = (2 * shape { size($0).height }).rounded() / 2
        let open = shape(isOpen), black = outline(CGSize(width: width, height: height), open: open, round: shape(round))
        if !m.jobs.isEmpty { line(c, out: 1 - open) }
        if m.reduceMotion { fade(to: black, c) } else { c.fill(black, with: .color(Ink.ground)) }
        var inside = c
        inside.clip(to: black)
        figure(inside)
        words(inside)
        sign(inside)
    }

    /// Square at the top edge of the screen, where it flares the way the menu bar meets a notch, and round at the bottom.
    private func outline(_ size: CGSize, open: CGFloat = 0, round: CGFloat = 10) -> Path {
        let left = middle - size.width / 2, right = middle + size.width / 2, bottom = size.height
        let ear = 8 * open, round = min(round, bottom / 2)
        return Path { p in
            p.move(to: CGPoint(x: left - ear, y: 0))
            p.addQuadCurve(to: CGPoint(x: left, y: ear), control: CGPoint(x: left, y: 0))
            p.addLine(to: CGPoint(x: left, y: bottom - round))
            p.addQuadCurve(to: CGPoint(x: left + round, y: bottom), control: CGPoint(x: left, y: bottom))
            p.addLine(to: CGPoint(x: right - round, y: bottom))
            p.addQuadCurve(to: CGPoint(x: right, y: bottom - round), control: CGPoint(x: right, y: bottom))
            p.addLine(to: CGPoint(x: right, y: ear))
            p.addQuadCurve(to: CGPoint(x: right + ear, y: 0), control: CGPoint(x: right, y: 0))
            p.closeSubpath()
        }
    }

    /// Below the closed notch, where it shows all the time, and gone as soon as the notch opens. One stretch for each job, and
    /// one mark for each thing that has to be true in the end.
    private func line(_ c: GraphicsContext, out: CGFloat) {
        let bottom = m.layout.asleep.height + 5 * out, whole = closed.width - 24, count = CGFloat(m.jobs.count), one = (whole - 6 * (count - 1)) / count
        c.fill(outline(CGSize(width: closed.width, height: bottom)), with: .color(Ink.ground))
        for (i, job) in m.jobs.enumerated() {
            let marks = max(job.all, 1), gap: CGFloat = one / CGFloat(marks) >= 6 ? 1.5 : 0, wide = (one + gap) / CGFloat(marks) - gap
            for mark in 0..<marks {
                let x = middle - whole / 2 + CGFloat(i) * (one + 6) + CGFloat(mark) * (wide + gap)
                let color = job.isStuck ? Ink.ink : job.all > 0 && job.done == job.all ? Ink.lime : mark < job.done ? Ink.muted : Ink.hairline
                c.fill(Path(CGRect(x: x, y: bottom - 4, width: wide, height: 2)), with: .color(color))
            }
        }
    }

    /// With reduced motion no edge moves. What is new fades in instead.
    private var faded: Double { m.reduceMotion ? part(of: 0.2, from: -1 / 30) : 1 }

    private func fade(to shape: Path, _ c: GraphicsContext) {
        let event = old ?? current, before = outline(size(event), open: isOpen(event))
        let grows = shape.boundingRect.contains(before.boundingRect)
        c.fill(shape, with: .color(Ink.ground.opacity(grows ? faded : 1)))
        c.fill(before, with: .color(Ink.ground.opacity(grows ? 1 : 1 - faded)))
    }

    // MARK: The words

    private func draw(_ text: Text, _ color: Color, at x: CGFloat, _ baseline: CGFloat, isRight: Bool = false, _ c: GraphicsContext) {
        let text = c.resolve(text.foregroundStyle(color)), top = baseline - text.firstBaseline(in: CGSize(width: 1000, height: 100))
        c.draw(text, at: CGPoint(x: x, y: top), anchor: isRight ? .topTrailing : .topLeading)
    }

    private func text(_ text: String, _ face: NotchCopy.Face) -> Text { Text(text).font(Font(NotchFace.font(face))) }

    /// The app's icon, 12 points high: the notch without its lower right corner, and the corner out at work. Where no camera is, the
    /// place for it would only be empty.
    private static let mark = Path { p in
        p.addPath(Path(roundedRect: CGRect(x: 0, y: 0, width: 10, height: 7), cornerRadii: .init(bottomLeading: 2)))
        p.addPath(Path(roundedRect: CGRect(x: 8.5, y: 8.5, width: 3.5, height: 3.5), cornerRadii: .init(bottomTrailing: 1.5)))
    }.subtracting(Path(CGRect(x: 6.5, y: 3.5, width: 3.5, height: 3.5)))

    /// Beside the camera, in the middle of its height.
    private func figure(_ c: GraphicsContext) {
        let y = closed.height / 2 + 4.5
        switch current.copy.figure {
        case .clock(let since): draw(Ink.figure(NotchCopy.clock(m.now - since)), Ink.muted, at: left, y, c)
        case .number(let number):
            let isDone = if case .did = current.state { true } else { false }
            draw(Ink.figure(number), isDone ? Ink.ink : Ink.muted, at: left, y, c)
        case .word(let word): draw(text(word, .quiet), Ink.ink, at: left - 2, y, c)
        case nil:
            if !m.layout.hasNotch { c.fill(Self.mark.applying(.init(translationX: left, y: closed.height / 2 - 6)), with: .color(Ink.faint)) }
            guard case .word(let word) = old?.copy.figure else { return }
            var c = c
            c.opacity = 1 - part(of: 0.15)
            draw(text(word, .quiet), Ink.ink, at: left - 2, y, c)
        }
    }

    /// New lines are written over the old ones from left to right.
    private func words(_ c: GraphicsContext) {
        let copy = current.copy, before = old?.copy, gone = before?.rows ?? []
        let isTyped = if case .typing = current.state, case .typing = old?.state { true } else { false }
        var new = c, fading = c
        new.opacity = faded
        fading.opacity = m.reduceMotion ? 0 : 0.9 * (1 - written)
        // It aims past the end, or the last letter would take as long as all the others.
        let edge = left - 6 + 1.1 * ((copy.rows.map(\.width).max() ?? 0) + 24) * written
        for i in 0..<max(copy.rows.count, gone.count) {
            let a = gone.indices.contains(i) ? gone[i] : nil, b = copy.rows.indices.contains(i) ? copy.rows[i] : nil
            // The same words stay, and only their colour can change. And the hint does not wait when somebody types.
            if isTyped || a?.text == b?.text && a?.y == b?.y {
                if let b { draw(b, c) }
                continue
            }
            var (new, fading) = (new, fading)
            if b != nil {
                new.clip(to: Path(CGRect(x: 0, y: 0, width: edge, height: 400)))
                fading.clip(to: Path(CGRect(x: edge, y: 0, width: 2 * middle, height: 400)))
            }
            if let a { draw(a, fading) }
            if let b { draw(b, new) }
        }
    }

    private func draw(_ row: NotchCopy.Row, _ c: GraphicsContext) {
        let y = closed.height + row.y
        switch row.kind {
        case .main: draw(text(row.text, .main), Ink.ink, at: left, y, c)
        case .grey: draw(text(row.text, .main), Ink.muted, at: left, y, c)
        case .quiet: draw(text(row.text, .quiet), Ink.muted, at: left, y, c)
        case .answers(let answers):
            for answer in answers {
                let frame = answer.frame.offsetBy(dx: left, dy: closed.height)
                c.fill(Path(roundedRect: frame, cornerRadius: 8), with: .color(answer.isPicked ? Ink.ink : Ink.hairline))
                draw(text(answer.label, .block), answer.isPicked ? Ink.onLime : Ink.ink, at: frame.minX + 12, frame.minY + 18.5, c)
            }
        case .job(let job):
            draw(text(job.name, .quiet), Ink.ink, at: left, y, c)
            draw(text(job.now, .quiet), Ink.muted, at: left + NotchFace.width(job.name, .quiet) + 8, y, c)
            guard job.all > 0 else { return }
            draw(Ink.figure("\(job.done) of \(job.all)"), Ink.muted, at: left + row.width, y, isRight: true, c)
        }
    }

    // MARK: The sign

    private enum Sign { case check, stop, send, question, trouble }

    private var ending: Sign? {
        switch current.state {
        case .typing: .send
        case .asking(_, _, picked: nil), .missed: .question
        case .did: .check
        case .stopped: .stop
        case .trouble: .trouble
        default: nil
        }
    }

    private func sign(_ c: GraphicsContext) {
        guard !current.state.isResting, current.state != .setup, !m.isCovered else { return }
        let right = middle + closed.width / 2 + NotchFace.wing - NotchFace.margin, y = closed.height / 2
        // Whoever speaks sees that they are heard, whatever else there is to show.
        guard let ending, loud(0.03) < 0.05 else { return wave(c, right: right, y: y) }
        let frame = CGRect(x: right - NotchFace.sign, y: y - NotchFace.sign / 2, width: NotchFace.sign, height: NotchFace.sign)
        var c = c
        c.opacity *= part(of: 0.12, from: -1 / 60)
        c.fill(Path(ellipseIn: frame), with: .color(Ink.ink))
        c.translateBy(x: frame.minX, y: frame.minY)
        draw(ending, Ink.ground, c)
    }

    /// The newest sound is in the middle and runs out to both sides. In silence only dots are left.
    private func wave(_ c: GraphicsContext, right: CGFloat, y: CGFloat) {
        let count = 7, stroke = 3.0, pitch = 5.5, tall = 16.0
        for i in 0..<count {
            let way = Double(abs(i - count / 2)) / Double(count / 2), height = stroke + (tall - stroke) * min(1, 1.25 * loud(0.03 + 0.25 * way)) * (1 - 0.5 * way * way)
            let bar = CGRect(x: right - stroke - pitch * Double(count - 1 - i), y: y - height / 2, width: stroke, height: height)
            c.fill(Path(roundedRect: bar, cornerRadius: stroke / 2), with: .color(Ink.ink.opacity(light(on: i, of: count))))
        }
    }

    private func light(on i: Int, of count: Int) -> Double {
        switch current.state {
        case .loading(let part): return Double(i) < part * Double(count) ? 1 : 0.28
        case .listening(_, _, isReady: false): return 0.28
        case let state where state.isUnderway:
            guard !m.reduceMotion else { return 0.6 }
            let place = m.now.truncatingRemainder(dividingBy: 1) * Double(count + 6) - 3, distance = Double(i) - place
            return 0.28 + 0.72 * exp(-distance * distance / 2)
        default: return 1
        }
    }

    private func draw(_ sign: Sign, _ color: Color, _ c: GraphicsContext) {
        switch sign {
        case .check:
            let drawn = m.reduceMotion ? 1 : part(of: 0.14, from: 0.04)
            c.stroke(Block.check.trimmedPath(from: 0, to: drawn), with: .color(color), lineWidth: 2)
        case .stop: c.fill(Path(CGRect(x: 6, y: 6, width: 7.5, height: 7.5)), with: .color(color))
        case .send:
            let key = Path { p in
                p.addLines([CGPoint(x: 14, y: 5), CGPoint(x: 14, y: 10.5), CGPoint(x: 6, y: 10.5)])
                p.addLines([CGPoint(x: 9, y: 7), CGPoint(x: 5.6, y: 10.5), CGPoint(x: 9, y: 14)])
            }
            c.stroke(key, with: .color(color), lineWidth: 1.75)
        case .question, .trouble:
            draw(Text(sign == .question ? "?" : "!").font(Font(Ink.mono(13, .bold))), color, at: 5.9, 14.4, c)
        }
    }

    /// How loud it was so many seconds ago. What is no more than the room does not count.
    private func loud(_ ago: Double) -> Double { current.state.mayHear ? max(0, m.level(m.now - ago) - 0.1) / 0.9 : 0 }
}
