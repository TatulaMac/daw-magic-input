// Spike: what does the trackpad tell us about how hard a finger presses?
// Before building velocity / pressure curves / MPE pressure we measure, per frame,
// every per-touch field (also the "unknown" ones) in four phases, and look for a
// value that follows the force rather than only the contact size.
import CMultitouch
import Foundation
import Synchronization

struct PressureSample {
    var phase: Int
    var id: Int32, state: Int32
    var frameInTouch: Int          // 0 = first frame this contact was seen
    var tap: Int                   // running number of the contact (ids get reused)
    var z: Float, density: Float, major: Float, minor: Float
    var u1: Int32, u2a: Int32, u2b: Int32
    var frame: Int = 0             // running frame number (all fingers of one frame share it)
    var x: Float = 0
    var area: Float { major * minor }
    var u1f: Float { Float(bitPattern: UInt32(bitPattern: u1)) }
}

let pressurePhases = [
    "LIGHT: one finger, touch as LIGHTLY as you can, hold still 1–2 s, lift, repeat",
    "FIRM: one finger, press FIRMLY (a click may happen, that's fine), hold still 1–2 s, lift, repeat",
    "SWELL: keep ONE finger down without moving it; slowly press harder, then softer, again and again",
    "TAPS: tap with one finger, alternating a SOFT tap and a HARD tap (soft, hard, soft, hard …)",
]

nonisolated(unsafe) var pressureMode = false
/// "pressure2": several fingers — is the force value really per finger?
nonisolated(unsafe) var multiFingerMode = false
let multiFingerPhases = [
    "TWO: index + middle finger down and still; press ONLY the INDEX harder and softer, middle stays light",
    "TWO: same two fingers; now press ONLY the MIDDLE finger harder and softer, index stays light",
    "THREE: three fingers down and still; press them one after another (left, middle, right, again …)",
]
let frameCounter = Mutex<Int>(0)
/// The unknown1 field read as a float — the force candidate (see CLAUDE.md).
func force(_ t: MTTouch) -> Float { Float(bitPattern: UInt32(bitPattern: t.unknown1)) }
let pressureSamples = Mutex<[PressureSample]>([])
/// Per finger id: frames seen so far and the contact's running number.
let framesSeen = Mutex<(seen: [Int32: (frames: Int, tap: Int)], next: Int)>(([:], 0))

/// Called from the frame callback (framework thread).
func recordPressure(_ touches: UnsafePointer<MTTouch>, _ count: Int) {
    let phase = currentShapePhase()
    let frame = frameCounter.withLock { $0 += 1; return $0 }
    var new: [PressureSample] = []
    framesSeen.withLock { state in
        var present = Set<Int32>()
        for i in 0..<count {
            let t = touches[i]
            // make touch, touching, break; in the multi-finger test every state (to see all contacts)
            guard multiFingerMode || (3...5).contains(t.state) else { continue }
            present.insert(t.identifier)
            var entry = state.seen[t.identifier] ?? (0, state.next)
            if entry.frames == 0 { state.next += 1 }
            let n = entry.frames
            entry.frames += 1
            state.seen[t.identifier] = entry
            new.append(PressureSample(phase: phase, id: t.identifier, state: t.state, frameInTouch: n, tap: entry.tap,
                                      z: t.zTotal, density: t.zDensity, major: t.majorAxis, minor: t.minorAxis,
                                      u1: t.unknown1, u2a: t.unknown2.0, u2b: t.unknown2.1,
                                      frame: frame, x: t.normalized.position.x))
        }
        for id in state.seen.keys where !present.contains(id) { state.seen[id] = nil }
    }
    pressureSamples.withLock { $0.append(contentsOf: new) }
}

