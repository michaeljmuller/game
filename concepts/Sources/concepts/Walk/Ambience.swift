import AVFoundation
import simd

/// Gentle waves, a soft breeze, birds and footsteps, all made from noise and sine waves as they play.
final class Ambience {
    /// 0 by day and 1 at night. Birds sleep then, and crickets sing.
    var night: Float = 0
    // Set by the game each frame, read by the audio thread.
    var shore: Float = 0, forest: Float = 0, brook: Float = 0, time: Float = 0
    private var stepWanted = 0, stepDone = 0, stepWet = false
    private var seed: UInt32 = 12345, t: Float = 0
    private var low = (Float(0), Float(0)), mid = (Float(0), Float(0)), wind = (Float(0), Float(0)), water = (Float(0), Float(0), Float(0), Float(0)), plop: Float = 0, plopHz: Float = 500, plopAt: Float = 0, stepLow: Float = 0, stepEnv: Float = 0
    private struct Bird { var age: Float = 9, length: Float = 0, f0: Float = 0, f1: Float = 0, wobble: Float = 0, pan: Float = 0, gain: Float = 0, phase: Float = 0, left = 0, gap: Float = 0 }
    private var birds = [Bird](repeating: Bird(), count: 4)
    private var engine: AVAudioEngine?
    /// The M key changes this. It is saved, so the next start is silent too.
    var muted = UserDefaults.standard.bool(forKey: "muted") { didSet { UserDefaults.standard.set(muted, forKey: "muted"); engine?.mainMixerNode.outputVolume = muted || paused ? 0 : 0.8 } }

