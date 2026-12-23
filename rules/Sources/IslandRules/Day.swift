import Foundation

/// The time of day. It follows from the clock of the world, so all players see the same sky.
public enum Day {
    /// A whole day and night in seconds. It is short for now, to try it out.
    public static let seconds: Double = 75
    /// The hour at the start of a new game.
    public static let first: Double = 14.93
    /// Night passes faster than day. The sun is up for about 60% of the time.
    static let hurry = 0.35

    /// The hour, from 0 to 24, after so many seconds of play.
    public static func hour(_ clock: Double) -> Float {
        let u = (part(first) + clock / seconds).truncatingRemainder(dividingBy: 1); return Float(hour(part: u))
    }
    static func hour(part u: Double) -> Double { 24 * (u + hurry * sin(2 * .pi * u) / (2 * .pi)) }
    /// The other way around: how much of the day is over at an hour.
    static func part(_ hour: Double) -> Double { var a = 0.0, b = 1.0; for _ in 0..<50 { let m = (a + b) / 2; if self.hour(part: m) < hour { a = m } else { b = m } }; return a }
}
