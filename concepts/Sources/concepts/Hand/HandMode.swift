import Foundation
import simd

/// How to look at the hand: from any side, or through the eyes of the player, at rest or at the moment of a hit.
enum HandLook: Hashable { case around, rest, hit }

/// Draws the hand on the beach, with the renderer of the game.
final class HandStage {
    let r: WalkRenderer, model: HandModel, open: Camera; var poses = HandPoses.load(), saved = HandPoses.load(), axe = false, look = HandLook.around, turn = V2(0.6, 0.9), millis = 0.0, zoom: Float = 1
    init() {
        let world = beachWorld(groundMeshes: false); r = WalkRenderer(world: world); r.people = []
        do { model = try HandModel() } catch { fail("Cannot read the arm: \(error.localizedDescription).") }
        open = Camera(eye: V3(0, max(r.ground(V2(0, 0)), -1.1) + 1.7, 0), yaw: 0.05, pitch: 0.02); update()
    }
    func update() { let t = Date(); for a in [false, true] { r.setHand(model.shape(a ? poses.grip : poses.fist), axe: a) }; Hands.elbows = [model.elbow(poses.fist), model.elbow(poses.grip)]; millis = Date().timeIntervalSince(t) * 1000 }
    /// Places the hand, and returns the view to draw.
    func place() -> Camera {
        var v = open
        if look == .around {
            v.fov = 34 / zoom; v.pitch = -0.35
            let F = V3(sinf(v.yaw) * cosf(v.pitch), sinf(v.pitch), -cosf(v.yaw) * cosf(v.pitch)), R = V3(cosf(v.yaw), 0, sinf(v.yaw)), U = cross(R, F)
            let spin = simd_float3x3(simd_quatf(angle: turn.y, axis: V3(1, 0, 0)) * simd_quatf(angle: turn.x, axis: V3(0, 1, 0))), m3 = simd_float3x3(R, U, -F) * spin, p = v.eye + F * 0.36
            func m(_ o: V3) -> M4 { M4(SIMD4(m3.columns.0, 0), SIMD4(m3.columns.1, 0), SIMD4(m3.columns.2, 0), SIMD4(p - m3 * o, 1)) }
            r.held = WalkRenderer.Held(hand: m(Hands.rest), oldHand: m(Hands.rest), tool: m(.zero), oldTool: m(.zero), axe: axe); return v
        }
        v.pitch = -0.2; var h = Hands(); h.tool = axe ? .axe : .hands; for _ in 0..<120 { _ = h.update(1 / 60) }
        if look == .hit { h.start(); while !h.update(1 / 240) {} }
        r.held = h.place(v, 0); return v
    }
}

/// concepts hand              opens the window with the hand and the sliders
/// concepts hand shots        saves pictures of both poses from all sides, and through the eyes of the player. Add start for
///                            the poses that the window starts with, instead of the saved ones
func handMode() {
    let stage = HandStage(); mark("ready")
    if args.contains("start") { stage.poses = HandPoses(); stage.update(); args.removeAll { $0 == "start" } }
    switch args.dropFirst().first {
    case "shots":
        let r = stage.r; print(String(format: "  both poses made in %.0f ms", stage.millis))
        for axe in [false, true] {
            stage.axe = axe; let kind = axe ? "grip" : "fist"
            func shot(_ name: String, _ W: Int, _ H: Int) { if args.count > 2 && !args.contains(kind) { return }; let t = r.target(W, H), v = stage.place(); r.resize(W, H, scale: 1); r.cut(); for k in 0..<14 { r.draw(v, time: 20 + Float(k) / 60, into: t) }; r.save(t, out.appendingPathComponent("hand-\(kind)-\(name).png")) }
            stage.look = .around; for (k, a) in [V2(0, 0), V2(4.2, 0.5), V2(3.14, 0), V2(-1.57, 0), V2(0.6, 0.9), V2(2.6, 0.7)].enumerated() { stage.turn = a; shot("\(k)", 700, 700) }
            // Close, at the size that a player with a large display sees
            stage.zoom = 2.6; for (k, a) in [V2(4.2, 0.3), V2(2.6, 0.9), V2(3.14, 0.1)].enumerated() { stage.turn = a; shot("\(k + 6)", 1100, 1100) }; stage.zoom = 1
            stage.look = .rest; shot("rest", 3840, 2160); stage.look = .hit; shot("hit", 1920, 1080)
        }
    case let other?: fail("Unknown: hand \(other). Use shots, or nothing to open the window.")
    case nil: MainActor.assumeIsolated { runHandWindow(stage) }
    }
}
