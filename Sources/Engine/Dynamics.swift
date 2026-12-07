// Velocity from pressing force (owner, 2026-12-05). The force of a finger in the
// first frame it touches (≈ 15 ms) becomes the note's velocity through a curve, so
// nothing waits: measured soft taps 0–14, hard taps 22–108 on the Magic Trackpad.
import Foundation

/// How force turns into loudness. Exponent of the curve: < 1 = a light touch is
/// already loud, > 1 = loud notes need a firm press.
public enum VelocityCurve: String, CaseIterable, Sendable {
    case sensitive, normal, firm

    var exponent: Double {
        switch self {
        case .sensitive: 0.5
        case .normal: 1
        case .firm: 2
        }
    }
}

public struct Dynamics: Sendable, Equatable {
    public var curve: VelocityCurve
    /// Force of a soft and of a hard tap (from the device profile).
    public var softForce: Double
    public var hardForce: Double
    /// The quietest velocity a touch can give (velocity 1 is inaudible on most synths).
    public static let minimumVelocity = 8.0

    public init(curve: VelocityCurve, softForce: Double, hardForce: Double) {
        self.curve = curve; self.softForce = softForce; self.hardForce = hardForce
    }

    /// Velocity 8 … 127 for a force.
    public func velocity(force: Double) -> UInt8 {
        let span = max(hardForce - softForce, 1e-9)
        let n = min(max((force - softForce) / span, 0), 1)
        let v = Self.minimumVelocity + (127 - Self.minimumVelocity) * Foundation.pow(n, curve.exponent)
        return UInt8(min(127, max(1, v.rounded())))
    }
}
