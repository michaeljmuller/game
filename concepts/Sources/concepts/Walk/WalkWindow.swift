import AppKit
import QuartzCore
import simd
import IslandRules

@MainActor private final class GameView: NSView {
    let r: WalkRenderer, walker: Walker, sound = Ambience(), metal = CAMetalLayer(), help = NSTextField(labelWithString: "Click to look around    W A S D  walk    Shift  run    Space  jump    1 2 3  tools    Hold the mouse button  strike    E  pick up\nP  pause    C  save a picture    T  stop the sun    M  sound on or off    - =  sharpness    F  full screen    Esc  free the mouse")
    let woods: Woods, bar = ToolBar(), dot = NSView(), hint = GameView.label(16), message = GameView.label(17), banner = GameView.label(34)
    var hands = Hands(), striking = false, paused = false, played: Float = 0, skipped = 0.0, holds = false, view = Camera(), still = 0, saved = 0.0, keeps = false, script: PlayScript?
    var scale: Float, keys = Set<UInt16>(), captured = false, last = 0.0, start = 0.0, count = 0, since = 0.0, heard = 0, tickNo = 0, gaps: [Double] = [], worstGap = 0.0, log: FileHandle?
    static func label(_ size: CGFloat) -> NSTextField { let l = NSTextField(labelWithString: ""); l.font = .systemFont(ofSize: size, weight: .medium); l.textColor = .white; l.alignment = .center; l.shadow = { let s = NSShadow(); s.shadowBlurRadius = 5; s.shadowColor = .black; return s }(); return l }
    init(_ r: WalkRenderer, _ w: Walker, _ woods: Woods, _ scale: Float) {
        self.r = r; walker = w; self.woods = woods; self.scale = scale
        super.init(frame: .zero)
        metal.device = r.dev; metal.pixelFormat = .rgba16Float; metal.framebufferOnly = true; metal.wantsExtendedDynamicRangeContent = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer = metal; wantsLayer = true
        help.font = .systemFont(ofSize: 15, weight: .medium); help.textColor = .white; help.shadow = { let s = NSShadow(); s.shadowBlurRadius = 5; s.shadowColor = .black; return s }(); help.alignment = .center; help.maximumNumberOfLines = 2
        dot.wantsLayer = true; dot.layer?.backgroundColor = NSColor(white: 1, alpha: 0.75).cgColor; dot.layer?.cornerRadius = 2; dot.layer?.borderWidth = 0.5; dot.layer?.borderColor = NSColor(white: 0, alpha: 0.5).cgColor; dot.isHidden = true
        message.alphaValue = 0; for v in [bar, dot, hint, message, banner, help] { addSubview(v) }; bar.logs = woods.world.count(.log)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { if window != nil { let l = displayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); l.add(to: .main, forMode: .common) } }
    override func layout() { super.layout(); help.sizeToFit(); help.setFrameOrigin(NSPoint(x: (bounds.width - help.frame.width) / 2, y: 100)); bar.frame = NSRect(x: ((bounds.width - ToolBar.size.width) / 2).rounded(), y: 22, width: ToolBar.size.width, height: ToolBar.size.height); dot.frame = NSRect(x: bounds.midX - 2, y: bounds.midY - 2, width: 4, height: 4); place(hint, bounds.midY - 54); place(message, bounds.height - 70); place(banner, bounds.midY + 40) }
    private func place(_ l: NSTextField, _ y: CGFloat) { l.sizeToFit(); l.setFrameOrigin(NSPoint(x: ((bounds.width - l.frame.width) / 2).rounded(), y: y)) }
    private func set(_ l: NSTextField, _ s: String) { if l.stringValue != s { l.stringValue = s; needsLayout = true } }
    /// A line at the top of the window that fades after a moment.
    func say(_ s: String) { set(message, s); message.layer?.removeAllAnimations(); message.alphaValue = 1; let n = sayings + 1; sayings = n; DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in guard let self, sayings == n else { return }; NSAnimationContext.runAnimationGroup { $0.duration = 0.6; self.message.animator().alphaValue = 0 } } }
    private var sayings = 0
    func choose(_ t: Tool) { if ToolBar.ready.contains(t) { hands.tool = t; bar.tool = t } else { say("The shovel is not ready yet. Digging comes later.") } }
    /// Everything stands still, the waves too, until the next click or P.
    func pause(_ on: Bool) {
        guard on != paused else { return }; paused = on; striking = false; still = 0; sound.paused = on; set(banner, on ? "Paused" : ""); bar.isHidden = on; if on { capture(false); keep() }
    }
    func keep() { if keeps { woods.save(to: Woods.file) } }
    /// Draws the view again at the full size of the window, without the tool bar, and puts it on the Desktop and on the clipboard.
    func takePicture(into folder: URL? = nil) {
        let size = metal.drawableSize, W = Int(size.width), H = Int(size.height); guard W > 64, H > 64 else { return }
        let t = r.target(W, H); r.resize(W, H, scale: 1); r.cut(); for _ in 0..<12 { r.draw(view, time: played, into: t) }; r.cut(); r.record?.skip(); still = 0
        let px = r.pixels(t), f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"; let name = "Island \(f.string(from: Date()))", dir = folder ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0], share = folder == nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = Renderer.pngData(px, W, H); var url = dir.appendingPathComponent(name + ".png"), n = 2; while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(name) \(n).png"); n += 1 }
            var trouble = data == nil ? "it cannot be made" : nil; do { try data?.write(to: url) } catch { trouble = error.localizedDescription }
            DispatchQueue.main.async {
                var copied = false; if share, let data { let b = NSPasteboard.general; b.clearContents(); copied = b.setData(data, forType: .png) }
                if let trouble { print("  The picture was not saved: \(trouble)"); self?.say((copied ? "The picture is on the clipboard, but it was not saved: " : "The picture was not saved: ") + trouble) } else { print("  picture \(url.path)"); self?.say(copied ? "The picture is on the Desktop and on the clipboard." : "The picture is saved.") }
            }
        }
    }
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
        CGAssociateMouseAndMouseCursorPosition(on ? 0 : 1); if on { NSCursor.hide(); NSAnimationContext.runAnimationGroup { $0.duration = 6; help.animator().alphaValue = 0 } } else { NSCursor.unhide(); keys = []; striking = false; help.alphaValue = 1 }; dot.isHidden = !on
    }
    override func mouseDown(with e: NSEvent) { if script != nil { return }; if captured { striking = true } else { pause(false); capture(true) } }
    override func mouseUp(with e: NSEvent) { if script == nil { striking = false } }
    override func mouseMoved(with e: NSEvent) { look(e) }
    override func mouseDragged(with e: NSEvent) { look(e) }
    private func look(_ e: NSEvent) { guard captured else { return }; walker.yaw += Float(e.deltaX) * 0.0022; walker.pitch = max(-1.5, min(1.5, walker.pitch - Float(e.deltaY) * 0.0022)) }
    override func flagsChanged(with e: NSEvent) { walker.run = e.modifierFlags.contains(.shift) }
    override func keyUp(with e: NSEvent) { keys.remove(e.keyCode) }
    override func keyDown(with e: NSEvent) {
        if e.isARepeat { return }; press(e.keyCode)
    }
    func press(_ key: UInt16) {
        if paused && ![35, 8, 3, 46].contains(key) { return }; keys.insert(key)
        switch key {
        case 53: capture(false)
        case 49: walker.jump = true
        case 3: window?.toggleFullScreen(nil)
        case 46: sound.muted.toggle()
        case 17: holds.toggle(); say(holds ? "The sun stands still." : "The sun moves again.")
        case 18: choose(.hands)
        case 19: choose(.axe)
        case 20: choose(.shovel)
        case 14: if woods.take(view).isEmpty { say("Nothing to pick up here.") }
        case 35: if paused { pause(false); capture(true) } else { pause(true) }
        case 8: takePicture()
        case 27, 24: let s: [Float] = [0.5, 0.67, 1], k = s.indices.min { abs(s[$0] - scale) < abs(s[$1] - scale) }!; scale = s[max(0, min(2, k + (key == 24 ? 1 : -1)))]; say(String(format: "Sharpness %.0f%%", scale * 100))
        default: break
        }
    }
    @objc func tick(_ link: CADisplayLink) {
        let now = link.timestamp; if start == 0 { start = now; last = now; since = now; sound.start(); openLog(); if recording { r.record = FrameRecorder(); r.profile = true } }
        let gap = now - last, dt = Float(min(max(gap, 0.001), 0.05)); last = now; script?.run(self, Float(now - start)); if !paused { played += dt }; let T = played; r.record?.begin(link.timestamp, T)
        worstGap = max(worstGap, gap); if seconds > 0 && T > 2 { gaps.append(gap) }
        func on(_ k: UInt16...) -> Float { k.contains { keys.contains($0) } ? 1 : 0 }
        walker.forward = on(13, 126) - on(1, 125); walker.side = on(2, 124) - on(0, 123)
        if seconds > 0 { walker.autopilot(dt) }
        if !paused {
            walker.others = r.people.map(\.pos); walker.update(dt); view = walker.camera(dt); r.record?.mark(.move); r.life?.update(dt, player: view.eye); for p in r.people { p.update(dt, player: view.eye) }
            if striking { hands.start() }
            if hands.update(dt) { let s = woods.swing(view, hands.tool); hands.end = s.end; if s.events.contains(.sore) { hands.hurt(); say("Ouch! That hurts a little.") } }
            if hands.swings { woods.swish(view) }
            if hands.reaching { hands.room = woods.room(view, people: r.people.map(\.pos)) }
            woods.update(dt, eye: view.eye); if holds { skipped -= Double(dt) }; let c = max(0, woods.world.clock + skipped); r.hour = Day.hour(c); r.moonAge = Day.moon(c); r.smallAge = Day.smallMoon(c); r.station = Day.station(c); r.cloudClock = woods.world.clock; r.skyAhead = { [holds] s in let t = max(0, c + (holds ? 0 : s)); return (Day.hour(t), Day.moon(t)) }; sound.night = r.night; r.held = seconds > 0 && script == nil ? nil : hands.place(view, dt); bar.logs = woods.world.count(.log)
            for (n, away) in woods.noises { sound.play([.punch: .punch, .chop: .chop, .creak: .creak, .crash: .crash, .take: .take, .swish: .swish, .metal: .metal, .stone: .stone, .dull: .dull, .sand: .sand][n]!, away: away) }; woods.noises = []
            if tickNo % 6 == 0 { set(hint, woods.item(view) != nil ? "E  pick up the log" : woods.standingUntouched && woods.tree(view) != nil ? (hands.tool == .axe ? "Hold the mouse button to chop" : "Hold the mouse button to punch") : "") }
            if (woods.changed && now - saved > 2) || now - saved > 60 { saved = now; keep(); woods.changed = false }
        }
        let cam = view; r.record?.mark(.animals)
        let k = pixelScale(), size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        if tickNo % 12 == 0 {
            sound.listen(at: V2(cam.eye.x, cam.eye.z), ground: r.ground)
        }
        if paused {
            // Nothing moves, so a few frames are enough. A change of size needs new ones.
            if metal.drawableSize != CGSize(width: (bounds.width * pixelScale()).rounded(), height: (bounds.height * pixelScale()).rounded()) { still = 0 }
            still += 1; if still > 16 { r.record?.skip(); since = now; count = 0; window?.title = "Island   paused"; return }
        }
        if heard != walker.steps { heard = walker.steps; sound.step(wet: walker.wet) }; r.record?.mark(.sound)
        tickNo += 1; count += 1
        if now - since > 1 { window?.title = String(format: "Island   %02d:%02d   %.0f frames a second   %.1f ms   %.0f%% of %.0f x %.0f", Int(r.hour), Int(r.hour * 60) % 60, Double(count) / (now - since), r.gpuMs, scale * 100, size.width, size.height) + (sound.muted ? "   sound off" : ""); writeLog(cam, T, Double(count) / (now - since), size); count = 0; since = now }; r.record?.view(cam, size, scale); r.record?.mark(.notes)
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
    func applicationWillTerminate(_ n: Notification) { view?.keep() }
    func applicationDidResignActive(_ n: Notification) { view?.capture(false) }
}
@MainActor func runWalkWindow(_ r: WalkRenderer, world: BeachWorld, scale: Float) {
    let app = NSApplication.shared, d = Delegate(); app.setActivationPolicy(.regular); app.delegate = d
    let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(); sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = sub; menu.addItem(item); app.mainMenu = menu
    let walker = Walker(world: world, ground: r.ground), woods = Woods(r, world)
    // Scripted runs always use an untouched island, and never change the saved one.
    let keeps = seconds == 0 && !playing
    if keeps { if newIsland, FileManager.default.fileExists(atPath: Woods.file.path) { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; let old = Woods.file.deletingLastPathComponent().appendingPathComponent("island-before-\(f.string(from: Date())).json"); do { try FileManager.default.moveItem(at: Woods.file, to: old); print("  The old island is kept in \(old.path)") } catch { fail("The old island cannot be moved: \(error.localizedDescription)") } } else { woods.load(from: Woods.file) } }
    let view = GameView(r, walker, woods, scale); view.keeps = keeps; if playing { view.script = PlayScript() }; d.view = view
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
/// Plays the game by itself, to test the window: punches, chops, picks up a log, pauses, and takes a picture.
@MainActor private final class PlayScript {
    private var step = 0, tree: Tree?, clock: Float = 0, blows = 0
    private var picture: URL { out.appendingPathComponent("play") }
    private func check(_ ok: Bool, _ s: String) { print("  \(ok ? "ok  " : "FAIL") play: \(s)") }
    func run(_ v: GameView, _ t: Float) {
        func aim(_ p: V3) { let d = normalize(p - v.view.eye); v.walker.yaw = atan2f(d.x, -d.z); v.walker.pitch = asinf(d.y) }
        if step == 2 || step == 3, let k = tree { aim(V3(k.at.x, v.view.eye.y - 0.1, k.at.y)); v.striking = v.woods.world.fall(k.spot) == nil }
        if step == 6, let i = v.woods.world.items.min(by: { $0.key < $1.key })?.value { let q = i.at + i.toward * (i.length / 2); aim(V3(q.x, v.r.ground(q) + i.radius, q.y)) }
        switch step {
        case 0 where t > 1:
            tree = v.woods.nearestTree(to: V2(10, -13), tall: 4...30); let k = tree!, d = V2(0.6, 0.8), p = k.at + d * (k.radius + 1.0); v.walker.pos = V3(p.x, v.r.ground(p), p.y); step = 1
        case 1 where t > 1.5: aim(V3(tree!.at.x, v.view.eye.y - 0.1, tree!.at.y)); v.striking = true; step = 2
        case 2 where t > 4: check(v.message.stringValue.hasPrefix("Ouch"), "the first punch hurts"); v.press(19); step = 3
        case 3: if v.woods.world.fall(tree!.spot) != nil { check(true, String(format: "the tree falls after %.1f s", t)); v.striking = false; clock = t; step = 4 } else if t > 14 { check(false, "the tree does not fall: tree \(tree!.at) radius \(tree!.radius), eye \(v.view.eye), in reach \(v.woods.tree(v.view) != nil)"); step = 9 }
        case 4 where t > clock + tree!.fallSeconds + 1.2:
            let i = v.woods.world.items.min { $0.key < $1.key }; check(i != nil, "the tree broke into logs"); if let i = i?.value { let q = i.at + i.toward * (i.length / 2), p = q + V2(-i.toward.y, i.toward.x) * 1.2; v.walker.pos = V3(p.x, v.r.ground(p), p.y); clock = t }; step = 5
        case 5 where t > clock + 0.4: if let i = v.woods.world.items.min(by: { $0.key < $1.key })?.value { let q = i.at + i.toward * (i.length / 2); aim(V3(q.x, v.r.ground(q) + i.radius, q.y)) }; clock = t; step = 6
        case 6 where t > clock + 0.4: let had = v.woods.world.items.min { $0.key < $1.key }?.value; v.press(14); check(v.woods.world.count(.log) == 1, "a log is in the pack" + (had.map { " (log at \($0.at) toward \($0.toward), eye \(v.view.eye), yaw \(v.view.yaw), pitch \(v.view.pitch))" } ?? "")); try? FileManager.default.createDirectory(at: picture, withIntermediateDirectories: true); v.takePicture(into: picture); clock = t; step = 7
        case 7 where t > clock + 2.5: check(v.message.stringValue == "The picture is saved.", "picture: \(v.message.stringValue)"); v.press(35); clock = t; blows = Int(v.played * 1000); step = 8
        case 8 where t > clock + 1.5: check(v.paused && Int(v.played * 1000) == blows, "the pause stops the clock"); v.press(35); clock = t; step = 10
        case 10 where t > clock + 0.5: check(!v.paused && Int(v.played * 1000) > blows, "the game continues"); v.capture(false); print("  play finished"); exit(0)
        case 9: exit(1)
        default: break
        }
    }
}
