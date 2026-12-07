// Recognizes the activation gesture: a static tap with exactly N fingers.
// Pure logic (no hardware, no clock): the caller passes touches and the time.
import Foundation
import TouchInput

public struct TapDetector: Sendable {
    /// Required number of fingers (3...5; 2 is the system right-click).
    public var fingers: Int
    /// Largest allowed movement of any finger, in normalized units (0.04 ≈ 6 mm
    /// across a Magic Trackpad).
    public var maxMovement: Double
    /// Longest allowed time from the first finger down to the last finger up.
    public var maxDuration: TimeInterval

    private var startTime: TimeInterval?
    private var origins: [Int: (x: Double, y: Double)] = [:]
    private var maxSimultaneous = 0
    private var moved = false

    public init(fingers: Int = 5, maxMovement: Double = 0.04, maxDuration: TimeInterval = 0.5) {
        precondition((3...5).contains(fingers), "activation needs 3 to 5 fingers")
        self.fingers = fingers
        self.maxMovement = maxMovement
        self.maxDuration = maxDuration
    }

    /// Feeds one frame. Returns true exactly once, on the frame where a valid
    /// tap ends (all fingers lifted).
    public mutating func process(_ touches: [Touch], at time: TimeInterval) -> Bool {
        let down = touches.filter(\.isDown)
        if down.isEmpty {
            guard let start = startTime else { return false }
            let recognized = maxSimultaneous == fingers && !moved && time - start <= maxDuration
            reset()
            return recognized
        }
        if startTime == nil { startTime = time }
        maxSimultaneous = max(maxSimultaneous, down.count)
        for t in down {
            if let o = origins[t.id] {
                if hypot(t.x - o.x, t.y - o.y) > maxMovement { moved = true }
            } else {
                origins[t.id] = (t.x, t.y)
            }
        }
        return false
    }

    public mutating func reset() {
        startTime = nil
        origins.removeAll()
        maxSimultaneous = 0
        moved = false
    }
}
