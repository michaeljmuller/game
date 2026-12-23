import AppKit
import IslandRules

/// The tools at the bottom of the window, and the number of logs in the pack.
final class ToolBar: NSView {
    var tool: Tool = .hands { didSet { needsDisplay = true } }
    var logs = 0 { didSet { if logs != oldValue { needsDisplay = true } } }
    static let ready: Set<Tool> = [.hands, .axe], side: CGFloat = 62, gap: CGFloat = 8
    static let size = NSSize(width: side * 4 + gap * 3 + 14, height: side)
    override var isOpaque: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func draw(_ dirty: NSRect) {
        for (k, t) in Tool.allCases.enumerated() {
            let box = NSRect(x: CGFloat(k) * (Self.side + Self.gap), y: 0, width: Self.side, height: Self.side).insetBy(dx: 1.5, dy: 1.5), on = t == tool, ready = Self.ready.contains(t)
            let path = NSBezierPath(roundedRect: box, xRadius: 13, yRadius: 13)
            NSColor(white: on ? 0.16 : 0.05, alpha: on ? 0.62 : 0.38).setFill(); path.fill()
            NSColor(white: 1, alpha: on ? 0.95 : 0.22).setStroke(); path.lineWidth = on ? 2.5 : 1; path.stroke()
            NSGraphicsContext.saveGraphicsState(); let m = NSAffineTransform(); m.translateX(by: box.midX, yBy: box.midY - 2); m.concat(); picture(t, ready ? (on ? 1 : 0.75) : 0.28); NSGraphicsContext.restoreGraphicsState()
            text("\(k + 1)", 11, at: NSPoint(x: box.minX + 7, y: box.maxY - 18), ready ? 0.85 : 0.35)
        }
        let x = 3 * (Self.side + Self.gap) + 14; NSGraphicsContext.saveGraphicsState(); let m = NSAffineTransform(); m.translateX(by: x + 16, yBy: Self.side / 2); m.concat(); log(logs > 0 ? 1 : 0.45); NSGraphicsContext.restoreGraphicsState()
        text("\(logs)", 20, at: NSPoint(x: x + 36, y: Self.side / 2 - 13), logs > 0 ? 1 : 0.5)
    }
    private func text(_ s: String, _ size: CGFloat, at p: NSPoint, _ a: CGFloat) {
        let k = NSShadow(); k.shadowBlurRadius = 4; k.shadowColor = .black
        (s as NSString).draw(at: p, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: a), .shadow: k])
    }
    private func fill(_ c: NSColor, _ p: NSBezierPath, _ a: CGFloat) { c.withAlphaComponent(a).setFill(); p.fill(); NSColor(white: 0, alpha: 0.35 * a).setStroke(); p.lineWidth = 0.8; p.stroke() }
    private func shape(_ p: [(CGFloat, CGFloat)]) -> NSBezierPath { let b = NSBezierPath(); b.move(to: NSPoint(x: p[0].0, y: p[0].1)); for q in p.dropFirst() { b.line(to: NSPoint(x: q.0, y: q.1)) }; b.close(); return b }
    private func picture(_ t: Tool, _ a: CGFloat) {
        let wood = NSColor(red: 0.72, green: 0.52, blue: 0.32, alpha: 1), steel = NSColor(red: 0.80, green: 0.83, blue: 0.86, alpha: 1), skin = NSColor(red: 0.93, green: 0.70, blue: 0.54, alpha: 1)
        switch t {
        case .hands:
            fill(skin, NSBezierPath(roundedRect: NSRect(x: -9, y: -19, width: 17, height: 14), xRadius: 4, yRadius: 4), a)
            fill(skin, NSBezierPath(roundedRect: NSRect(x: -13, y: -10, width: 25, height: 16), xRadius: 6, yRadius: 6), a)
            for k in 0..<4 { fill(skin, NSBezierPath(roundedRect: NSRect(x: -13 + CGFloat(k) * 6.4, y: -2, width: 6.4, height: 15 - abs(CGFloat(k) - 1.4) * 1.2), xRadius: 3.1, yRadius: 3.1), a) }
            fill(skin, NSBezierPath(roundedRect: NSRect(x: -15, y: -8, width: 18, height: 7), xRadius: 3.5, yRadius: 3.5), a)
        case .axe:
            let m = NSAffineTransform(); m.rotate(byDegrees: -32); m.concat(); fill(wood, NSBezierPath(roundedRect: NSRect(x: -2, y: -21, width: 4.5, height: 41), xRadius: 2, yRadius: 2), a)
            fill(NSColor(red: 0.80, green: 0.17, blue: 0.13, alpha: 1), shape([(5, 9), (5, 18), (-7, 21), (-7, 5)]), a); fill(steel, shape([(-7, 21), (-7, 5), (-13, 1), (-14.5, 13), (-13, 24)]), a)
        case .shovel:
            let m = NSAffineTransform(); m.rotate(byDegrees: -32); m.concat(); fill(wood, NSBezierPath(roundedRect: NSRect(x: -2, y: -8, width: 4, height: 29), xRadius: 2, yRadius: 2), a); fill(wood, NSBezierPath(roundedRect: NSRect(x: -7, y: 18, width: 14, height: 4), xRadius: 2, yRadius: 2), a)
            fill(steel, shape([(-7, -7), (7, -7), (7, -15), (0, -23), (-7, -15)]), a)
        }
    }
    private func log(_ a: CGFloat) {
        let bark = NSColor(red: 0.45, green: 0.30, blue: 0.19, alpha: 1), wood = NSColor(red: 0.87, green: 0.67, blue: 0.43, alpha: 1)
        fill(bark, NSBezierPath(roundedRect: NSRect(x: -14, y: -7, width: 28, height: 14), xRadius: 6, yRadius: 6), a); fill(wood, NSBezierPath(ovalIn: NSRect(x: 5, y: -7, width: 10, height: 14)), a)
        wood.blended(withFraction: 0.35, of: .brown)!.withAlphaComponent(a).setStroke(); let r = NSBezierPath(ovalIn: NSRect(x: 7.8, y: -3.2, width: 4.4, height: 6.4)); r.lineWidth = 1; r.stroke()
    }
}
