import AppKit
import QuartzCore
import simd

@MainActor private final class GameView: NSView {
    let r: WalkRenderer, walker: Walker, sound = Ambience(), metal = CAMetalLayer(), help = NSTextField(labelWithString: "Click to look around    W A S D  walk    Shift  run    Space  jump    F  full screen    1 2 3  sharpness    M  sound on or off    Esc  free the mouse")
    var scale: Float, keys = Set<UInt16>(), captured = false, last = 0.0, start = 0.0, count = 0, since = 0.0, heard = 0, tickNo = 0, gaps: [Double] = [], worstGap = 0.0, log: FileHandle?
    init(_ r: WalkRenderer, _ w: Walker, _ scale: Float) {
        self.r = r; walker = w; self.scale = scale
        super.init(frame: .zero)
        metal.device = r.dev; metal.pixelFormat = .rgba16Float; metal.framebufferOnly = true; metal.wantsExtendedDynamicRangeContent = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer = metal; wantsLayer = true
        help.font = .systemFont(ofSize: 15, weight: .medium); help.textColor = .white; help.shadow = { let s = NSShadow(); s.shadowBlurRadius = 5; s.shadowColor = .black; return s }(); addSubview(help)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { if window != nil { let l = displayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); l.add(to: .main, forMode: .common) } }
    override func layout() { super.layout(); help.sizeToFit(); help.setFrameOrigin(NSPoint(x: (bounds.width - help.frame.width) / 2, y: 36)) }
    /// Real panel pixels per point. A scaled desktop can be larger than the panel, and drawing those extra pixels is wasted.
    private func pixelScale() -> CGFloat {
        let back = window?.backingScaleFactor ?? 1
        guard let s = window?.screen, let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return back }
        if s !== knownScreen || s.frame.width != knownWidth {
            knownScreen = s; knownWidth = s.frame.width
            let modes = CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
            panel = CGFloat(modes.filter { $0.ioFlags & 0x0200_0000 != 0 }.map(\.pixelWidth).max() ?? 0)      // the panel's own size
        }
        return panel > 0 ? min(back, panel / s.frame.width) : back
    }
    private var knownScreen: NSScreen?, knownWidth: CGFloat = 0, panel: CGFloat = 0
    func capture(_ on: Bool) {
        guard on != captured else { return }; captured = on
        CGAssociateMouseAndMouseCursorPosition(on ? 0 : 1); if on { NSCursor.hide(); NSAnimationContext.runAnimationGroup { $0.duration = 6; help.animator().alphaValue = 0 } } else { NSCursor.unhide(); keys = []; help.alphaValue = 1 }
    }
    override func mouseDown(with e: NSEvent) { capture(true) }
    override func mouseMoved(with e: NSEvent) { look(e) }
    override func mouseDragged(with e: NSEvent) { look(e) }
    private func look(_ e: NSEvent) { guard captured else { return }; walker.yaw += Float(e.deltaX) * 0.0022; walker.pitch = max(-1.5, min(1.5, walker.pitch - Float(e.deltaY) * 0.0022)) }
    override func flagsChanged(with e: NSEvent) { walker.run = e.modifierFlags.contains(.shift) }
    override func keyUp(with e: NSEvent) { keys.remove(e.keyCode) }
    override func keyDown(with e: NSEvent) {
        if e.isARepeat { return }; keys.insert(e.keyCode)
        switch e.keyCode {
        case 53: capture(false)
        case 49: walker.jump = true
        case 3: window?.toggleFullScreen(nil)
        case 46: sound.muted.toggle()
        case 18: scale = 0.5
        case 19: scale = 0.67
        case 20: scale = 1
        default: break
        }
    }
    @objc func tick(_ link: CADisplayLink) {
        let now = link.timestamp; if start == 0 { start = now; last = now; since = now; sound.start(); openLog(); if recording { r.record = FrameRecorder(); r.profile = true } }
        let gap = now - last, dt = Float(min(max(gap, 0.001), 0.05)); last = now; let T = Float(now - start); r.record?.begin(link.timestamp, T)
        worstGap = max(worstGap, gap); if seconds > 0 && T > 2 { gaps.append(gap) }
        func on(_ k: UInt16...) -> Float { k.contains { keys.contains($0) } ? 1 : 0 }
        walker.forward = on(13, 126) - on(1, 125); walker.side = on(2, 124) - on(0, 123)
        if seconds > 0 { walker.autopilot(dt) }
        walker.others = r.people.map(\.pos); walker.update(dt)
        let cam = walker.camera(dt); r.record?.mark(.move); r.life?.update(dt, player: cam.eye); for p in r.people { p.update(dt, player: cam.eye) }; r.record?.mark(.animals)
        let k = pixelScale(), size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        if tickNo % 12 == 0 {
            sound.listen(at: V2(cam.eye.x, cam.eye.z), ground: r.ground)
        }
        if heard != walker.steps { heard = walker.steps; sound.step(wet: walker.wet) }; r.record?.mark(.sound)
        tickNo += 1; count += 1
        if now - since > 1 { window?.title = String(format: "Island   %.0f frames a second   %.1f ms   %.0f%% of %.0f x %.0f", Double(count) / (now - since), r.gpuMs, scale * 100, size.width, size.height) + (sound.muted ? "   sound off" : ""); writeLog(cam, T, Double(count) / (now - since), size); count = 0; since = now }; r.record?.view(cam, size, scale); r.record?.mark(.notes)
        guard size.width > 64, size.height > 64, window?.occlusionState.contains(.visible) == true else { r.record?.skip(); return }
        if metal.drawableSize != size { metal.drawableSize = size }
        r.resize(Int(size.width), Int(size.height), scale: scale)
        guard let d = metal.nextDrawable() else { return }; r.record?.mark(.drawable)
        r.draw(cam, time: T, into: d.texture, present: d, peak: Float(max(1, min(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1, 6))))
        if seconds > 0 && T > Float(seconds) { finish(size) }
    }
    /// One line a second, so slow places can be found and drawn again later with: concepts walk replay
    private func openLog() {
        let dir = out.appendingPathComponent("logs"), f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("walk-\(f.string(from: Date())).csv"); FileManager.default.createFile(atPath: url.path, contents: Data((walkLogHeader + "\n").utf8)); log = try? FileHandle(forWritingTo: url); _ = try? log?.seekToEnd()
    }
    private func writeLog(_ c: Camera, _ T: Float, _ fps: Double, _ size: CGSize) {
        try? log?.write(contentsOf: Data(String(format: "%.1f,%.1f,%.1f,%.1f,%.1f,%.2f,%.2f,%.2f,%.3f,%.3f,%.0f,%.0f,%.2f\n", T, fps, worstGap * 1000, r.gpuMs, r.worstMs, c.eye.x, c.eye.y, c.eye.z, c.yaw, c.pitch, size.width, size.height, scale).utf8)); worstGap = 0; r.worstMs = 0
    }
    private func finish(_ size: CGSize) {
        let g = gaps.sorted(), p = walker.pos
        print(String(format: "  window %.0f x %.0f at %.0f%%: %.1f frames a second, slowest 1 in 100 %.1f ms, GPU %.1f ms, HDR room %.1fx", size.width, size.height, scale * 100, Double(g.count) / g.reduce(0, +), g[g.count * 99 / 100] * 1000, r.gpuMs, Float(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1)))
        print(String(format: "  walked to %.1f, %.1f (leg %d of 5), %d footsteps", p.x, p.z, walker.leg, walker.steps)); exit(0)
    }
}
@MainActor private final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var view: GameView?
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationDidResignActive(_ n: Notification) { view?.capture(false) }
}
@MainActor func runWalkWindow(_ r: WalkRenderer, world: BeachWorld, scale: Float) {
    let app = NSApplication.shared, d = Delegate(); app.setActivationPolicy(.regular); app.delegate = d
    let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(); sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = sub; menu.addItem(item); app.mainMenu = menu
    let walker = Walker(world: world, ground: r.ground), view = GameView(r, walker, scale); d.view = view
    // Two thirds of the width and height on a laptop's own display, and more on a separate display. The --window option changes it.
    let screen = NSScreen.main, area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 900)
    let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, laptop = id.map { CGDisplayIsBuiltin($0) != 0 } ?? false
    let share = CGFloat(windowShare > 0 ? min(100, max(20, windowShare)) : laptop ? 67 : 90) / 100, size = NSSize(width: (area.width * share).rounded(), height: (area.height * share).rounded())
    let w = NSWindow(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = "Island"; w.contentView = view; w.acceptsMouseMovedEvents = true; w.collectionBehavior = .fullScreenPrimary; w.isReleasedWhenClosed = false
    w.makeKeyAndOrderFront(nil); w.makeFirstResponder(view); app.activate(ignoringOtherApps: true)
    // A locked or sleeping screen never draws, so a scripted run must still end.
    if seconds > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds) + 5) { print("  The window was never visible. Is the screen locked?"); exit(2) } }
    mark("walking"); app.run()
}
