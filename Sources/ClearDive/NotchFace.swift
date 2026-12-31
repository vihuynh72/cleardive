import DiveCore
import SwiftUI

/// All that the notch is drawn from. It holds only what has happened, so the same moment always looks the same, and a
/// film of the notch can be checked picture by picture.
struct NotchMoment {
    struct Event {
        let at: Double
        let state: NotchState
        let copy: NotchCopy
    }

    /// In seconds since the reference date, like all times here.
    var now: Double
    /// The latest states, oldest first. Never empty.
    var events: [Event]
    /// How loud the voice was at a time that has passed, from 0 to 1.
    var level: (Double) -> Double
    /// The hardware notch, where nothing can be seen.
    var closed: CGSize
    /// How far the work has come that goes on by itself, from 0 to 1. Nil without any.
    var progress: Double?
    var reduceMotion = false
}

/// The black shape around the notch, and what stands on it.
///
/// There is one lime thing, and it marks where things happen: the newest cell of the voice meter while it listens, the
/// cursor that writes down what was understood and what is being done, and the block behind what is done.
struct NotchFace: View {
    let moment: NotchMoment

    var body: some View {
        Canvas { context, size in NotchDrawing(m: moment, middle: size.width / 2).draw(context) }
    }

    /// The measures in points. Every open state has the same width and the same left edge; only the height changes, by whole lines.
    static let wing: CGFloat = 56.5, margin: CGFloat = 16
    static let font = Ink.sans(16)

    /// How wide a line of text may be. Each line keeps room for a mark, so that no word moves when one appears.
    static func room(in closed: CGSize) -> CGFloat { closed.width + 2 * (wing - margin) - 22 }
    static func width(_ text: String) -> CGFloat { NSAttributedString(string: text, attributes: [.font: font]).size().width }

    static func size(of state: NotchState, lines: Int, closed: CGSize) -> CGSize {
        switch state {
        case .asleep: closed
        case .setup: CGSize(width: closed.width + 2 * wing, height: closed.height + 216)
        case .typing: CGSize(width: closed.width + 2 * wing, height: closed.height + CGFloat(lines + TypingField.rows) * 22 + 16)
        default: CGSize(width: closed.width + 2 * wing, height: closed.height + (lines == 0 ? 0 : CGFloat(lines) * 22 + 16))
        }
    }
}

private struct NotchDrawing {
    let m: NotchMoment
    let middle: CGFloat

    private var last: Int { m.events.count - 1 }
    private var current: NotchMoment.Event { m.events[last] }
    private var age: Double { m.now - current.at }
    private var left: CGFloat { middle - m.closed.width / 2 - NotchFace.wing + NotchFace.margin }
    private func baseline(_ row: Int) -> CGFloat { m.closed.height + 22 + CGFloat(row) * 22 }

    // MARK: Time

