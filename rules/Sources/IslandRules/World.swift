import Foundation

/// Everything that players changed, and the rules for changing it.
/// The untouched island is not part of this, because the game makes it from a seed.
public struct World {
    public static let ticksPerSecond = 60
    /// How near a trunk or a thing on the ground must be, in metres.
    public static let armLength: Float = 1.75, reach: Float = 2.6
    /// A stump stays bare for a while, and then the tree grows back.
    public static let stumpSeconds: Float = 20 * 60, growSeconds: Float = 25 * 60
    static let forgetSeconds: Float = 60, logLength: Float = 1.7

    struct Worn: Codable, Equatable { var damage: Float, tick: Int }
    struct Felled: Codable, Equatable { var tick: Int, toward: Point, broken = false, sprouted = false }
    struct Saved: Codable, Equatable {
        var version = 1
        /// The game must not assume that there is only one place.
        var place: String
        var tick = 0, worn: [Spot: Worn] = [:], felled: [Spot: Felled] = [:], items: [Int: Item] = [:], next = 1, pack: [Good: Int] = [:], punched = false
    }
    private var saved: Saved, trees: [Spot: Tree], rest: Float = 0

    public init(place: String, trees: [Tree]) { saved = Saved(place: place); self.trees = Dictionary(trees.map { ($0.spot, $0) }, uniquingKeysWith: { a, _ in a }) }

    // MARK: Looking

    public var items: [Int: Item] { saved.items }
    public var clock: Double { Double(saved.tick) / Double(Self.ticksPerSecond) }
    public func count(_ g: Good) -> Int { saved.pack[g] ?? 0 }
    public func tree(_ s: Spot) -> Tree? { trees[s] }
    public var changedTrees: [Spot] { Array(saved.felled.keys) }
    private func age(_ f: Felled) -> Float { Float(saved.tick - f.tick) / Float(Self.ticksPerSecond) }
    /// Nil for a tree that nobody felled. Otherwise when it was felled, which way, and whether it lies in logs already.
    public func fall(_ s: Spot) -> (seconds: Float, toward: Point, broken: Bool)? { saved.felled[s].map { (age($0), $0.toward, $0.broken) } }
    /// 1 for a full tree, 0 for a bare stump.
    public func growth(_ s: Spot) -> Float { saved.felled[s].map { max(0, min(1, (age($0) - Self.stumpSeconds) / Self.growSeconds)) } ?? 1 }

    // MARK: Changing

    public mutating func perform(_ act: Act) -> [Event] {
        switch act {
        case let .strike(spot, tool, from):
            guard tool != .shovel, let t = trees[spot], saved.felled[spot] == nil, span(from, t.at) - t.radius < Self.armLength else { return [] }
            var w = saved.worn[spot] ?? Worn(damage: 0, tick: saved.tick), events: [Event] = []
            if Float(saved.tick - w.tick) / Float(Self.ticksPerSecond) > Self.forgetSeconds { w.damage = 0 }
            // Ten punches do as much as one blow with the axe.
            w.damage += tool == .axe ? 3 : 0.3; w.tick = saved.tick
            events.append(.hit(spot, tool, left: max(0, 1 - w.damage / t.strength)))
            if tool == .hands && !saved.punched { saved.punched = true; events.append(.sore) }
            if w.damage >= t.strength - 0.01 {
                // It falls away from whoever cuts it.
                let d = span(t.at, from), away = d > 0.01 ? (t.at - from) / d : Point(1, 0)
                saved.worn[spot] = nil; saved.felled[spot] = Felled(tick: saved.tick, toward: away); events.append(.felled(spot, toward: away))
            } else { saved.worn[spot] = w }
            return events
        case let .pickUp(id, from):
            guard let i = saved.items[id], Self.distance(from, to: i) < Self.reach else { return [] }
            saved.items[id] = nil; saved.pack[i.good, default: 0] += 1; return [.picked(id, i.good)]
        }
    }
    /// From a point to the nearest part of something that lies on the ground.
    public static func distance(_ p: Point, to i: Item) -> Float {
        let d = p - i.at, along = max(0, min(i.length, d.x * i.toward.x + d.y * i.toward.y)); return span(p, i.at + i.toward * along)
    }

    /// Lets time pass, in fixed steps, so that every computer gets the same result.
    public mutating func advance(_ seconds: Float) -> [Event] {
        rest += seconds; let n = Int(rest * Float(Self.ticksPerSecond)); if n < 1 { return [] }
        rest -= Float(n) / Float(Self.ticksPerSecond); saved.tick += n
        var events: [Event] = []
        for (s, f) in saved.felled.sorted(by: { ($0.value.tick, $0.key.x, $0.key.y) < ($1.value.tick, $1.key.x, $1.key.y) }) {
            guard let t = trees[s] else { continue }; let a = age(f)
            if !f.broken && a > t.fallSeconds {
                var made: [Int] = []
                for k in 0..<t.logs {
                    let start = t.at + f.toward * (t.radius + 0.35 + Float(k) * (Self.logLength + 0.22))
                    // The trunk gets thinner towards the top
                    saved.items[saved.next] = Item(good: .log, at: start, toward: f.toward, radius: t.logRadius * (1 - 0.35 * Float(k) / Float(t.logs)), length: Self.logLength); made.append(saved.next); saved.next += 1
                }
                saved.felled[s]!.broken = true; events.append(.broke(s, items: made))
            }
            if !f.sprouted && a > Self.stumpSeconds { saved.felled[s]!.sprouted = true; events.append(.sprouted(s)) }
            if a > Self.stumpSeconds + Self.growSeconds { saved.felled[s] = nil; events.append(.regrown(s)) }
        }
        return events
    }

    // MARK: Saving

    public func save() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(saved) }
    public enum Trouble: Error { case otherPlace, newerVersion }
    /// Continues a saved game on the same island. Trees that no longer exist are left out.
    public mutating func load(_ d: Data) throws {
        var s = try JSONDecoder().decode(Saved.self, from: d)
        if s.place != saved.place { throw Trouble.otherPlace }; if s.version > saved.version { throw Trouble.newerVersion }
        s.felled = s.felled.filter { trees[$0.key] != nil }; s.worn = s.worn.filter { trees[$0.key] != nil }; saved = s; rest = 0
    }
}
