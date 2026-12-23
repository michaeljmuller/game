import Foundation
import simd

/// How difficult the ground is to walk on: 0 is pavement, 1 is loose rock. No Apple-only code.
enum Footing {
    static let pavement: Float = 0, firmSand: Float = 0.22, beach: Float = 0.35, trail: Float = 0.45, forest: Float = 0.75, rocks: Float = 1

    /// The ground of the beach world. The stream bed and steep places count as rough.
    static func at(_ p: V2, ground: (V2) -> Float) -> Float {
        let inland = Beach.inland(p), e: Float = 0.6, slope = length(V2(ground(p + V2(e, 0)) - ground(p - V2(e, 0)), ground(p + V2(0, e)) - ground(p - V2(0, e)))) / (2 * e)
        var r = mix(firmSand, beach, smooth(1.5, 4, inland)); let wood = smooth(14, 24, inland)
        r = mix(r, mix(trail, forest, smooth(0.5, 3.5, Jungle.open(p))), wood)
        r = mix(r, rocks, wood * smooth(0.6, -0.2, Jungle.stream(p).d)); return min(1, r + 0.5 * smooth(0.35, 0.9, slope))
    }
    /// Bumps for tests and for the stick figures.
    static func bumps(_ p: V2, _ r: Float) -> Float { care(r) * 0.055 * noise(V3(p.x * 2.6, 3.3, p.y * 2.6)) + r * 0.006 * noise(V3(p.x * 6, 7.1, p.y * 6)) }
    /// How much the steps vary. The beach is 1, because the walk was adjusted there.
    static func vary(_ r: Float) -> Float { r < beach ? mix(0.12, 1, r / beach) : mix(1, 3, (r - beach) / (1 - beach)) }
    /// How careful a person is: 0 on the beach or better, 1 on loose rock.
    static func care(_ r: Float) -> Float { max(0, (r - beach) / (1 - beach)) }
}
