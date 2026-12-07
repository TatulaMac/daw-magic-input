// Does the device sense pressing force at all? (Owner, 2026-12-06: a trackpad without
// Force Touch, e.g. MacBook Neo, must not offer Sensitivity / Aftertouch, so nobody
// expects velocity from pressing.) Decided from ordinary touches, no setup:
// any force > 0 → present; this many finished touches that never showed any force → absent.
// A Force Touch trackpad shows force within a few frames of every touch (Magic Trackpad:
// light touch median 8), so many all-zero touches in a row mean no sensor.
// GUESS (untested, no such Mac here): a mechanical trackpad reports force 0.
import TouchInput

public struct ForceSensing: Sendable {
    public enum Verdict: Sendable, Equatable { case present, absent }

    /// Finished touches without any force before the verdict is "absent".
    public static let touchesNeeded = 30

    public private(set) var verdict: Verdict?
    private var maxForce: [Int: Double] = [:]
    private var emptyTouches = 0

    public init(verdict: Verdict? = nil) { self.verdict = verdict }

    /// Feeds one frame; returns the verdict when it changes. "Absent" can still turn
    /// into "present" (a sensor that reports late); "present" stays.
    public mutating func process(_ touches: [Touch]) -> Verdict? {
        guard verdict != .present else { return nil }
        if touches.contains(where: { $0.force > 0 }) {
            verdict = .present
            return .present
        }
        let down = Set(touches.filter(\.isDown).map(\.id))
        for id in maxForce.keys where !down.contains(id) {
            maxForce[id] = nil
            emptyTouches += 1
        }
        for id in down where maxForce[id] == nil { maxForce[id] = 0 }
        if verdict == nil, emptyTouches >= Self.touchesNeeded {
            verdict = .absent
            return .absent
        }
        return nil
    }
}
