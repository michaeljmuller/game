import Foundation
import simd

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String, _ fallback: Int) -> Int {
    guard let k = args.firstIndex(of: "--" + name), k + 1 < args.count, let v = Int(args[k + 1]), v > 0 else { return fallback }
    args.removeSubrange(k...(k + 1)); return v
}
let width = option("width", 5120), height = option("height", 2160), spp = option("samples", 128), only = option("variation", 0)
guard args == ["aurora"] else {
    fail("Usage: concepts aurora [--width 5120] [--height 2160] [--samples 128] [--variation 1-3]")
}

let out = URL(fileURLWithPath: "out")
try FileManager.default.createDirectory(at: out.appendingPathComponent("cache"), withIntermediateDirectories: true)
let t0 = Date()
func mark(_ s: String) { print(String(format: "[%5.1fs] ", Date().timeIntervalSince(t0)) + s) }

mark("terrain")
let land = Terrain(cache: out.appendingPathComponent("cache/peak-v4.bin"))
mark("objects")
var meshes = land.meshes()
var place = [Placement(mesh: 0, pos: .zero), Placement(mesh: 1, pos: .zero)]

var lake = Mesh()
lake.quad(V3(-900, 0, 300), V3(900, 0, 300), V3(900, 0, -1500), V3(-900, 0, -1500), .water)
meshes.append(lake); place.append(Placement(mesh: 2, pos: .zero, mask: 2))

let firstTree = meshes.count, treeHeights: [Float] = [17, 14, 19, 11, 6]
meshes += treeHeights.enumerated().map { conifer(height: $1, seed: 40 + $0) }
let firstRock = meshes.count
meshes += (0..<5).map { boulder(seed: 10 + $0) }
let hutMesh = meshes.count, hutParts = hut()
meshes.append(hutParts.mesh)

let eyeXZ = V2(-6, 3)
let hutAngle: Float = -0.62
let hutPos = V3(Terrain.hutAt.x, land.height(Terrain.hutAt) + 0.45, Terrain.hutAt.y)
place.append(Placement(mesh: hutMesh, pos: hutPos, angle: hutAngle))

var rng = RNG(2024)
func ground(_ p: V2) -> Float {
    let l = p - Terrain.patchMin
    let inside = l.x > 24 && l.y > 24 && l.x < Terrain.patchSize - 24 && l.y < Terrain.patchSize - 24
    return inside ? land.detailed(p) : land.height(p)
}
/// Keeps a clear view across the lake and around the hut.
func blocked(_ p: V2) -> Bool {
    if length(p - Terrain.hutAt) < 7.5 { return true }
    let d = p - eyeXZ
    return length(d) < 7 || (d.y < 6 && d.y > -75 && abs(d.x) < 9 - d.y * 0.62)
}
var trees = 0
func plant(_ p: V2, near: Bool) {
    let y = ground(p)
    guard y > 0.9, y < 520 + 160 * fbm(V3(p.x / 260, 1, p.y / 260), 3), land.slopeUp(p) > 0.74, !blocked(p) else { return }
    let kind = min(4, Int(rng.next() * 5))
    place.append(Placement(mesh: firstTree + kind, pos: V3(p.x, y - 0.15, p.y), angle: rng.next() * 6.28, scale: rng.range(0.7, 1.25), shade: rng.next()))
    trees += 1
}
for _ in 0..<420_000 {
    let p = V2(rng.range(-3600, 3600), rng.range(-5200, 260))
    let clump = fbm(V3(p.x / 210, 6, p.y / 210), 4)
    if rng.next() < smooth(-0.22, 0.25, clump) { plant(p, near: false) }
}
// Hand-placed frame for the picture.
for (x, z, k, s) in [(17.5, -17, 2, 0.95), (23, -20, 0, 0.9), (25, -11, 1, 1.0), (14.5, -13.5, 4, 0.7),
                     (41, -66, 0, 0.95), (45, -59, 2, 0.9), (38, -71, 1, 0.9), (25, -68, 3, 1.0), (21.5, -62, 4, 1.0), (50, -68, 0, 1.0)] as [(Float, Float, Int, Float)] {
    let y = ground(V2(x, z))
    if y > 0.3 { place.append(Placement(mesh: firstTree + k, pos: V3(x, y - 0.15, z), angle: x * 3.7, scale: s, shade: rng.next())) }
}
for _ in 0..<60_000 {
    let p = V2(rng.range(-140, 140), rng.range(-220, 60))
    let y = ground(p)
    guard y > -0.8, y < 0.55, length(p - eyeXZ) > 3.5, length(p - Terrain.hutAt) > 5 else { continue }
    guard rng.next() < 0.16 * smooth(-0.1, 0.35, noise(V3(p.x / 9, 1, p.y / 9))) else { continue }
    let s = 0.12 + 0.75 * powf(rng.next(), 5)
    place.append(Placement(mesh: firstRock + Int(rng.next() * 4.99), pos: V3(p.x, y + s * 0.15, p.y), angle: rng.next() * 6.28, scale: s, shade: rng.next()))
}
mark("sending to GPU, \(trees) trees")
let gpu = Renderer()
gpu.load(meshes: meshes, placements: place)

