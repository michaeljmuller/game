import Foundation
import simd
import IslandRules

/// concepts walk            opens the game window
/// concepts walk shots      saves pictures from fixed places, with no window
/// concepts walk movie      records a walk with sound, with no window
/// concepts walk check      tests walking and collisions, with no window
/// concepts walk bench      times a walk along the beach and into the jungle, with no window
func walkMode() {
    if args.count < 2 && args.first == "walk" { print("Loading the island...") }
    let world = beachWorld(groundMeshes: false)
    mark("real-time renderer")
    let r = WalkRenderer(world: world)
    mark("ready")
    let scale = Float(resolution) / 100     // 67 looks close to full resolution and is much faster
    func stand(_ x: Float, _ z: Float, _ yaw: Float, _ pitch: Float) -> Camera { Camera(eye: V3(x, max(r.ground(V2(x, z)), -1.1) + 1.7, z), yaw: yaw, pitch: pitch) }
    switch args.dropFirst().first {
    case "shots":
        r.resize(width, height, scale: scale)
        let t = r.target(width, height)
        let places: [(String, Camera)] = [("start", stand(0, 0, -0.06, 0.055)), ("wreck", stand(-4.5, -20, -0.75, -0.03)), ("trail", stand(15, -62, 0.28, 0.03)), ("arch", stand(33, -112, 0.25, 0.10)), ("sea", stand(-6, -4, -1.2, -0.05)), ("tideline", stand(2.5, -44, 0.25, -0.32)), ("dunes", stand(9, -36, 0.9, -0.10)), ("pools", stand(Jungle.tidePools.x + 5.5, Jungle.tidePools.y + 6, -0.75, -0.30)),
            ("stream", stand(49, -168, -0.7, -0.12)), ("ring", stand(97, -99, 1.0, 0.02)), ("jungle", stand(72, -88, 0.9, 0.06)), ("glade", { let g = Jungle.glade(); return stand(g.x - 5, g.y + 7, 0.6, 0.06) }()), ("vines", stand(29, -97, 0.55, 0.12)), ("mounds", { let g = Jungle.moundSpot ?? V2(0, 0); return stand(g.x - 4.2, g.y + 3.2, 0.93, -0.12) }()), ("shells", Camera(eye: V3(2.15, r.ground(V2(2.15, -3.7)) + 0.55, -3.7), yaw: 0.56, pitch: -0.52)), ("stump", stand(2.2, -14.6, 0.85, -0.25)),
            ("fern", { let f = world.place.filter { world.groups["ferns"]!.contains($0.mesh) }.min { length(V2($0.pos.x, $0.pos.z) - V2(29.8, -108.8)) < length(V2($1.pos.x, $1.pos.z) - V2(29.8, -108.8)) }!; return stand(f.pos.x - 1.1, f.pos.z + 1.1, 0.78, -0.72) }()),
            ("mouth", { var g = V2(0, 0), best: Float = 9e9; for x in stride(from: Float(-60), to: 60, by: 0.5) { for z in stride(from: Float(-228), to: 68, by: 0.5) { let p = V2(x, z), e = abs(Beach.inland(p) - 3.5) + 3 * abs(Jungle.stream(p).d); if e < best { best = e; g = p } } }; print("  creek mouth at \(g)"); return stand(g.x + 2.6, g.y + 2.4, -0.82, -0.42) }()),
            ("spring", { let e = Jungle.atSpring(-5.5, 1.5), l = Jungle.atSpring(3.5, 0) - e; return stand(e.x, e.y, atan2f(l.x, -l.y), -0.06) }()),
            ("rock", { let f = world.place.filter { world.groups["rocks"]!.contains($0.mesh) && $0.scale > 0.1 && $0.scale < 0.6 }.min { length(V2($0.pos.x, $0.pos.z) - V2(29.8, -108.8)) < length(V2($1.pos.x, $1.pos.z) - V2(29.8, -108.8)) }!; return stand(f.pos.x - 1.3, f.pos.z + 1.3, 0.78, -0.70) }()),
            ("log", { let g = Jungle.logSpot ?? V2(0, 0), e = g * 2 - Jungle.logEnd, d = normalize(e - g), c = e + d * 1.3 - V2(-d.y, d.x) * 0.9, l = g + (e - g) * 0.85 - c; return stand(c.x, c.y, atan2f(l.x, -l.y), -0.55) }()),
            ("logside", { let g = Jungle.logSpot ?? V2(0, 0), d = normalize(Jungle.logEnd - g), c = g + V2(-d.y, d.x) * 5, l = g - c; return stand(c.x, c.y, atan2f(l.x, -l.y), -0.22) }())]
            .filter { args.count < 3 || args.dropFirst(2).contains($0.0) }
        for (name, cam) in places {
            for _ in 0..<120 { r.life?.update(1 / 60, player: cam.eye) }
            r.profile = true; r.cut(); for k in 0..<40 { r.life?.update(1 / 60, player: cam.eye); r.draw(cam, time: 20 + Float(k) / 60, into: t) }
            let a = r.stageMs; for k in 0..<20 { r.draw(cam, time: 21 + Float(k) / 60, into: t) }
            print("  " + r.stageMs.map { ($0.key, ($0.value - (a[$0.key] ?? 0)) / 20) }.sorted { $0.0 < $1.0 }.map { String(format: "%@ %.1f", $0.0, $0.1) }.joined(separator: ", ") + "  k triangles \(r.triangles())")
            r.save(t, out.appendingPathComponent("walk-\(name).png")); print(String(format: "  %@: %.1f ms", name, r.timings.suffix(10).reduce(0, +) / 10))
        }
    case "day":
        let t = r.target(1280, 720); r.resize(1280, 720, scale: 1)
        for (name, cam) in [("sea", stand(2, 4, -1.75, 0.12)), ("moon", stand(-60, 10, 2.05, 0.50)), ("beach", stand(0, 6, 3.1, 0.03)), ("wreck", stand(-4.5, -20, -0.75, -0.03)), ("forest", stand(33, -112, 0.25, 0.10))] {
            for h: Float in [6.4, 9, 14.93, 17.4, 17.95, 18.7, 21, 0.5] {
                if args.count > 2 && !args.dropFirst(2).contains(name) { continue }
                r.hour = h; r.cut(); for k in 0..<14 { r.draw(cam, time: 20 + Float(k) / 60, into: t) }; r.save(t, out.appendingPathComponent(String(format: "day-%@-%04.0f.png", name, h * 100)))
            }
        }
    case "clouds":
        // The clouds as the wind moves them, with a day that lasts as long as in the game
        let t = r.target(1280, 720); r.resize(1280, 720, scale: 1); let look = stand(2, 4, -1.75, 0.32), all = stride(from: 0, to: 24.001, by: 1.0 / 30)
        for (k, s) in all.enumerated() {
            r.hour = Day.hour(s); r.moonAge = Day.moon(s); r.cloudClock = s; r.skyAhead = { (Day.hour(max(0, s + $0)), Day.moon(max(0, s + $0))) }; r.draw(look, time: Float(s), into: t)
            if k % 30 == 0 || (150...210).contains(k) && k % 5 == 0 { r.save(t, out.appendingPathComponent(String(format: "clouds-%05.2f.png", s))) }
        }
    case "moons":
        // Close pictures of the moon by age, then the galaxy without a moon, then the station by night and by day
        let t = r.target(1280, 720); r.resize(1280, 720, scale: 1); let sea = stand(-60, 10, 0, 0)
        func shot(_ name: String, _ c: Camera) { r.cut(); for k in 0..<14 { r.draw(c, time: 20 + Float(k) / 60, into: t) }; r.save(t, out.appendingPathComponent("moons-\(name).png")) }
        func toward(_ d: SIMD4<Float>, _ fov: Float) -> Camera { Camera(eye: sea.eye, yaw: atan2f(d.x, -d.z), pitch: asinf(d.y), fov: fov) }
        for (name, age, hour) in [("full", 0.5, 22), ("half", 0.29, 19.6), ("crescent", 0.17, 18.9), ("day", 0.30, 15)] as [(String, Float, Float)] { r.hour = hour; r.moonAge = age; shot(name, toward(Heavens.at(hour, before: hour, moonAge: age).0.moon, 5)) }
        r.moonAge = 0; r.hour = 23; shot("galaxy", Camera(eye: sea.eye, yaw: 0, pitch: 0.55, fov: 80)); shot("galaxybeach", stand(0, 6, 3.1, 0.25)); shot("darkforest", stand(33, -112, 0.25, 0.10))
        r.station = (0.42, 1234); shot("station", toward(Heavens.at(23, before: 23, station: r.station).0.station, 12)); r.hour = 13; shot("stationday", toward(Heavens.at(13, before: 13, station: r.station).0.station, 12))
    case "bench":
        r.resize(width, height, scale: scale)
        let t = r.target(width, height), path: [V2] = [V2(0, 0), V2(-1, -25), V2(8, -48), V2(18, -70), V2(27, -90), V2(36, -118)]
        r.cut(); r.timings = []; r.moonAge = 0       // a night without a moon shows the most stars, so it is the slowest
        let n = 480
        for k in 0..<n {
            let s = Float(k) / Float(n) * Float(path.count - 1), i = min(Int(s), path.count - 2), p = path[i] + (path[i + 1] - path[i]) * (s - Float(i))
            if !args.contains("still") { r.hour = Day.hour(Double(k) / Double(n) * Day.seconds); r.cloudClock = Double(k) / 60; r.skyAhead = { s in (Day.hour((Double(k) + s * 60) / Double(n) * Day.seconds), 0) } }       // one whole day, because the sun always moves in the game
            r.draw(stand(p.x, p.y, 0.28 + 0.5 * sinf(s * 1.3), 0.02), time: Float(k) / 60, into: t)
        }
        let ms = r.timings.dropFirst(20).sorted()
        print(String(format: "  %d x %d at %d%%: average %.1f ms, slowest 1 in 20 %.1f ms, worst %.1f ms (60 fps needs 16.7)", width, height, resolution, ms.reduce(0, +) / Double(ms.count), ms[ms.count * 95 / 100], ms.last!))
    case "cost":
        r.resize(width, height, scale: scale)
        let path: [V2] = [V2(0, 0), V2(-1, -25), V2(8, -48), V2(18, -70), V2(27, -90), V2(36, -118)]
        measureCost(r, world, (0..<16).map { n in let s = Float(n) / 16 * 5, i = Int(s), p = path[i] + (path[i + 1] - path[i]) * (s - Float(i)); return stand(p.x, p.y, 0.28 + 0.5 * sinf(s * 1.3), 0.02) }, only: args.contains("total"), into: r.target(width, height))
    case "check":
        for (n, l) in r.detail { _ = compareDetail(n, l) }
        for n in ["pace"] { let a = Walker.pace(3), b = Walker.pace(6.5); print(String(format: "  %@ %@: %.1f steps a second walking, %.1f running", a < 2.2 && b < 3 ? "ok  " : "FAIL", n, a, b)) }
        // Walks without a window, and pushes against everything solid.
        let w = Walker(world: world, ground: r.ground); var t: Float = 0, worst: Float = 0, low: Float = 9
        while w.leg < 5 && t < 90 { w.autopilot(1 / 60); let y = w.pos.y; w.update(1 / 60); worst = max(worst, abs(w.pos.y - y)); low = min(low, w.pos.y - r.ground(V2(w.pos.x, w.pos.z))); t += 1 / 60 }
        print(String(format: "  %@ trail: leg %d of 5 in %.0f s, largest height change in a frame %.2f m, lowest foot %.3f m", w.leg == 5 ? "ok  " : "FAIL", w.leg, t, worst, low))
        func push(_ name: String, _ target: V2, from: V2, expect: Bool) {
            let w = Walker(world: world, ground: r.ground); w.pos = V3(from.x, r.ground(from), from.y); let d = normalize(target - from); w.yaw = atan2f(d.x, -d.y); w.forward = 1
            var nearest: Float = 99; for _ in 0..<600 { w.update(1 / 60); nearest = min(nearest, length(V2(w.pos.x, w.pos.z) - target)) }
            print(String(format: "  %@ %@: got within %.2f m of its middle", (nearest > 0.35) == expect ? "ok  " : "FAIL", name, nearest))
        }
        for (name, n) in [("palm", "palms"), ("stone post", "stones")] { let p = world.place.first { world.groups[n]!.contains($0.mesh) }!; let c = V2(p.pos.x, p.pos.z); push(name, c, from: c + V2(-3, 2), expect: true) }
        let plane = world.place.first { world.groups["plane"]!.contains($0.mesh) }!; push("seaplane", V2(plane.pos.x, plane.pos.z), from: V2(plane.pos.x + 9, plane.pos.z + 6), expect: true)
        push("open sand", V2(3, -6), from: V2(0, 0), expect: false)
        checkStanding(world, ground: r.ground)
        // Every animal must stay where it belongs, and shy ones must react to you.
        let zoo = Life(ground: r.ground), clock = Date(); var dry = 0, lost = 0
        for k in 0..<3600 { let t = Float(k) / 3600, z = mix(0, -110, t), you = V3(4 - Beach.inland(V2(0, z)), 1.7, z); zoo.update(1 / 60, player: you)
            for a in zoo.all { if a.sort == .fish && (a.pos.y > 0 || r.ground(V2(a.pos.x, a.pos.z)) > -0.05) { dry += 1 }; if !(a.pos.x + a.pos.y + a.pos.z).isFinite || length(a.pos - a.home) > 400 && a.sort != .fish { lost += 1 } } }
        print(String(format: "  %@ animals: %d for one minute, %.2f%% of fish moments out of the water, %d lost, %d startled, %.2f ms a frame", dry < 8000 && lost == 0 && zoo.startled > 5 ? "ok  " : "FAIL", zoo.all.count, 100 * Float(dry) / Float(3600 * 270), lost, zoo.startled, Date().timeIntervalSince(clock) / 3.6))
        print("  \(checkReasons() ? "ok  " : "FAIL") reasons for slow frames")
        if !checkTurning() { print("  FAIL turning") }
        if !checkFooting() { print("  FAIL steps") }
        if !checkPeople(r, world) { print("  FAIL people") }
        if !checkWoods(r, world) { print("  FAIL wood") }
        if !checkSwings(r, world) { print("  FAIL swings") }
        let j = Walker(world: world, ground: r.ground), y0 = j.pos.y; j.jump = true; var top: Float = 0; for _ in 0..<120 { j.update(1 / 60); top = max(top, j.pos.y - y0) }
        print(String(format: "  %@ jump: %.2f m high, landed %@", top > 0.5 && top < 1.2 && j.onGround ? "ok  " : "FAIL", top, j.onGround ? "yes" : "no"))
    case "movie": walkMovie(r, world: world, scale: 1, to: out.appendingPathComponent("walk.mp4"))
    case "animals": portraits(r)
    case "people": peoplePortraits(r)
    case "wood": woodPortraits(r, world)
    case "gif": walkingGif(r)
    case "gait": printGait(r)
    case "replay": replayLog(r)
    case "slow": reportSlow(r)
    case "here": redrawLatest(r)
    case "twigs": r.saveTwigs(out.appendingPathComponent("twigs.png"))
    case "approach": measureApproach(r, views: [("start", stand(0, 0, -0.06, 0.055)), ("dunes", stand(9, -36, 0.9, -0.10)), ("trail", stand(15, -62, 0.28, 0.03)), ("arch", stand(33, -112, 0.25, 0.10)), ("vines", stand(29, -97, 0.55, 0.12)), ("jungle", stand(72, -88, 0.9, 0.06)), ("ring", stand(97, -99, 1.0, 0.02))])
    case "trees": if !measureTrees(r, world) { fail("Trees change brightness with distance") }
    case "creek": if !measureCreek(r) { fail("The stream does not run downstream everywhere") }
    case "shimmer": measureShimmer(r, scale: scale)
    case "sound":
        let s = Ambience(); s.shore = 0.8; s.forest = 0.7; s.step(wet: false)
        let n = 48_000 * 12; var l = [Float](repeating: 0, count: n), rr = l
        l.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { b in s.fill(a.baseAddress!, b.baseAddress!, n) } }
        let peak = max(l.map(abs).max()!, rr.map(abs).max()!), rms = (l.reduce(0) { $0 + $1 * $1 } / Float(n)).squareRoot()
        print(String(format: "  12 seconds of sound: peak %.2f, average level %.3f, bad values %d", peak, rms, l.filter { !$0.isFinite }.count))
    case nil, "play": MainActor.assumeIsolated { runWalkWindow(r, world: world, scale: scale) }
    case let other?: fail("Unknown: walk \(other). Use shots, bench, check, shimmer, animals, people, wood, play, day, moons, gif, gait, replay, slow, here, twigs, movie or sound, or nothing to play.")
    }
}
