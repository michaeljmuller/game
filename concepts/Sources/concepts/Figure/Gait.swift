import Foundation

/// How a person walks: the curves in WalkCurves.swift, and settings that make parts of them larger or smaller.
/// The stick-figure window changes the settings and saves them in gait.json, which the game reads at start. No Apple-only code.
struct Gait: Codable, Equatable {
    var pace: Float = 1.20, stride: Float = 1.36                        // metres a second, metres for two steps
    var sway: Float = 1, bounce: Float = 1, surge: Float = 1, hipTurn: Float = 1, hipDrop: Float = 1
    var chestTurn: Float = 1, chestLean: Float = 1, head: Float = 1
    var arms: Float = 1, elbows: Float = 1, armsOut: Float = 0.6, hands: Float = 1
    var push: Float = 1, lift: Float = 1, wide: Float = 1, uneven: Float = 1, slouch: Float = 1

    /// Every setting, with its name on the screen and its limits.
    static let settings: [(name: String, group: String, path: WritableKeyPath<Gait, Float>, low: Float, high: Float)] = [
        ("Speed", "Steps", \.pace, 0.6, 1.7), ("Step length", "Steps", \.stride, 0.9, 1.7), ("Push off the toes", "Steps", \.push, 0, 1.4), ("Foot lift", "Steps", \.lift, 0, 2.5), ("Feet apart", "Steps", \.wide, 0, 2),
        ("Sway", "Hips", \.sway, 0, 2.5), ("Bounce", "Hips", \.bounce, 0, 2.5), ("Forward surge", "Hips", \.surge, 0, 2.5), ("Turn", "Hips", \.hipTurn, 0, 2.5), ("Tilt", "Hips", \.hipDrop, 0, 2.5),
        ("Chest turn", "Upper body", \.chestTurn, 0, 2.5), ("Chest rock", "Upper body", \.chestLean, 0, 2.5), ("Head", "Upper body", \.head, 0, 2.5), ("Unevenness", "Upper body", \.uneven, 0, 3), ("Slouch", "Upper body", \.slouch, 0, 2),
        ("Swing", "Arms", \.arms, 0, 2.5), ("Elbows", "Arms", \.elbows, 0, 2.5), ("Away from the body", "Arms", \.armsOut, 0, 2.5), ("Loose hands", "Arms", \.hands, 0, 2.5)]

    init() {}
    /// A setting that is missing from the file keeps its normal value.
    init(from d: Decoder) throws { let all = try d.singleValueContainer().decode([String: Float].self); for (k, p) in Self.keys { if let v = all[k] { self[keyPath: p] = v } } }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(Dictionary(uniqueKeysWithValues: Self.keys.map { ($0.0, self[keyPath: $0.1]) })) }
    private static let keys: [(String, WritableKeyPath<Gait, Float>)] = [("pace", \.pace), ("stride", \.stride), ("sway", \.sway), ("bounce", \.bounce), ("surge", \.surge), ("hipTurn", \.hipTurn), ("hipDrop", \.hipDrop), ("chestTurn", \.chestTurn), ("chestLean", \.chestLean), ("head", \.head), ("arms", \.arms), ("elbows", \.elbows), ("armsOut", \.armsOut), ("hands", \.hands), ("push", \.push), ("lift", \.lift), ("wide", \.wide), ("uneven", \.uneven), ("slouch", \.slouch)]

    static let file = URL(fileURLWithPath: "gait.json")
    static func load() -> Gait { (try? JSONDecoder().decode(Gait.self, from: Data(contentsOf: file))) ?? Gait() }
    func save() throws { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(self).write(to: Self.file) }
}
