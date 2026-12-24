import Foundation
import simd

/// Writes PunchCurve.swift: the average straight punch in the recordings of boxing. Punches with the left arm are mirrored.
/// Each person counts the same, however often that person punches.
func fitPunches(_ recordings: [Recording]) {
    let before = 18, after = 27; typealias Moment = (shoulder: V3, elbow: V3, wrist: V3)
    var people: [[Moment]] = []
    for r in recordings {
        let step = max(1, Int((1 / 60 / r.dt).rounded())), F = stride(from: 0, to: r.figures.count, by: step).map { r.figures[$0] }; var found: [[Moment]] = []
        for i in 0..<2 {
            let full = simd_length(F[0].shoulder[i] - F[0].elbow[i]) + simd_length(F[0].elbow[i] - F[0].wrist[i]), size = 0.62 / full        // every arm is 62 cm long from the shoulder to the wrist
            let reach = F.map { simd_length($0.shoulder[i] - $0.wrist[i]) / full }
            for k in 40..<max(41, F.count - 40) where k + 40 < F.count {
                // The arm was bent a moment before, is almost straight now, and points ahead.
                let d = F[k].wrist[i] - F[k].shoulder[i], flat = simd_length(V2(d.x, d.z))
                if reach[k] < 0.88 || reach[k] < reach[(k - 15)...(k + 15)].max()! || reach[(k - 24)..<k].min()! > 0.62 || abs(d.y) > 0.45 * flat { continue }
                let ahead = V3(d.x, 0, d.z) / flat, right = V3(-ahead.z, 0, ahead.x) * (i == 0 ? 1 : -1); var head = V3.zero; for q in (k - 18)...k { head += F[q].neck / 19 }
                func at(_ p: V3) -> V3 { let e = (p - head) * size; return V3(dot(e, right), e.y, dot(e, ahead)) }
                found.append((k - before...k + after).map { (at(F[$0].shoulder[i]), at(F[$0].elbow[i]), at(F[$0].wrist[i])) })
            }
        }
        print("  \(r.name): \(found.count) punches"); if found.isEmpty { continue }
        func middle(_ g: ([Moment]) -> V3) -> V3 { let v = found.map(g); func m(_ a: Int) -> Float { let s = v.map { $0[a] }.sorted(); return s[s.count / 2] }; return V3(m(0), m(1), m(2)) }
        people.append((0...before + after).map { n in (middle { $0[n].shoulder }, middle { $0[n].elbow }, middle { $0[n].wrist }) })
    }
    if people.isEmpty { fail("No punches found.") }
    let rows = (0...before + after).map { n -> [V3] in let c = Float(people.count); return [people.reduce(V3()) { $0 + $1[n].shoulder } / c, people.reduce(V3()) { $0 + $1[n].elbow } / c, people.reduce(V3()) { $0 + $1[n].wrist } / c] }
    var text = "// Written by: concepts figure punches. Do not edit.\n// The average punch of \(people.count) people, from the Carnegie Mellon motion capture database. See docs/third-party.md.\n// Shoulder, elbow and wrist, each as right, up and forward of the neck in millimetres, 60 times a second. The arm is\n// longest at the moment number \(before), counted from 0.\n\nenum PunchCurve {\n    static let hit = \(before)\n    static let moments: [[Float]] = [\n"
    for r in rows { text += "        [" + r.flatMap { [$0.x, $0.y, $0.z] }.map { String(format: "%.0f", $0 * 1000) }.joined(separator: ", ") + "],\n" }
    let file = URL(fileURLWithPath: "Sources/concepts/Figure/PunchCurve.swift"); do { try (text + "    ]\n}\n").write(to: file, atomically: true, encoding: .utf8) } catch { fail("Could not write \(file.path).") }
    print("  wrote \(file.path)")
}