    /// How near are the water and the trees? Call a few times a second.
    func listen(at p: V2, ground: (V2) -> Float) {
        var near: Float = 90
        for d: Float in [0, 4, 10, 20, 40, 70] where near > 89 { for a in 0..<8 where ground(p + V2(cosf(Float(a) * 0.785), sinf(Float(a) * 0.785)) * d) < 0.1 { near = d; break } }
        shore += (expf(-near / 28) - shore) * 0.2; forest += (smooth(12, 75, near) * 0.8 + 0.2 - forest) * 0.2
        // The stream murmurs, and the spring that feeds it is louder.
        let flow = 0.55 * expf(-max(0, Jungle.stream(p).d) / 7) * smooth(4, 14, near) + 1.0 * expf(-length(p - Jungle.atSpring(3, 0)) / 11); brook += (min(1, flow) - brook) * 0.2
    }
    enum Sound: Int { case punch, chop, creak, crash, take, swish, metal, stone, dull, sand }
    private struct Voice { var kind = Sound.take, age: Float = 9, gain: Float = 0, low: Float = 0, soft: Float = 0, pulse: Float = 0 }
    private var voices = [Voice](repeating: Voice(), count: 8), asked = [Voice](repeating: Voice(), count: 16), askWanted = 0, askDone = 0
    func play(_ s: Sound, away: Float) { asked[askWanted % 16] = Voice(kind: s, age: 0, gain: 1 / (1 + away / 9)); askWanted += 1 }
    /// Silence while the game is paused.
    var paused = false { didSet { engine?.mainMixerNode.outputVolume = muted || paused ? 0 : 0.8 } }
    private func speak(_ v: inout Voice, _ a: Float, _ dt: Float) -> Float {
        let t = v.age, w = t * 6.2832; v.age += dt
        switch v.kind {
        case .punch: v.low += (a - v.low) * 0.09; return (0.42 * sinf(w * (88 + 60 * expf(-t * 60))) * expf(-t * 26) + 1.1 * v.low * expf(-t * 45)) * v.gain
        case .chop: v.low += (a - v.low) * 0.35; return (0.20 * sinf(w * 415) * expf(-t * 34) + 0.13 * sinf(w * 655) * expf(-t * 46) + 0.07 * sinf(w * 1180) * expf(-t * 75) + 0.30 * sinf(w * 120) * expf(-t * 28) + 0.5 * v.low * expf(-t * 110)) * v.gain
        case .creak:       // the last fibers tear, faster and faster
            if t > 2.6 { return 0 }; v.pulse += dt; if v.pulse > 1 / (9 + 34 * t * t / 3) * (0.7 + 0.6 * rnd()) && v.soft <= 0 { v.pulse = 0; v.soft = 0.004 }; v.soft -= dt
            v.low += (a - v.low) * 0.25; return (sinf(v.pulse * 6.2832 * (330 + 90 * t)) * 0.20 + v.low * 0.25) * expf(-v.pulse * 150) * smooth(0, 0.3, t) * smooth(2.6, 2.1, t) * v.gain
        case .crash: v.low += (a - v.low) * 0.05; v.soft += (a - v.soft) * 0.45; return (0.55 * sinf(w * (44 + 30 * expf(-t * 12))) * expf(-t * 6) + 2.2 * v.low * expf(-t * 4.5) + 0.20 * (v.soft - v.low) * expf(-t * 1.9)) * smooth(0, 0.02, t) * v.gain
        case .swish: v.low += (a - v.low) * (0.05 + 0.16 * smooth(0, 0.16, t) * smooth(0.34, 0.16, t)); v.soft += (v.low - v.soft) * 0.03; return 0.85 * (v.low - v.soft) * smooth(0, 0.15, t) * smooth(0.36, 0.17, t) * v.gain
        case .metal: v.low += (a - v.low) * 0.3      // a thin, hollow sheet
            return (0.16 * sinf(w * 212) * expf(-t * 13) + 0.12 * sinf(w * 547) * expf(-t * 10) + 0.09 * sinf(w * 1183) * expf(-t * 12) + 0.06 * sinf(w * 1974) * expf(-t * 17) + 0.04 * sinf(w * 3121) * expf(-t * 26) + 0.4 * v.low * expf(-t * 120)) * v.gain
        case .stone: return (0.13 * sinf(w * 2140) * expf(-t * 55) + 0.09 * sinf(w * 3370) * expf(-t * 70) + 0.05 * sinf(w * 5210) * expf(-t * 95) + 0.22 * sinf(w * 150) * expf(-t * 45) + 0.22 * a * expf(-t * 260)) * v.gain
        case .dull: v.low += (a - v.low) * 0.15; return (0.30 * sinf(w * 168) * expf(-t * 32) + 0.12 * sinf(w * 335) * expf(-t * 48) + 0.8 * v.low * expf(-t * 85)) * v.gain
        case .sand: v.low += (a - v.low) * 0.12; return (0.9 * v.low * expf(-t * 24) + 0.10 * a * expf(-t * 45) + 0.22 * sinf(w * 76) * expf(-t * 34)) * smooth(0, 0.004, t) * v.gain
        case .take: let u = t > 0.09 ? t - 0.09 : t, f: Float = t > 0.09 ? 470 : 340; return (0.13 * sinf(u * 6.2832 * f) * expf(-u * 48) + 0.06 * sinf(u * 6.2832 * f * 1.63) * expf(-u * 70)) * v.gain
        }
    }
    func step(wet: Bool) { stepWet = wet; stepWanted += 1 }
    private func rnd() -> Float { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return Float(seed) / Float(UInt32.max) }