func v4(_ v: V3, _ w: Float = 0) -> SIMD4<Float> { SIMD4(v, w) }
var u = Uniforms()
let eye = V3(eyeXZ.x, max(ground(eyeXZ), 0.4) + 1.7, eyeXZ.y)
let fwd = normalize(V3(0.045, 0.075, -1)), right = normalize(cross(fwd, V3(0, 1, 0)))
u.eye = v4(eye); u.fwd = v4(fwd, tanf(47 / 2 * .pi / 180)); u.right = v4(right); u.up = v4(cross(right, fwd))
let ca = cosf(hutAngle), sa = sinf(hutAngle), l = hutParts.lamp
u.lampPos = v4(hutPos + V3(l.x * ca + l.z * sa, l.y, -l.x * sa + l.z * ca), 14)
u.lampDir = v4(V3(sa, 0, ca))
u.lampColor = SIMD4(1.0, 0.46, 0.11, 2.6)
u.keyDir = v4(normalize(V3(-0.75, 0.55, 0.42)))
u.bloom = 0.10

struct Look { var name: String, low, mid, high, zenith, horizon, key, ground: V3, aurora, exposure: Float }
let looks = [
    Look(name: "emerald", low: V3(0.05, 1.0, 0.34), mid: V3(0.10, 0.50, 0.75), high: V3(0.62, 0.10, 0.85),
         zenith: V3(0.004, 0.009, 0.030), horizon: V3(0.012, 0.034, 0.070), key: V3(0.07, 0.12, 0.17), ground: V3(1.5, 5.6, 3.4), aurora: 1.0, exposure: 1.15),
    Look(name: "magenta", low: V3(0.08, 0.95, 0.62), mid: V3(0.70, 0.14, 0.80), high: V3(1.0, 0.07, 0.42),
         zenith: V3(0.009, 0.006, 0.034), horizon: V3(0.036, 0.022, 0.085), key: V3(0.10, 0.10, 0.24), ground: V3(4.6, 2.3, 4.6), aurora: 1.1, exposure: 1.15),
    Look(name: "moonlit", low: V3(0.04, 0.95, 0.52), mid: V3(0.06, 0.42, 0.95), high: V3(0.36, 0.14, 0.95),
         zenith: V3(0.005, 0.017, 0.062), horizon: V3(0.022, 0.070, 0.150), key: V3(0.50, 0.62, 0.88), ground: V3(1.6, 3.6, 4.0), aurora: 0.8, exposure: 0.95),
]
for (k, look) in looks.enumerated() where only == 0 || only == k + 1 {
    mark("rendering \(look.name)")
    u.low = v4(look.low); u.mid = v4(look.mid); u.high = v4(look.high)
    u.zenith = v4(look.zenith); u.horizon = v4(look.horizon); u.keyColor = v4(look.key); u.groundTint = v4(look.ground)
    u.aurora = look.aurora; u.exposure = look.exposure
    let s = gpu.render(u, w: width, h: height, spp: spp, to: out.appendingPathComponent("aurora-station-\(k + 1)-\(look.name)"))
    print(String(format: "  %d x %d, %d samples: %.1f seconds", width, height, spp, s))
}
mark("done")