func summarizePressure() {
    let all = pressureSamples.withLock { $0 }
    out("")
    out("===== PRESSURE SUMMARY (p5 / median / p95 / max), state 4 only =====")
    func stats(_ v: [Float]) -> String {
        let s = v.sorted()
        guard !s.isEmpty else { return "-" }
        func q(_ p: Double) -> Float { s[min(s.count - 1, Int(Double(s.count) * p))] }
        return String(format: "%9.3f %9.3f %9.3f %9.3f", q(0.05), q(0.5), q(0.95), s.last!)
    }
    let fields: [(String, (PressureSample) -> Float)] = [
        ("zTotal", { $0.z }), ("zDensity", { $0.density }), ("majorAxis", { $0.major }),
        ("minorAxis", { $0.minor }), ("area", { $0.area }), ("unknown1", { Float($0.u1) }),
        ("unknown1f", { $0.u1f }), ("unknown2a", { Float($0.u2a) }), ("unknown2b", { Float($0.u2b) }),
    ]
    for (i, name) in pressurePhases.enumerated() {
        let p = all.filter { $0.phase == i && $0.state == 4 }
        out("Phase \(i + 1) — \(name.split(separator: ":")[0]) — \(p.count) samples")
        for (f, get) in fields { out("  \(f.padding(toLength: 10, withPad: " ", startingAt: 0)) \(stats(p.map(get)))") }
    }

    // SWELL: a force-like value changes with pressing while the contact size changes less.
    func corr(_ a: [Float], _ b: [Float]) -> Float {
        let n = Float(a.count)
        guard n > 2 else { return .nan }
        let ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var sab: Float = 0, saa: Float = 0, sbb: Float = 0
        for (x, y) in zip(a, b) { sab += (x - ma) * (y - mb); saa += (x - ma) * (x - ma); sbb += (y - mb) * (y - mb) }
        return saa > 0 && sbb > 0 ? sab / (saa * sbb).squareRoot() : .nan
    }
    let swell = all.filter { $0.phase == 2 && $0.state == 4 }
    out("")
    out("SWELL: correlation with contact area and with zTotal (\(swell.count) samples)")
    for (f, get) in fields {
        let v = swell.map(get)
        out(String(format: "  %@ vs area %6.3f   vs zTotal %6.3f", f.padding(toLength: 10, withPad: " ", startingAt: 0),
                   corr(v, swell.map(\.area)), corr(v, swell.map(\.z))))
    }

    // TAPS: how fast the values rise after landing (for velocity at note-on).
    out("")
    out("TAPS: per tap, zTotal / unknown1 in the first 5 frames, peak zTotal, frames")
    let order = Dictionary(grouping: all.filter { $0.phase == 3 }, by: \.tap)
        .sorted { $0.key < $1.key }
        .map { $0.value.sorted { $0.frameInTouch < $1.frameInTouch } }
    for (n, tap) in order.prefix(60).enumerated() {
        let first = tap.prefix(5)
        let z = first.map { String(format: "%.3f", $0.z) }.joined(separator: " ")
        let u = first.map { String($0.u1) }.joined(separator: " ")
        let peak = tap.map(\.z).max() ?? 0
        out(String(format: "  tap %2d  z[%@]  u1[%@]  peak %.3f  frames %d", n + 1, z, u, peak, tap.count))
    }
}

/// Several fingers: force per finger (left → right) every 4th frame, plus correlations.
func summarizeMultiFinger() {
    let all = pressureSamples.withLock { $0 }
    out("")
    out("===== MULTI-FINGER FORCE (unknown1 as float), contacts left → right, every state =====")
    for (i, name) in multiFingerPhases.enumerated() {
        let phase = all.filter { $0.phase == i }
        let byFrame = Dictionary(grouping: phase, by: \.frame).sorted { $0.key < $1.key }
        out("Phase \(i + 1) — \(name)")
        let states = Dictionary(grouping: phase, by: \.state).mapValues(\.count).sorted { $0.key < $1.key }
        out("  samples per state: " + states.map { "s\($0.key)=\($0.value)" }.joined(separator: " "))
        let perFrame = Dictionary(grouping: byFrame.map { $0.value.count }, by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key }
        out("  frames by contact count: " + perFrame.map { "\($0.key)×\($0.value)" }.joined(separator: " "))
        for (n, (_, fingers)) in byFrame.enumerated() where n % 4 == 0 {
            let row = fingers.sorted { $0.x < $1.x }
                .map { String(format: "x=%.2f s%d id%d f=%5.0f z=%.2f", $0.x, $0.state, $0.id, $0.u1f, $0.z) }
                .joined(separator: " | ")
            out("  \(row)")
        }
    }
}
