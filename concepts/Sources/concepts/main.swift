import Foundation
import simd

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String, _ fallback: Int) -> Int {
    guard let k = args.firstIndex(of: "--" + name), k + 1 < args.count, let v = Int(args[k + 1]), v > 0 else { return fallback }
    args.removeSubrange(k...(k + 1)); return v
}
let width = option("width", 5120), height = option("height", 2160), spp = option("samples", 128), only = option("variation", 0), resolution = option("resolution", 67), playing = args.starts(with: ["walk", "play"]), seconds = option("seconds", playing ? 26 : 0), windowShare = option("window", 0)
let newIsland = args.contains("--new"); args.removeAll { $0 == "--new" }
let recording = !args.contains("--no-record"); args.removeAll { $0 == "--no-record" }
guard args == ["aurora"] || args == ["beach"] || args == ["valley"] || args == ["desert"] || args.first == "walk" || args.first == "figure" || args.first == "hand" else {
    fail("Usage: concepts aurora|beach|valley|desert|walk|figure|hand [--width 5120] [--height 2160] [--samples 128] [--variation 1-3]")
}

let out = URL(fileURLWithPath: "out")
try FileManager.default.createDirectory(at: out.appendingPathComponent("cache"), withIntermediateDirectories: true)
let t0 = Date()
func v4(_ v: V3, _ w: Float = 0) -> SIMD4<Float> { SIMD4(v, w) }
func mark(_ s: String) { print(String(format: "[%5.1fs] ", Date().timeIntervalSince(t0)) + s) }

switch args.first {
case "aurora": auroraScene()
case "valley": valleyScene()
case "desert": desertScene()
case "walk": walkMode()
case "figure": figureMode()
case "hand": handMode()
default: beachScene()
}
mark("done")
