import Foundation
import simd

/// A recorded walk of a real person, read from a BVH file. docs/third-party.md says where the files come from.
/// No Apple-only code.
struct Recording {
    let name: String, dt: Float
    /// Every moment, turned so that the person walks along +x and starts at 0.
    private(set) var figures: [Figure] = []

    private struct Joint { let name: String, parent: Int, offset: V3, first: Int, turns: [Character], moves: Bool }

    init?(_ url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        name = url.deletingPathExtension().lastPathComponent
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var joints: [Joint] = [], open: [Int] = [], k = 0, channels = 0, title = "", at = V3.zero, step: Float = 1 / 120, count = 0
        func number(_ i: Int) -> Float { i < words.count ? Float(words[i]) ?? 0 : 0 }
        read: while k < words.count {
            switch words[k] {
            case "ROOT", "JOINT": title = words[min(k + 1, words.count - 1)]; k += 2
            case "End": title = "end of " + (open.last.map { joints[$0].name } ?? ""); k += 2
            case "{": k += 1
            case "OFFSET":
                at = V3(number(k + 1), number(k + 2), number(k + 3)); k += 4; var turns: [Character] = [], moves = false; let first = channels
                if k < words.count, words[k] == "CHANNELS" { let n = Int(number(k + 1)); for c in words[(k + 2)..<min(k + 2 + n, words.count)] { if c.hasSuffix("rotation") { turns.append(c.first!) } else { moves = true } }; channels += n; k += 2 + n }
                joints.append(Joint(name: title, parent: open.last ?? -1, offset: at, first: first, turns: turns, moves: moves)); open.append(joints.count - 1)
            case "}": open.removeLast(); k += 1
            case "MOTION": count = Int(number(k + 2)); step = number(k + 5); k += 6; break read
            default: k += 1
            }
        }
        dt = step; guard channels > 0, count > 60, words.count >= k + count * channels else { return nil }
        var index: [String: Int] = [:]; for (i, j) in joints.enumerated() { index[j.name] = i }
        let need = ["Hips", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase", "Spine", "Neck", "Neck1", "Head", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm", "LeftHand", "RightHand", "LeftHandIndex1", "RightHandIndex1"]
        guard need.allSatisfy({ index[$0] != nil }) else { return nil }
        // One unit of these recordings is 1/0.45 inch. The files face +z with the left side at +x.
        let unit: Float = 0.0254 / 0.45; var raw: [Figure] = []
        // The first moment is a pose with the arms out that was added later, so it is left out.
        for n in 1..<count {
            var pos = [V3](repeating: .zero, count: joints.count), rot = [simd_float3x3](repeating: matrix_identity_float3x3, count: joints.count); let row = k + n * channels
            for (i, j) in joints.enumerated() {
                var c = row + j.first, R = matrix_identity_float3x3, o = j.offset; if j.moves { o += V3(number(c), number(c + 1), number(c + 2)); c += 3 }
                for t in j.turns { let a = number(c) * .pi / 180; c += 1; R = R * simd_float3x3(simd_quatf(angle: a, axis: t == "X" ? V3(1, 0, 0) : t == "Y" ? V3(0, 1, 0) : V3(0, 0, 1))) }
                if j.parent < 0 { pos[i] = o; rot[i] = R } else { pos[i] = pos[j.parent] + rot[j.parent] * o; rot[i] = rot[j.parent] * R }
            }
            func p(_ s: String) -> V3 { let q = pos[index[s]!] * unit; return V3(q.z, q.y, -q.x) }
            var f = Figure(); let ahead = rot[index["Head"]!] * V3(0, 0, 0.12); f.hip = [p("RightUpLeg"), p("LeftUpLeg")]; f.hips = (f.hip[0] + f.hip[1]) / 2; f.waist = p("Spine"); f.neck = p("Neck1"); f.head = p("end of Head"); f.nose = f.head + V3(ahead.z, ahead.y, -ahead.x)
            f.knee = [p("RightLeg"), p("LeftLeg")]; f.ankle = [p("RightFoot"), p("LeftFoot")]; f.ball = [p("RightToeBase"), p("LeftToeBase")]; f.toe = [p("end of RightToeBase"), p("end of LeftToeBase")]
            f.shoulder = [p("RightArm"), p("LeftArm")]; f.elbow = [p("RightForeArm"), p("LeftForeArm")]; f.wrist = [p("RightHand"), p("LeftHand")]; f.hand = [p("end of RightHandIndex1"), p("end of LeftHandIndex1")]
            raw.append(f)
        }
        // No heel was recorded. When the foot is flat, the heel is as low as the ball of the foot, a little behind the ankle.
        for i in 0..<2 {
            func pitch(_ f: Figure) -> Float { let d = f.ball[i] - f.ankle[i]; return atan2f(d.y, length(V2(d.x, d.z))) }
            let flat = raw.sorted { $0.ankle[i].y < $1.ankle[i].y }.prefix(raw.count / 4).map(pitch).sorted(), rest = flat[flat.count / 2]
            for n in raw.indices {
                let f = raw[n], d = f.ball[i] - f.ankle[i], ahead = normalize(V3(d.x, 0, d.z)), turn = pitch(f) - rest, back: Float = -0.055, down = length(d) * sinf(rest)
                raw[n].heel[i] = f.ankle[i] + ahead * (back * cosf(turn) - down * sinf(turn)) + V3(0, back * sinf(turn) + down * cosf(turn), 0)
            }
        }
        let a = raw.first!.hips, way = raw.last!.hips - a, yaw = atan2f(way.z, way.x), c = cosf(yaw), s = sinf(yaw), floor = raw.flatMap { [$0.ball[0].y, $0.ball[1].y] }.min()!
        figures = raw.map { $0.map { let q = $0 - a; return V3(q.x * c + q.z * s, $0.y - floor, -q.x * s + q.z * c) } }
    }
    /// Every recording in a folder, in order of name.
    static func all(in folder: URL) -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "bvh" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { Recording($0) }
    }
}
