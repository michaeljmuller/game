import AppKit
import SwiftUI

/// The window with the stick figures and the sliders.
@MainActor private final class Table: ObservableObject {
    let stage: FigureStage
    @Published var gait: Gait { didSet { stage.gait = gait } }
    @Published var other: Int { didSet { choose() } }
    @Published var together = false { didSet { stage.together = together } }
    @Published var speed = 1.0
    @Published var rough = Footing.beach { didSet { stage.floor.rough = rough } }
    @Published var stopped = false
    @Published var note = ""
    private var last: Date?
    init(_ s: FigureStage) { stage = s; gait = s.gait; other = s.recordings.isEmpty ? 0 : 2 + (s.recordings.firstIndex { $0.name == "35_01" } ?? 0); choose() }
    private func choose() { stage.other = other == 0 ? .none : other == 1 ? .saved : .person(other - 2) }
    func advance(_ now: Date) { let gap = last.map { now.timeIntervalSince($0) } ?? 0; last = now; if !stopped { stage.step(Float(min(max(gap, 0), 0.05) * speed)) } }
    func save() { do { try gait.save(); stage.saved = gait; note = "Saved. The game uses these settings the next time it opens." } catch { note = "Could not save: \(error.localizedDescription)" } }
}

private struct FigureView: View {
    @ObservedObject var table: Table
    @State private var from: Float?
    var body: some View {
        HStack(spacing: 0) {
            TimelineView(.animation) { t in
                Canvas { g, size in table.advance(t.date); g.withCGContext { table.stage.draw($0, size) } }
            }
            .gesture(DragGesture().onChanged { d in if from == nil { from = table.stage.turn }; table.stage.turn = from! + Float(d.translation.width) * 0.008 }.onEnded { _ in from = nil })
            Divider()
            ScrollView { controls.padding(16) }.frame(width: 330)
        }
    }
    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Compare with", selection: $table.other) {
                Text("Nobody").tag(0); Text("Saved settings").tag(1)
                ForEach(Array(table.stage.recordings.enumerated()), id: \.offset) { i, r in Text("Real person \(r.name)").tag(i + 2) }
            }
            HStack { Text("Ground"); ForEach([("Pavement", Footing.pavement), ("Beach", Footing.beach), ("Forest", Footing.forest), ("Rocks", Footing.rocks)], id: \.0) { g in Button(g.0) { table.rough = g.1 }.fontWeight(table.rough == g.1 ? .bold : .regular) } }.controlSize(.small)
            Toggle("Draw both in the same place", isOn: $table.together)
            HStack { Text("Playback"); Slider(value: $table.speed, in: 0.1...1); Text("\(Int(table.speed * 100))%").monospacedDigit().frame(width: 42, alignment: .trailing) }
            HStack {
                Button(table.stopped ? "Play" : "Pause") { table.stopped.toggle() }.keyboardShortcut(.space, modifiers: [])
                Button("Next moment") { table.stopped = true; table.stage.step(1 / 60) }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            HStack { Text("View"); ForEach([("Side", Float(0)), ("Angle", 0.9), ("Front", .pi / 2), ("Back", -.pi / 2)], id: \.0) { v in Button(v.0) { table.stage.turn = v.1 } } }
            ForEach(["Steps", "Hips", "Upper body", "Arms"], id: \.self) { group in
                Text(group).font(.headline).padding(.top, 6)
                ForEach(Gait.settings.indices.filter { Gait.settings[$0].group == group }, id: \.self) { i in
                    let s = Gait.settings[i]
                    HStack {
                        Text(s.name).frame(width: 128, alignment: .leading)
                        Slider(value: Binding(get: { table.gait[keyPath: s.path] }, set: { table.gait[keyPath: s.path] = $0 }), in: s.low...s.high)
                        Text(String(format: "%.2f", table.gait[keyPath: s.path])).monospacedDigit().frame(width: 38, alignment: .trailing)
                    }.controlSize(.small)
                }
            }
            HStack {
                Button("Save for the game") { table.save() }.keyboardShortcut("s")
                Button("Back to saved") { table.gait = table.stage.saved }
                Button("Normal") { table.gait = Gait() }
            }.padding(.top, 10)
            Text(table.note).font(.callout).foregroundStyle(.secondary)
        }
    }
}

@MainActor private final class FigureDelegate: NSObject, NSApplicationDelegate { func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true } }

@MainActor func runFigureWindow(_ stage: FigureStage) {
    let app = NSApplication.shared, d = FigureDelegate(); app.setActivationPolicy(.regular); app.delegate = d
    let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(); sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = sub; menu.addItem(item); app.mainMenu = menu
    let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 900), size = NSSize(width: min(1280, area.width * 0.8), height: min(860, area.height * 0.85))
    let w = NSWindow(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = "Walking"; w.contentView = NSHostingView(rootView: FigureView(table: Table(stage))); w.isReleasedWhenClosed = false; w.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
    if seconds > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)) { print("  The window opened"); exit(0) } }
    app.run()
}
