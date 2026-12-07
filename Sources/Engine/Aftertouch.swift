// Aftertouch (owner, 2026-12-05): how hard a held note is pressed, while it sounds.
// The force of every finger that holds a note is mapped to 0 … 127 between `start`
// (a finger simply resting) and `full` (a firm press). Measured on the Magic Trackpad
// (one run): a light touch ≈ 8, a firm press ≈ 655 (max ≈ 990).
import Foundation

public enum AftertouchMode: String, CaseIterable, Sendable {
    /// Channel pressure (0xD0): one value per channel, the firmest held note wins.
    /// Understood by most synths.
    case channel
    /// Polyphonic key pressure (0xA0): every note its own value. Fewer synths use it.
    case polyphonic
}

public struct Aftertouch: Sendable, Equatable {
    public var mode: AftertouchMode
    /// Force at which pressure starts (below = 0) and at which it reaches 127.
    public var start: Double
    public var full: Double

    public init(mode: AftertouchMode, start: Double, full: Double) {
        self.mode = mode; self.start = start; self.full = full
    }

    /// Pressure 0 … 127 for a force (linear).
    public func value(force: Double) -> UInt8 {
        let span = max(full - start, 1e-9)
        let n = min(max((force - start) / span, 0), 1)
        return UInt8((n * 127).rounded())
    }
}
