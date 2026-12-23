import CoreGraphics
import CoreText
import Foundation
import simd

/// The man with his settings, a second man with other settings, and a recorded person, all in step with each other.
final class FigureStage {
    enum Other: Equatable { case none, saved, person(Int) }
    let recordings: [(name: String, figures: [Figure], lands: [Int], stride: Float)]
    var gait: Gait, saved: Gait, other = Other.none, together = false, turn: Float = 0.9
    private let man: Person, second: Person; private var round = 0, lastCycle: Float = 0
    /// How rough the ground is, for trying out. It is not saved.
    final class Floor { var rough = Footing.beach }
    let floor: Floor
    private static func walker(_ g: Gait, _ f: Floor) -> Person { Person(.stroll(from: -90000, to: 90000, inland: 0), at: V2(0, 0), yaw: .pi / 2, seed: 1, gait: g, footing: { _ in f.rough }, ground: { Footing.bumps($0, f.rough) }) }

    init(_ all: [Recording]) {
        recordings = all.compactMap { r in Walk(r.name, r.figures, dt: r.dt).map { (r.name, r.figures, $0.lands, $0.stride) } }
        let f = Floor(); floor = f; gait = .load(); saved = gait; man = Self.walker(gait, f); second = Self.walker(gait, f); for _ in 0..<240 { step(1 / 60) }
    }
    func step(_ dt: Float) {
        guard dt > 0 else { return }
        man.gait = gait; second.gait = saved; let far = V3(-900, 0, 90000); man.update(dt, player: far); second.update(dt, player: far)
        if man.cycle < lastCycle { round += 1 }; lastCycle = man.cycle
    }
    /// A man on the spot, facing +x.
    private func still(_ p: Person) -> Figure { let c = cosf(p.yaw), s = sinf(p.yaw); return p.figure.map { let q = $0 - V3(p.pos.x, 0, p.pos.y); return V3(q.x * c - q.z * s, q.y, q.x * s + q.z * c) } }
    private func recorded(_ i: Int) -> Figure {
        let r = recordings[i], n = round % (r.lands.count - 1), a = r.lands[n], b = r.lands[n + 1], at = Float(a) + man.cycle * Float(b - a), k = min(Int(at), r.figures.count - 1), f = r.figures[k]
        // Taken back to the spot at an even speed, so the small movements stay
        let first = r.figures[a].hips, last = r.figures[b].hips, t = man.cycle, z = r.figures[r.lands.first!...r.lands.last!].map(\.hips.z).reduce(0, +) / Float(r.lands.last! - r.lands.first! + 1)
        // Drawn with legs as long as the man's, so the two compare directly
        let long = { (f: Figure) -> Float in length(f.hip[0] - f.knee[0]) + length(f.knee[0] - f.ankle[0]) }, size = long(man.figure) / long(f)
        return f.map { ($0 - V3(mix(first.x, last.x, t), 0.01, z)) * size }
    }

    func draw(_ g: CGContext, _ size: CGSize) {
        g.setFillColor(CGColor(red: 0.95, green: 0.93, blue: 0.89, alpha: 1)); g.fill(CGRect(origin: .zero, size: size))
        var cast: [(String, Figure, CGColor, CGColor, Float)] = []
        let dark = CGColor(red: 0.12, green: 0.36, blue: 0.62, alpha: 1), light = CGColor(red: 0.42, green: 0.66, blue: 0.86, alpha: 1), dark2 = CGColor(red: 0.72, green: 0.30, blue: 0.08, alpha: 1), light2 = CGColor(red: 0.93, green: 0.62, blue: 0.36, alpha: 1)
        switch other {
        case .none: break
        case .saved: cast.append(("Saved settings", still(second), dark2, light2, second.stride * second.cycle))
        case .person(let i): cast.append(("Real person, recording \(recordings[i].name)", recorded(i), dark2, light2, recordings[i].stride * man.cycle))
        }
        cast.append(("The man in the game", still(man), dark, light, man.stride * man.cycle))
        let n = together ? 1 : cast.count, w = size.width / CGFloat(n), high = size.height * 0.78 / 1.85, wide = w * 0.80 / 1.6, k = min(high, wide)
        let c = cosf(turn), s = sinf(turn), tip: Float = 0.10
        for (j, one) in cast.enumerated() {
            let slot = together ? 0 : j, mid = CGPoint(x: w * (CGFloat(slot) + 0.5), y: size.height * 0.5 + k * 0.93)
            // Seen from the side when turn is 0, from the front when it is a quarter turn
            func at(_ p: V3) -> CGPoint { let x = p.x * c - p.z * s, z = p.x * s + p.z * c; return CGPoint(x: mid.x + CGFloat(x) * k, y: mid.y - CGFloat(p.y * cosf(tip) - z * sinf(tip)) * k) }
            func line(_ a: V3, _ b: V3, _ color: CGColor, _ thick: CGFloat) { g.setStrokeColor(color); g.setLineWidth(thick); g.setLineCap(.round); g.move(to: at(a)); g.addLine(to: at(b)); g.strokePath() }
            if j == 0 || !together {
                // Marks on the floor move back at walking speed
                let grey = CGColor(gray: 0.55, alpha: 0.45), run = one.4.truncatingRemainder(dividingBy: 0.25)
                for q in -4...4 { let x = Float(q) * 0.25 - run; if abs(x) < 0.95 { line(V3(x, 0, -0.35), V3(x, 0, 0.35), grey, 1) } }
                for z in [Float(-0.35), 0.35] { line(V3(-0.95, 0, z), V3(0.95, 0, z), grey, 1) }
            }
            let f = one.1, bold = k * 0.024
            for (a, b, side) in f.lines.sorted(by: { ($0.0.x + $0.1.x) * s + ($0.0.z + $0.1.z) * c < ($1.0.x + $1.1.x) * s + ($1.0.z + $1.1.z) * c }) { line(a, b, side == 1 ? one.3 : one.2, side == 2 ? bold * 1.25 : bold) }
            let h = at(f.head), r = k * 0.095; g.setFillColor(one.2); g.fillEllipse(in: CGRect(x: h.x - r * 0.82, y: h.y - r, width: r * 1.64, height: r * 2))
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: one.0, attributes: [kCTFontAttributeName as NSAttributedString.Key: CTFontCreateUIFontForLanguage(.system, 15, nil)!, kCTForegroundColorAttributeName as NSAttributedString.Key: one.2]))
            let long = CTLineGetBoundsWithOptions(text, []).width; g.saveGState(); g.textMatrix = CGAffineTransform(scaleX: 1, y: -1); g.textPosition = CGPoint(x: together ? 18 : mid.x - long / 2, y: 30 + (together ? CGFloat(j) * 22 : 0)); CTLineDraw(text, g); g.restoreGState()
        }
    }
}