    func fill(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        let dt: Float = 1 / 48_000
        if stepDone != stepWanted { stepDone = stepWanted; stepEnv = 1 }
        while askDone != askWanted { let k = voices.indices.max { voices[$0].age < voices[$1].age }!; voices[k] = asked[askDone % 16]; askDone += 1 }
        for i in 0..<n {
            t += dt; if t > 6283.185 { t -= 6283.185 }
            let a = rnd() * 2 - 1, b = rnd() * 2 - 1
            // Each wave swells, breaks with a hiss and slides back.
            let swell = 0.5 + 0.5 * sinf(t * 0.62), swell2 = 0.5 + 0.5 * sinf(t * 0.41 + 1.7)
            low.0 += (a - low.0) * 0.016; low.1 += (b - low.1) * 0.016; mid.0 += (a - mid.0) * 0.16; mid.1 += (b - mid.1) * 0.16
            let rumble = 0.9 * (0.35 + 0.65 * swell2), hiss = 0.17 * swell * swell * swell + 0.022
            var l = shore * (low.0 * rumble + (mid.0 - low.0) * hiss), r = shore * (low.1 * rumble + (mid.1 - low.1) * hiss)
            let gust = 0.5 + 0.3 * sinf(t * 0.37) + 0.2 * sinf(t * 0.23 + 2)
            let c = 0.02 + 0.03 * gust; wind.0 += (b - wind.0) * c; wind.1 += (a - wind.1) * c
            let w = (0.10 + 0.16 * forest) * gust; l += wind.0 * w; r += wind.1 * w
            if brook > 0.003 {
                // A soft rush, with bubbles that ring briefly at random pitches.
                water.0 += (a - water.0) * 0.30; water.1 += (b - water.1) * 0.30; water.2 += (water.0 - water.2) * 0.07; water.3 += (water.1 - water.3) * 0.07
                if rnd() < 0.00045 { plop = 0.3 + 0.7 * rnd(); plopHz = 380 + 900 * rnd() }
                plop *= 0.9988; plopHz += plopHz * 0.00004; plopAt += plopHz * dt; if plopAt > 1 { plopAt -= 1 }
                let ring = sinf(plopAt * 6.2832) * plop * 0.030, rush = 0.085 + 0.02 * sinf(t * 2.3) * sinf(t * 1.1); l += brook * ((water.0 - water.2) * rush + ring); r += brook * ((water.1 - water.3) * rush + ring * 0.7)
            }
            for k in 0..<birds.count {
                birds[k].age += dt
                if birds[k].age > birds[k].length + birds[k].gap {
                    if birds[k].left > 0 { birds[k].left -= 1; birds[k].age = 0 }
                    else {
                        let base = 2100 + 2600 * rnd()
                        birds[k] = Bird(age: 0, length: 0.05 + 0.14 * rnd(), f0: base, f1: base * (0.72 + 0.65 * rnd()), wobble: rnd() < 0.4 ? 28 : 0, pan: rnd(), gain: 0.012 + 0.035 * rnd() * rnd(), phase: 0, left: 1 + Int(rnd() * 5), gap: 0.05 + 0.12 * rnd())
                        birds[k].age = -(1.5 + 9 * rnd())
                    }
                }
                let q = birds[k]
                if q.age > 0 && q.age < q.length {
                    let u = q.age / q.length, f = q.f0 + (q.f1 - q.f0) * u + 180 * sinf(q.age * q.wobble * 6.283)
                    birds[k].phase += f * dt; if birds[k].phase > 1 { birds[k].phase -= 1 }
                    let e = sinf(u * .pi), s = (sinf(birds[k].phase * 6.2832) + 0.18 * sinf(birds[k].phase * 12.566)) * e * e * q.gain * (0.25 + 0.75 * forest) * (1 - night)
                    l += s * (1 - q.pan * 0.8); r += s * (0.2 + q.pan * 0.8)
                }
            }
            if night > 0.01 {
                // Three crickets, each with its own pitch and pace. A song is three quick pulses and a rest.
                for k in 0..<3 {
                    let f = Float(k), beat = (t * (1.9 + 0.23 * f) + f * 0.37).truncatingRemainder(dividingBy: 1), pulse = beat * 9; if pulse > 3 { continue }
                    let u = pulse - floorf(pulse), s = sinf(t.truncatingRemainder(dividingBy: 1) * 6.2832 * (4100 + 310 * f)) * sinf(u * .pi) * 0.010 * night * (0.35 + 0.65 * forest) * (0.6 + 0.4 * sinf(t * (0.21 + 0.06 * f) + f))
                    l += s * (0.4 + 0.3 * f); r += s * (1.0 - 0.3 * f)
                }
            }
            if stepEnv > 0.001 { stepEnv *= stepWet ? 0.99982 : 0.9996; stepLow += (a - stepLow) * (stepWet ? 0.22 : 0.10); let s = stepLow * stepEnv * (stepWet ? 0.16 : 0.12); l += s; r += s }
            for k in voices.indices where voices[k].age < 4 { let s = speak(&voices[k], a, dt); l += s; r += s }
            L[i] = tanhf(l * 1.5); R[i] = tanhf(r * 1.5)
        }
    }
    func start() {
        let e = AVAudioEngine(), f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let node = AVAudioSourceNode(format: f) { [unowned self] _, _, n, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            fill(b[0].mData!.assumingMemoryBound(to: Float.self), b[1].mData!.assumingMemoryBound(to: Float.self), Int(n)); return noErr
        }
        e.attach(node); e.connect(node, to: e.mainMixerNode, format: f); e.mainMixerNode.outputVolume = muted ? 0 : 0.8
        do { try e.start(); engine = e } catch { print("  no sound: \(error.localizedDescription)") }
    }
}
