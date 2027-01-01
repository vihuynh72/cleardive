import Accelerate

/// Takes out of what the microphone hears what the app itself says at that moment. What is left is a person who speaks over it.
public enum OwnVoice {
    /// How long the loudspeaker and the walls draw out a sound, and how late it can arrive, at 16 kHz.
    private static let taps = 1024, latest = 4800, earliest = 1600

    /// `own` is all that the app says, and `place` how much of that had been played when `heard` began. It can be off by a tenth of a
    /// second, because the microphone hands its sound over in pieces.
    public static func removed(from heard: [Float], own: [Float], at place: Int) -> [Float] {
        let n = heard.count, first = place - latest - taps
        guard n > size, !own.isEmpty else { return heard }
        let played = (first..<place + n + earliest).map { own.indices.contains($0) ? own[$0] : 0 }
        // It took as long as where the two are most alike.
        let fits = slide(heard, over: played)
        guard let best = fits.indices.max(by: { abs(fits[$0]) < abs(fits[$1]) }), fits[best] != 0 else { return heard }
        let start = min(max(0, best - taps + 64), played.count - n - taps + 1), near = Array(played[start..<start + n + taps - 1])
        // Loudspeaker and room are a filter, and this is the one that explains the most of what was heard.
        var auto = (0..<taps).map { vDSP.dot(near[..<(near.count - $0)], near[$0...]) }
        auto[0] = auto[0] * 1.001 + 1e-6
        let filter = solve(auto, slide(heard, over: near).reversed()), mine = slide(filter.reversed(), over: near)
        return damped(vDSP.subtract(heard, mine), where: mine)
    }

    /// Whether somebody has said "stop" over this text, which can have the word in it too.
    public static func isStop(_ words: String, during text: String) -> Bool {
        func stops(_ text: String) -> Int { text.lowercased().split { !$0.isLetter }.count { $0 == "stop" } }
        return stops(words) > stops(text)
    }

    /// How well the one fits at every place of the other.
    private static func slide(_ short: [Float], over long: [Float]) -> [Float] {
        var fits = [Float](repeating: 0, count: long.count - short.count + 1)
        vDSP_conv(long, 1, short, 1, &fits, 1, vDSP_Length(fits.count), vDSP_Length(short.count))
        return fits
    }

    /// Solves for the filter. The numbers are the same along each diagonal, which makes it quick (Levinson).
    private static func solve(_ auto: [Float], _ across: [Float]) -> [Float] {
        let r = auto.map(Double.init), b = across.map(Double.init), n = r.count
        var a = [1] + [Double](repeating: 0, count: n - 1), x = [b[0] / r[0]] + [Double](repeating: 0, count: n - 1), rest = r[0]
        for i in 1..<n {
            var k = 0.0, q = b[i]
            for j in 0..<i {
                k -= a[j] * r[i - j]
                q -= x[j] * r[i - j]
            }
            k /= rest
            let before = a
            for j in 0...i { a[j] = before[j] + k * before[i - j] }
            rest *= 1 - k * k
            q /= rest
            for j in 0...i { x[j] += q * a[i - j] }
        }
        return x.map(Float.init)
    }

    // MARK: - What no filter can take away

    private static let size = 512, hop = 128
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)

    /// A loudspeaker distorts and a room rings, and what is left of that could still be understood. It is at the times and pitches where
    /// the app's own voice is, so it gets quiet there.
    private static func damped(_ rest: [Float], where mine: [Float]) -> [Float] {
        guard let there = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self),
              let back = try? vDSP.DiscreteFourierTransform(count: size, direction: .inverse, transformType: .complexComplex, ofType: Float.self) else { return rest }
        let none = [Float](repeating: 0, count: size), starts = Array(stride(from: 0, through: rest.count - size, by: hop))
        func pitches(_ sound: [Float], _ start: Int) -> (real: [Float], imaginary: [Float]) { there.transform(real: vDSP.multiply(window, sound[start..<start + size]), imaginary: none) }
        func power(_ parts: (real: [Float], imaginary: [Float])) -> [Float] { vDSP.add(multiplication: (parts.real, parts.real), multiplication: (parts.imaginary, parts.imaginary)) }
        let parts = starts.map { pitches(rest, $0) }, loud = parts.map(power)
        // A room takes a fifth of a second to fall silent.
        var ringing = none
        let own = starts.map { start in
            ringing = vDSP.maximum(power(pitches(mine, start)), vDSP.multiply(0.62, ringing))
            return ringing
        }
        // How much of it is left at each pitch, from the middle of all moments in which it is loud. A short word is in few of them.
        let left = (0..<size).map { pitch in
            let typical = own.map { $0[pitch] }.sorted()[own.count / 2]
            let shares = own.indices.filter { own[$0][pitch] >= typical }.map { loud[$0][pitch] / (own[$0][pitch] + 1e-12) }.sorted()
            return shares[shares.count / 2]
        }
        var out = [Float](repeating: 0, count: rest.count)
        for (i, start) in starts.enumerated() {
            let gain = (0..<size).map { max(0.03, 1 - 8 * left[$0] * own[i][$0] / (loud[i][$0] + 1e-12)) }
            let sound = back.transform(real: vDSP.multiply(gain, parts[i].real), imaginary: vDSP.multiply(gain, parts[i].imaginary)).real
            for j in 0..<size { out[start + j] += sound[j] * window[j] / (1.5 * Float(size)) }
        }
        return out
    }
}
