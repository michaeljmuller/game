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
    /// Days from one full moon to the next, for the large moon and for the small one.
    public static let moonDays: Double = 8, smallMoonDays: Double = 5.3
    /// The age of a moon: 0 is new and invisible, 0.5 is full. The first night of a game has an almost full moon.
    public static func moon(_ clock: Double) -> Float { age(clock, moonDays, 0.44) }
    public static func smallMoon(_ clock: Double) -> Float { age(clock, smallMoonDays, 0.22) }
    private static func age(_ clock: Double, _ days: Double, _ start: Double) -> Float { Float((clock / seconds / days + start).truncatingRemainder(dividingBy: 1)) }

    /// The old station crosses the sky on some days. Nothing announces it.
    public static let stationSeconds: Double = 26
    /// How far it is along its path, from 0 to 1, and a number that decides the path. Nil when it is not in the sky.
    public static func station(_ clock: Double) -> (along: Float, path: UInt32)? {
        let day = Int(floor(clock / seconds))
        for n in [day - 1, day] where n >= 0 {
            guard let start = pass(on: n) else { continue }; let t = (clock - start) / stationSeconds
            if t >= 0 && t < 1 { return (Float(t), dice(n, 3)) }
        }
        return nil
    }
    /// When the station rises, counted like the clock of the world. A day here starts at the hour when the game starts.
    static func pass(on n: Int) -> Double? {
        if n == 1 { return (Double(n) + 0.31) * seconds }
        guard n % 3 == 1 || dice(n, 1) % 5 == 0 else { return nil }
        return (Double(n) + (dice(n, 4) % 2 == 0 ? 0.24 + 0.16 * Double(dice(n, 2) % 100) / 100 : Double(dice(n, 2) % 100) / 100)) * seconds
    }
    private static func dice(_ n: Int, _ k: UInt32) -> UInt32 { var h = UInt32(truncatingIfNeeded: n) &* 0x9E3779B1 ^ (k &* 0x85EBCA77); h ^= h >> 15; h = h &* 0xC2B2AE3D; h ^= h >> 13; h = h &* 0x27D4EB2F; return h ^ (h >> 16) }

    static func hour(part u: Double) -> Double { 24 * (u + hurry * sin(2 * .pi * u) / (2 * .pi)) }
    /// The other way around: how much of the day is over at an hour.
    static func part(_ hour: Double) -> Double { var a = 0.0, b = 1.0; for _ in 0..<50 { let m = (a + b) / 2; if self.hour(part: m) < hour { a = m } else { b = m } }; return a }
}
