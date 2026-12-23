/// A point on the ground: x to the east, y to the south, in metres.
public typealias Point = SIMD2<Float>

func span(_ a: Point, _ b: Point) -> Float { let d = a - b; return (d.x * d.x + d.y * d.y).squareRoot() }

/// The name of something that stands in a fixed place: where it is, to the centimetre.
/// It stays the same when other things are added to the island, so old saved games still fit.
public struct Spot: Hashable, Codable {
    public let x: Int32, y: Int32
    public init(_ p: Point) { x = Int32((p.x * 100).rounded()); y = Int32((p.y * 100).rounded()) }
}

public enum Tool: String, Codable, CaseIterable { case hands, axe, shovel }

public enum Good: String, Codable, CaseIterable { case log }

/// A tree as the rules see it. The game that draws the island supplies the list.
public struct Tree {
    public let spot: Spot, at: Point, radius: Float, height: Float
    /// Height of the stump that stays behind.
    public let cut: Float
    /// How thick the thickest stem is. The radius can be larger, because it goes around all the stems of a shrub.
    public let stem: Float
    public init(at: Point, radius: Float, height: Float, cut: Float, stem: Float? = nil) { spot = Spot(at); self.at = at; self.radius = radius; self.height = height; self.cut = cut; self.stem = stem ?? radius }

    /// How many punches it takes. A thick or tall tree takes more.
    public var strength: Float { (2 + stem * 16 * min(1, height / 8) + height * 0.15).rounded() }
    public var logs: Int { max(1, min(8, Int(height * 0.28))) }
    public var logRadius: Float { max(0.08, min(0.45, stem * 0.8)) }
    /// From the last blow until the tree lies still and breaks into logs. A tall tree falls slowly.
    public var fallSeconds: Float { 4.1 * (height / 14.7).squareRoot() + 1.6 }
}

/// Something that lies on the ground and can be picked up.
public struct Item: Codable, Equatable {
    public var good: Good, at: Point, toward: Point, radius: Float, length: Float
}

/// What a player asks for. The rules decide what happens.
public enum Act {
    case strike(Spot, Tool, from: Point)
    case pickUp(Int, from: Point)
}

/// What happened. The game shows it and plays its sound.
public enum Event: Equatable {
    case hit(Spot, Tool, left: Float)
    /// The first punch hurts, and does no other harm.
    case sore
    case felled(Spot, toward: Point)
    case broke(Spot, items: [Int])
    case picked(Int, Good)
    case sprouted(Spot)
    case regrown(Spot)
}
