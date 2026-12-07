// Keeps macOS from starting the screen saver while the trackpad is being played.
// The cursor is hidden and the event tap swallows pointer events, so the system saw
// no input and the screen saver started after its idle time (owner, 2026-12-04:
// 1 minute on an OLED display).
//
// First attempt, IOPMAssertionDeclareUserActivity: the assertion was active, yet the
// screen saver still started (owner test, 2026-12-04) — it does not reset the HID idle
// time the screen saver goes by. What does reset it (measured: HIDIdleTime 14 s → 0.3 s)
// is posting an input event. So we post a "modifier keys changed" event carrying the
// modifier state the keyboard already has: nothing changes for any app.
// Only real touches count: a session left idle still lets the screen saver start.
import CoreGraphics
import Foundation
import Synchronization

final class UserActivity: Sendable {
    /// At most this often (seconds); far below any idle timeout (minimum 1 minute).
    private let interval: TimeInterval = 5
    private let last = Mutex<TimeInterval>(-.infinity)

    /// Call for every frame with fingers on the surface while playing (any thread).
    func touched(at now: TimeInterval) {
        let due = last.withLock { last in
            guard now - last >= interval else { return false }
            last = now
            return true
        }
        guard due, let event = CGEvent(source: CGEventSource(stateID: .hidSystemState)) else { return }
        event.type = .flagsChanged
        event.flags = CGEventSource.flagsState(.hidSystemState)
        event.post(tap: .cghidEventTap)
    }
}
