import AppKit
import QuartzCore
import SwiftUI

@MainActor private final class Bench: ObservableObject {
    let stage: HandStage
    @Published var poses: HandPoses { didSet { stage.poses = poses; dirty = true } }
    @Published var axe = false { didSet { stage.axe = axe } }
    @Published var look = HandLook.around { didSet { stage.look = look } }
    @Published var old = false { didSet { stage.old = old } }
    @Published var note = ""
    var dirty = false
    init(_ s: HandStage) { stage = s; poses = s.poses }
    var pose: HandPose { get { axe ? poses.grip : poses.fist } set { if axe { poses.grip = newValue } else { poses.fist = newValue } } }
    func save() { do { try poses.save(); stage.saved = poses; note = "Saved in hand.json." } catch { note = "Could not save: \(error.localizedDescription)" } }
    func back(_ p: HandPoses) { pose = axe ? p.grip : p.fist }
}

@MainActor private final class StageView: NSView {
    let bench: Bench, metal = CAMetalLayer(); private var start = 0.0
    init(_ b: Bench) {
        bench = b; super.init(frame: .zero); metal.device = b.stage.r.dev; metal.pixelFormat = .rgba16Float; metal.framebufferOnly = true; metal.wantsExtendedDynamicRangeContent = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3); layer = metal; wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() { if window != nil { let l = displayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); l.add(to: .main, forMode: .common) } }
    override func mouseDragged(with e: NSEvent) { bench.stage.turn += V2(Float(e.deltaX), Float(e.deltaY)) * 0.008 }
    override func scrollWheel(with e: NSEvent) { bench.stage.zoom = max(0.6, min(4, bench.stage.zoom * expf(Float(e.scrollingDeltaY) * 0.01))) }
    @objc private func tick(_ l: CADisplayLink) {
        if start == 0 { start = l.timestamp }; let s = bench.stage, k = window?.backingScaleFactor ?? 1, size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        guard size.width > 64, size.height > 64, window?.occlusionState.contains(.visible) == true else { return }
        if bench.dirty { bench.dirty = false; s.update() }
        if metal.drawableSize != size { metal.drawableSize = size }; s.r.resize(Int(size.width), Int(size.height), scale: 0.67)
        guard let d = metal.nextDrawable() else { return }
        s.r.draw(s.place(), time: Float(l.timestamp - start), into: d.texture, present: d, peak: Float(max(1, min(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1, 6))))
    }
}
private struct Stage: NSViewRepresentable { let bench: Bench; func makeNSView(context: Context) -> StageView { StageView(bench) }; func updateNSView(_ v: StageView, context: Context) {} }

private struct HandView: View {
    @ObservedObject var bench: Bench
    var body: some View { HStack(spacing: 0) { Stage(bench: bench); Divider(); ScrollView { controls.padding(16) }.frame(width: 340) } }
    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Pose", selection: $bench.axe) { Text("Fist").tag(false); Text("Axe").tag(true) }.pickerStyle(.segmented)
            Picker("View", selection: $bench.look) { Text("Around").tag(HandLook.around); Text("At rest").tag(HandLook.rest); Text("Hit").tag(HandLook.hit) }.pickerStyle(.segmented)
            HStack { ForEach([("Back", V2(0, 0)), ("Palm", V2(.pi, 0)), ("Front", V2(-.pi / 2, 0)), ("Thumb", V2(0.6, 0.9))], id: \.0) { v in Button(v.0) { bench.look = .around; bench.stage.turn = v.1 } } }.controlSize(.small)
            Toggle("Show the hand that is in the game now", isOn: $bench.old)
            Text("Drag to turn the hand. Scroll to zoom.").font(.callout).foregroundStyle(.secondary)
            ForEach(["Thumb", "Index finger", "Middle finger", "Ring finger", "Little finger", "Hand"] + (bench.axe ? ["On the handle"] : []), id: \.self) { group in
                Text(group).font(.headline).padding(.top, 5)
                ForEach(HandPose.settings.filter { $0.group == group }, id: \.key) { s in
                    HStack {
                        Text(s.name).frame(width: 122, alignment: .leading)
                        Slider(value: Binding(get: { bench.pose[s.key] }, set: { bench.pose[s.key] = $0 }), in: s.low...s.high)
                        Text("\(Int(bench.pose[s.key].rounded()))" + (["forward", "away"].contains(s.key) ? "" : "°")).monospacedDigit().frame(width: 38, alignment: .trailing)
                    }.controlSize(.small)
                }
            }
            HStack { Button("Save") { bench.save() }.keyboardShortcut("s"); Button("Back to saved") { bench.back(bench.stage.saved) }; Button("Start again") { bench.back(HandPoses()) } }.padding(.top, 8)
            Text(bench.note).font(.callout).foregroundStyle(.secondary)
        }
    }
}

@MainActor private final class HandDelegate: NSObject, NSApplicationDelegate { func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true } }

@MainActor func runHandWindow(_ stage: HandStage) {
    let app = NSApplication.shared, d = HandDelegate(); app.setActivationPolicy(.regular); app.delegate = d
    let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(); sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = sub; menu.addItem(item); app.mainMenu = menu
    let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 900), size = NSSize(width: min(1400, area.width * 0.85), height: min(900, area.height * 0.88))
    let w = NSWindow(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = "Hand"; w.contentView = NSHostingView(rootView: HandView(bench: Bench(stage))); w.isReleasedWhenClosed = false; w.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
    if seconds > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)) { print("  The window opened"); exit(0) } }
    app.run()
}