    /// How far a change is that began at `start`, from 0 to 1. It is worked out one frame ahead, so that the first frame
    /// already shows it, and nine tenths of it are over after 0.07 s.
    private func part(since start: Double, at now: Double, ahead: Double = 1 / 60) -> CGFloat {
        m.reduceMotion ? 1 : Self.easeOut((now - start + ahead) / 0.2)
    }

    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))
    private static func easeOut(_ part: Double) -> CGFloat { curve.value(at: min(max(part, 0), 1)) }

    /// A value that gets a new target with every event, and leaves for it from where it is at that time.
    private func follow(at now: Double, _ event: Int, _ target: (NotchMoment.Event) -> CGFloat) -> CGFloat {
        let event = max(event, 0), end = target(m.events[event])
        // Further ahead than the rest, because the text has to stand on black at once.
        let part = part(since: m.events[event].at, at: now, ahead: 0.04)
        guard event > 0, part < 1 else { return end }
        let start = follow(at: m.events[event].at, event - 1, target)
        return start + (end - start) * part
    }

    /// A cursor that waits blinks once a second, in steps.
    private var isOn: Bool { m.reduceMotion || age.truncatingRemainder(dividingBy: 1) < 0.5 }

    // MARK: The black

    private func size(_ event: NotchMoment.Event) -> CGSize {
        NotchFace.size(of: event.state, lines: event.copy.lines.count, closed: m.closed)
    }

    private func outline(_ size: CGSize, open: CGFloat) -> Path {
        let ear = 8 * open
        return NotchShape(ear: ear, corner: 10 + 6 * open)
            .path(in: CGRect(x: middle - size.width / 2 - ear, y: 0, width: size.width + 2 * ear, height: size.height))
    }

    private func isOpen(_ event: NotchMoment.Event) -> CGFloat { event.state == .asleep ? 0 : 1 }

    func draw(_ c: GraphicsContext) {
        let shape = outline(CGSize(width: follow(at: m.now, last) { size($0).width }, height: follow(at: m.now, last) { size($0).height }),
                            open: follow(at: m.now, last, isOpen))
        var c = c
        if let progress = m.progress { line(progress, c) }
        if m.reduceMotion { fade(to: shape, c) } else { c.fill(shape, with: .color(Ink.ground)) }
        c.clip(to: shape)
        guard current.state != .setup else { return }
        meter(c)
        progress(c)
        text(c)
    }

    /// Below the closed notch, where it shows all the time. So it is dim, or it would disturb a film.
    private func line(_ part: Double, _ c: GraphicsContext) {
        c.fill(outline(CGSize(width: m.closed.width, height: m.closed.height + 5), open: 0), with: .color(Ink.ground))
        let whole = CGRect(x: middle - m.closed.width / 2 + 12, y: m.closed.height + 1, width: m.closed.width - 24, height: 2)
        c.fill(Path(whole), with: .color(Ink.cells[1]))
        c.fill(Path(whole.divided(atDistance: whole.width * part, from: .minXEdge).slice), with: .color(Ink.cells[3]))
    }

    /// With reduced motion no edge moves. What is new fades in instead.
    private var faded: Double { m.reduceMotion ? Self.easeOut((age + 1 / 30) / 0.2) : 1 }

    private func fade(to shape: Path, _ c: GraphicsContext) {
        let event = m.events[max(last - 1, 0)], before = outline(size(event), open: isOpen(event))
        let grows = shape.boundingRect.contains(before.boundingRect)
        c.fill(shape, with: .color(Ink.ground.opacity(grows ? faded : 1)))
        c.fill(before, with: .color(Ink.ground.opacity(grows ? 1 : 1 - faded)))
    }

    // MARK: The words

    /// New lines are written over the old ones from left to right, and the cursor stands at that edge.
    private func text(_ c: GraphicsContext) {
        let copy = current.copy, old = last > 0 ? m.events[last - 1].copy : copy, part = part(since: current.at, at: m.now)
        var new = c, gone = c
        new.opacity = faded
        gone.opacity = m.reduceMotion ? 0 : 1 - part
        // It aims past the end, or the last letter would take as long as all the others.
        let widest = (copy.lines.map(\.width).max() ?? 0) + indent(copy) + 2 * Self.side
        let edge = left - Self.side + 1.1 * widest * part
        for row in 0..<max(copy.lines.count, old.lines.count) {
            let a = old.lines.indices.contains(row) ? old.lines[row] : nil, b = copy.lines.indices.contains(row) ? copy.lines[row] : nil
            if let b, a?.text == b.text, a?.look != .done, b.look != .done {
                // The same words only change their colour.
                draw(b, row, copy, c)
                draw(a!, row, old, gone)
            } else {
                var (c, gone) = (new, gone)
                if b != nil {
                    c.clip(to: Path(CGRect(x: 0, y: 0, width: edge, height: 400)))
                    gone.clip(to: Path(CGRect(x: edge, y: 0, width: 2 * middle, height: 400)))
                }
                if let a { draw(a, row, old, gone) }
                if let b { draw(b, row, copy, c) }
            }
        }
        // These do not wait for the edge.
        mark(copy, new)
        if copy.hasCursor, isOn, let line = copy.lines.last {
            let x = min(edge, left + line.width) + 2.5
            c.fill(Path(CGRect(x: x, y: baseline(copy.lines.count - 1) - 3, width: 9, height: 3)), with: .color(Ink.lime))
        }
    }

    /// How far the block behind what is done reaches past the words.
    private static let side: CGFloat = 6
    private func indent(_ copy: NotchCopy) -> CGFloat { copy.mark == .trouble ? 22 : 0 }

    private func draw(_ line: NotchCopy.Line, _ row: Int, _ copy: NotchCopy, _ c: GraphicsContext) {
        let y = baseline(row), ink = switch line.look { case .plain: Ink.ink; case .quiet: Ink.muted; case .done: Ink.onLime }
        if line.look == .done {
            c.fill(Path(CGRect(x: left - Self.side, y: y - 17, width: line.width + 2 * Self.side, height: 23)), with: .color(Ink.lime))
        }
        let text = c.resolve(Text(line.text).font(Font(NotchFace.font)).foregroundStyle(ink))
        let top = y - text.firstBaseline(in: CGSize(width: 1000, height: 100))
        c.draw(text, at: CGPoint(x: left + indent(copy), y: top), anchor: .topLeading)
    }

    private func mark(_ copy: NotchCopy, _ c: GraphicsContext) {
        guard let mark = copy.mark, let line = copy.lines.last else { return }
        let y = baseline(mark == .trouble ? 0 : copy.lines.count - 1), x = mark == .trouble ? left : left + line.width + 6
        switch mark {
        case .stop, .end:
            c.fill(Path(CGRect(x: x, y: y - 11.5, width: 11.5, height: 11.5)), with: .color(mark == .end ? Ink.lime : Ink.ink))
        case .question, .trouble:
            let square = CGRect(x: x, y: y - 13.5, width: 16, height: 16)
            c.fill(Path(square), with: .color(Ink.ink))
            c.draw(Text(mark == .question ? "?" : "!").font(Font(Ink.mono(13, .bold))).foregroundStyle(Ink.onLime),
                   at: CGPoint(x: square.midX, y: square.midY))
        }
    }

    /// How far along it is, on the right side of the notch.
    private func progress(_ c: GraphicsContext) {
        let words: String
        switch current.state {
        case .loading(let part) where part < 1: words = "\(Int(part * 100))%"
        case .reading(_, _, let progress): words = progress
        default: return
        }
        c.draw(Text(words).font(Font(Ink.mono(10.5))).foregroundStyle(Ink.muted),
               at: CGPoint(x: 2 * middle - left, y: m.closed.height / 2), anchor: .trailing)
    }

    // MARK: The voice

    private static let columns = 7, rows = 4

    /// Counted from the left and from the bottom.
    private func cell(_ column: Int, _ row: Int) -> CGRect {
        let bottom = (m.closed.height + CGFloat(Self.rows) * 5 - 1) / 2 - 4
        return CGRect(x: left + CGFloat(column) * 5, y: bottom - CGFloat(row) * 5, width: 4, height: 4)
    }

    /// The voice as a grid of cells: louder is higher, and newer is further right. The newest column holds this very frame.
    private func meter(_ c: GraphicsContext) {
        if isThinking { return think(c) }
        // Lime marks the newest cell, unless something below is lime.
        let isFree = current.state.isMicrophoneOpen && !current.copy.hasCursor && current.copy.mark != .end
            && !current.copy.lines.contains { $0.look == .done }
        for age in 0..<Self.columns {
            let loud = loudness(age), peak = m.reduceMotion ? 0 : max(0, Int((loud * Double(Self.rows)).rounded(.up)) - 1)
            for row in 0..<Self.rows {
                let isFocus = isFree && age == 0 && row == peak && (loud > 0 || isOn)
                c.fill(Path(cell(Self.columns - 1 - age, row)), with: .color(isFocus ? Ink.lime : Ink.cells[weight(age, row, loud)]))
            }
        }
    }

    /// Unless somebody speaks meanwhile, because then it has to show that it hears them.
    private var isThinking: Bool {
        current.state == .working(request: "", step: "") && !m.reduceMotion && (0..<3).allSatisfy { loudness($0) == 0 }
    }

    /// A light that runs around the edge of the grid and leaves a trail, as in the cursor of the AI.
    private func think(_ c: GraphicsContext) {
        let right = Self.columns - 1, top = Self.rows - 1
        let edge = (0...right).map { ($0, top) } + (1...top).map { (right, top - $0) }
            + (1...right).map { (right - $0, 0) } + (1..<top).map { (0, $0) }
        let head = Int(age / 0.06)
        for column in 0...right {
            for row in 0...top {
                let place = edge.firstIndex { $0 == (column, row) }
                let behind = place.map { (head % edge.count + edge.count - $0) % edge.count } ?? edge.count
                let color = behind == 0 ? Ink.lime : Ink.cells[max(0, 4 - behind)]
                c.fill(Path(cell(column, row)), with: .color(color))
            }
        }
    }

    private func weight(_ age: Int, _ row: Int, _ loud: Double) -> Int {
        // Until the microphone opens, the cells fill up with what is loaded.
        if case .loading(let part) = current.state {
            let place = (Self.columns - 1 - age) * Self.rows + row
            return part < 1 && Double(place) < part * Double(Self.columns * Self.rows) ? 2 : 0
        }
        // With reduced motion nothing runs: all cells get brighter together.
        guard !m.reduceMotion else { return Int((loud * 3).rounded(.up)) }
        let fill = min(max(loud * Double(Self.rows) - Double(row), 0), 1)
        return max(0, Int((fill * 3).rounded(.up)) - age / 3)
    }

    /// The loudest moment of a slice of time, or a short sound would be lost. A slice is four frames, so the grid runs evenly.
    private func loudness(_ age: Int) -> Double {
        guard current.state.isMicrophoneOpen else { return 0 }
        let slice = 4.0 / 60, start = m.reduceMotion ? m.now - 0.25 : ((m.now / slice).rounded(.down) - Double(age)) * slice
        let end = m.reduceMotion ? m.now : min(start + slice, m.now)
        let loud = stride(from: start, through: end, by: 0.01).map(m.level).max() ?? 0
        return loud < 0.1 ? 0 : loud
    }
}

/// The notch outline: square at the top edge of the screen, round at the bottom.
/// `ear` flares the top corners outward, the way the menu bar meets an open notch.
struct NotchShape: Shape {
    var ear: CGFloat
    var corner: CGFloat

    func path(in r: CGRect) -> Path {
        let left = r.minX + ear, right = r.maxX - ear
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: left, y: r.minY + ear), control: CGPoint(x: left, y: r.minY))
        p.addLine(to: CGPoint(x: left, y: r.maxY - corner))
        p.addQuadCurve(to: CGPoint(x: left + corner, y: r.maxY), control: CGPoint(x: left, y: r.maxY))
        p.addLine(to: CGPoint(x: right - corner, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: right, y: r.maxY - corner), control: CGPoint(x: right, y: r.maxY))
        p.addLine(to: CGPoint(x: right, y: r.minY + ear))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: right, y: r.minY))
        p.closeSubpath()
        return p
    }
}
