// Spike: measure what distinguishes fingertips from a palm / hand edge, so the
// app's palm filter uses measured thresholds instead of guesses.
// The run is split into timed phases; the user does one kind of contact per phase.
import CMultitouch
import Foundation
import Synchronization

struct ShapeSample {
    var phase: Int
    var major: Float, minor: Float, z: Float, density: Float
    var x: Float, y: Float
}

nonisolated(unsafe) var shapePhases = [
    "FINGERTIPS: tap and play with 1–4 fingertips, as when playing",
    "PALM: rest the heel of your hand (palm) on the trackpad, lift, repeat",
    "HAND EDGE: rest the side of your hand (little-finger side), lift, repeat",
    "MIXED: play with fingertips while the heel of the hand rests on the pad",
]
let shapePhaseSeconds = 15.0

nonisolated(unsafe) var shapeMode = false
nonisolated(unsafe) var shapeStart = 0.0
let shapeSamples = Mutex<[ShapeSample]>([])

func currentShapePhase() -> Int {
    min(shapePhases.count - 1, Int((machSeconds() - shapeStart) / shapePhaseSeconds))
}

/// Called from the frame callback (framework thread).
func recordShape(_ touches: UnsafePointer<MTTouch>, _ count: Int) {
    let phase = currentShapePhase()
    var new: [ShapeSample] = []
    for i in 0..<count {
        let t = touches[i]
        guard t.state == 4 else { continue }      // fully touching only
        new.append(ShapeSample(phase: phase, major: t.majorAxis, minor: t.minorAxis,
                               z: t.zTotal, density: t.zDensity,
                               x: t.normalized.position.x, y: t.normalized.position.y))
    }
    shapeSamples.withLock { $0.append(contentsOf: new) }
}

func summarizeShapes() {
    let all = shapeSamples.withLock { $0 }
    out("")
    out("===== SHAPE SUMMARY (p5 / median / p95 / max) =====")
    func stats(_ v: [Float]) -> String {
        let s = v.sorted()
        guard !s.isEmpty else { return "-" }
        func q(_ p: Double) -> Float { s[min(s.count - 1, Int(Double(s.count) * p))] }
        return String(format: "%6.2f %6.2f %6.2f %6.2f", q(0.05), q(0.5), q(0.95), s.last!)
    }
    for (i, name) in shapePhases.enumerated() {
        let p = all.filter { $0.phase == i }
        out("Phase \(i + 1) — \(name.split(separator: ":")[0]) — \(p.count) samples")
        guard !p.isEmpty else { continue }
        out("  majorAxis \(stats(p.map(\.major)))")
        out("  minorAxis \(stats(p.map(\.minor)))")
        out("  zTotal    \(stats(p.map(\.z)))")
        out("  zDensity  \(stats(p.map(\.density)))")
        out("  y         \(stats(p.map(\.y)))")
    }
}
