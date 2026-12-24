import XCTest
@testable import IslandRules

final class WorldTests: XCTestCase {
    let oak = Tree(at: Point(10, 5), radius: 0.27, height: 15, cut: 0.6), near = Point(10, 6.2)
    func world() -> World { World(place: "island", trees: [oak]) }

    /// Strikes until the tree falls, and returns the number of blows.
    func fell(_ w: inout World, _ tool: Tool) -> Int {
        for n in 1...100 { if w.perform(.strike(oak.spot, tool, from: near)).contains(where: { if case .felled = $0 { return true }; return false }) { return n } }
        return 0
    }
    func testAxeIsMuchFaster() {
        var a = world(), b = world(); let punches = fell(&a, .hands), blows = fell(&b, .axe)
        XCTAssertEqual(punches, 30); XCTAssertEqual(blows, 3)
    }
    func testOnlyTheFirstPunchHurts() {
        var w = world(); XCTAssertTrue(w.perform(.strike(oak.spot, .hands, from: near)).contains(.sore)); XCTAssertFalse(w.perform(.strike(oak.spot, .hands, from: near)).contains(.sore))
    }
    func testReachAndWrongTool() {
        var w = world(); XCTAssertEqual(w.perform(.strike(oak.spot, .axe, from: Point(10, 9))), []); XCTAssertEqual(w.perform(.strike(oak.spot, .shovel, from: near)), [])
    }
    func testFallsAwayBreaksAndRegrows() {
        var w = world(); _ = fell(&w, .axe); XCTAssertLessThan(w.fall(oak.spot)!.toward.y, -0.99)
        XCTAssertEqual(w.perform(.strike(oak.spot, .axe, from: near)), [], "a felled tree cannot be struck")
        XCTAssertEqual(w.advance(oak.fallSeconds - 0.1), []); let e = w.advance(0.2); guard case let .broke(_, ids)? = e.first else { return XCTFail("no logs") }
        XCTAssertEqual(ids.count, 4); XCTAssertEqual(w.growth(oak.spot), 0)
        XCTAssertEqual(w.perform(.pickUp(ids[0], from: Point(40, 40))), []); XCTAssertEqual(w.perform(.pickUp(ids[0], from: near)), [.picked(ids[0], .log)]); XCTAssertEqual(w.perform(.pickUp(ids[0], from: near)), []); XCTAssertEqual(w.count(.log), 1)
        XCTAssertEqual(w.advance(World.stumpSeconds), [.sprouted(oak.spot)]); XCTAssertEqual(w.advance(World.growSeconds), [.regrown(oak.spot)]); XCTAssertEqual(w.growth(oak.spot), 1); XCTAssertNil(w.fall(oak.spot))
        XCTAssertEqual(w.items.count, 3, "logs stay until somebody takes them")
    }
    func testSmallStepsGiveTheSameResult() {
        var a = world(), b = world(); _ = fell(&a, .axe); _ = fell(&b, .axe)
        for _ in 0..<1000 { _ = a.advance(1 / 60) }; _ = b.advance(1000 / 60)
        XCTAssertEqual(a.items, b.items); XCTAssertEqual(a.clock, b.clock, accuracy: 0.05)
    }
    func testSaveAndLoad() throws {
        var w = world(); _ = fell(&w, .axe); _ = w.advance(20); _ = w.perform(.pickUp(1, from: near)); let d = try w.save()
        var n = world(); try n.load(d); XCTAssertEqual(try n.save(), d); XCTAssertEqual(n.count(.log), 1); XCTAssertTrue(n.fall(oak.spot)!.broken)
        var other = World(place: "station", trees: []); XCTAssertThrowsError(try other.load(d))
    }
    func testDay() {
        XCTAssertEqual(Day.hour(0), 14.93, accuracy: 0.01); XCTAssertEqual(Day.hour(Day.seconds), 14.93, accuracy: 0.01)
        let h = (0..<750).map { Day.hour(Double($0) * Day.seconds / 750) }; XCTAssertTrue(h.allSatisfy { $0 >= 0 && $0 <= 24 })
        XCTAssertEqual(Double(h.filter { $0 > 6 && $0 < 18 }.count) / 750, 0.6, accuracy: 0.03)
        for (a, b) in zip(h, h.dropFirst()) { XCTAssertTrue(b > a || a > 23.9, "time never goes back") }
    }
    func testMoonsAndStation() {
        XCTAssertEqual(Day.moon(0), Day.moon(Day.seconds * Day.moonDays), accuracy: 0.001)
        let days = (0..<300).filter { Day.pass(on: $0) != nil }; XCTAssertTrue(zip(days, days.dropFirst()).allSatisfy { $1 - $0 <= 3 })
        let night = days.filter { let h = Day.hour(Day.pass(on: $0)! + Day.stationSeconds / 2); return h < 5 || h > 19 }; XCTAssertGreaterThan(night.count * 3, days.count)
        XCTAssertNil(Day.station(0)); XCTAssertEqual(Double(Day.station(Day.pass(on: 1)! + 13)!.along), 0.5, accuracy: 0.01)
    }
}
