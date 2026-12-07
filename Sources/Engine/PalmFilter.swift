// Ignores contacts that are a palm or the edge of the hand, not a fingertip.
//
// Thresholds come from the owner's measurement on Magic Trackpad 2024
// (2026-12-04, Spikes/logs/shape-test.log, per-frame samples):
//   fingertips: majorAxis max 9.56, minorAxis max 6.60
//   palm heel:  majorAxis p5 10.36, minorAxis p5 7.64
//   hand edge:  majorAxis median 12.25 (p5 7.74), minorAxis median 7.06
// A contact counts as a palm as soon as either axis crosses its limit, and stays a
// palm until it lifts ("sticky"), so a palm that lands small and then spreads is
// still ignored after it grows; any note it started is released then.
import TouchInput

public struct PalmFilter: Sendable {
    public var maxFingerMajorAxis: Double
    public var maxFingerMinorAxis: Double
    /// Ids currently classified as palm.
    public private(set) var palms: Set<Int> = []

    public init(maxFingerMajorAxis: Double = 10.0, maxFingerMinorAxis: Double = 7.2) {
        self.maxFingerMajorAxis = maxFingerMajorAxis
        self.maxFingerMinorAxis = maxFingerMinorAxis
    }

    public func looksLikePalm(_ t: Touch) -> Bool {
        t.majorAxis >= maxFingerMajorAxis || t.minorAxis >= maxFingerMinorAxis
    }

    /// Returns the frame with palm contacts removed. Remembers palms by id.
    public mutating func filter(_ touches: [Touch]) -> [Touch] {
        let present = Set(touches.filter(\.isDown).map(\.id))
        palms.formIntersection(present)                 // lifted palms are forgotten
        for t in touches where t.isDown && looksLikePalm(t) { palms.insert(t.id) }
        return touches.filter { !palms.contains($0.id) }
    }

    public mutating func reset() { palms.removeAll() }
}
