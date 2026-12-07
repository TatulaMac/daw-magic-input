// Connects touch frames to tap detection (while inactive) or to the Engine + MIDI
// (while active). Frames arrive on MultitouchSupport's thread; state is behind a lock.
import Activation
import Engine
import Foundation
import LayoutModel
import MidiOut
import Synchronization
import TouchInput

/// What the overlay window draws: the layout, fingers currently down, sounding
/// cells and the last value of every controller.
struct PlaySnapshot: Sendable {
    var layout = Layout.empty
    var touches: [Touch] = []
    var litCells: Set<CellRef> = []
    var controlValues: [ControlKey: UInt8] = [:]
    /// During a calibration run: which step, how far (the overlay shows the instruction).
    var calibration: CalibrationProgress?
}

final class PlayController: Sendable {
    enum Mode: Sendable {
        case inactive
        /// Just activated: ignore touches until every finger has lifted, so the
        /// fingers of the activation tap never play notes.
        case waitingForLift
        case active
        /// A calibration run: frames go to the recorder, nothing plays.
        case calibrating
    }

    private struct State {
        var mode = Mode.inactive
        var detector = TapDetector(fingers: 5)
        var engine: Engine
        var palmFilter = PalmFilter()
        var recorder: CalibrationRecorder?
        var forceSensing = ForceSensing()
    }

    /// Whether palm / hand-edge contacts are ignored while playing. Off since the
    /// owner's test (2026-12-04): a thumb lying flat is as large as a palm, was ignored,
    /// and that really got in the way of playing. Now playing takes every contact, like
    /// the activation tap. The filter (Engine/PalmFilter, tested) stays for a later,
    /// better-tuned version (e.g. only in the bottom band where palms land).
    static let ignoresPalms = false

    private let state: Mutex<State>
    /// Only this device plays and activates (nil = none: the chosen device isn't connected).
    private let activeDevice = Mutex<UInt64?>(nil)

    /// `knownForce`: what is already known about the device's force sensor (saved), so
    /// detection only runs where it is still open.
    func setActiveDevice(_ id: UInt64?, knownForce: ForceSensing.Verdict?) {
        activeDevice.withLock { $0 = id }
        state.withLock { $0.forceSensing = ForceSensing(verdict: knownForce) }
    }

    /// Edge reserve of the device in use (from its profile).
    func setReach(_ reach: ZoneFrame) { state.withLock { $0.engine.reach = reach } }
    /// Velocity from force (nil = the layout's fixed velocity).
    func setDynamics(_ dynamics: Dynamics?) { state.withLock { $0.engine.dynamics = dynamics } }
    /// Aftertouch from force (nil = off). Changing it releases nothing; pressure restarts.
    func setAftertouch(_ aftertouch: Aftertouch?) { state.withLock { $0.engine.aftertouch = aftertouch } }
    /// Force → pressure range for MPE layouts (nil = the device senses no force).
    /// MPE on/off for every layout.
    func setMPE(_ on: Bool) { midi?.send(state.withLock { $0.engine.setMPE(on) }) }
    func setMPEPressure(_ pressure: Aftertouch?) { state.withLock { $0.engine.mpePressure = pressure } }
    private let latest = Mutex(PlaySnapshot())

    /// The layout in use.
    var layout: Layout { state.withLock { $0.engine.layout } }

    /// Latest frame for the UI (read on the main thread, ~60 times a second).
    func snapshot() -> PlaySnapshot { latest.withLock { $0 } }

    private let midi: MidiOutput?
    private let activity = UserActivity()
    /// Called (on the touch thread) when the activation tap is recognized.
    private let onActivationTap: @Sendable () -> Void
    /// Called (touch thread) when force detection decides for the device: (device, senses force).
    private let onForceVerdict: @Sendable (UInt64, Bool) -> Void
    /// Called (touch thread) when a calibration run has collected everything.
    private let onCalibrationDone: @Sendable (CalibrationSamples) -> Void

    init(layout: Layout, midi: MidiOutput?, onActivationTap: @escaping @Sendable () -> Void,
         onForceVerdict: @escaping @Sendable (UInt64, Bool) -> Void,
         onCalibrationDone: @escaping @Sendable (CalibrationSamples) -> Void) {
        state = Mutex(State(engine: Engine(layout: layout)))
        self.midi = midi
        self.onActivationTap = onActivationTap
        self.onForceVerdict = onForceVerdict
        self.onCalibrationDone = onCalibrationDone
    }

    /// Starts a calibration run (the input blocker is already on).
    func startCalibration() {
        state.withLock { s in
            _ = s.engine.releaseAll()
            s.recorder = CalibrationRecorder()
            s.mode = .calibrating
        }
        latest.withLock { $0 = PlaySnapshot(calibration: CalibrationRecorder().progress) }
    }

    /// Ends a run (finished or cancelled).
    func stopCalibration() {
        state.withLock { s in
            s.recorder = nil
            s.mode = .inactive
            s.detector.reset()
        }
        latest.withLock { $0 = PlaySnapshot() }
    }

    func handle(_ device: TouchDevice, _ touches: [Touch]) {
        guard activeDevice.withLock({ $0 == device.id }) else { return }
        let now = ProcessInfo.processInfo.systemUptime   // host clock; device timestamps are unusable (M0)
        var events: [MidiEvent] = []
        var tapped = false
        var snap = PlaySnapshot()
        var fingers: [Touch] = []
        var playing = false
        var verdict: ForceSensing.Verdict?
        var calibrated: CalibrationSamples?
        var progress: CalibrationProgress?
        state.withLock { s in
            verdict = s.forceSensing.process(touches)
            playing = s.mode != .inactive
            // The filter runs in every mode so its per-contact memory stays consistent.
            fingers = Self.ignoresPalms ? s.palmFilter.filter(touches) : touches
            switch s.mode {
            case .inactive:
                // The activation tap uses ALL contacts, not the palm-filtered ones:
                // a thumb lying flat (natural hand position, like on a mouse) is as
                // large as a palm and was filtered out, so 5 fingers were rarely
                // recognized (owner, 2026-12-04). A resting palm cannot fake the tap:
                // it needs exactly 5 contacts landing and lifting within 0.5 s.
                tapped = s.detector.process(touches, at: now)
            case .waitingForLift:
                if !fingers.contains(where: \.isDown) { s.mode = .active }
            case .active:
                events = s.engine.process(fingers)
            case .calibrating:
                playing = true   // input is blocked: keep the screen saver away too
                if var r = s.recorder {
                    if r.process(touches, at: now) { calibrated = r.samples }
                    progress = r.progress
                    s.recorder = r
                }
            }
            snap.layout = s.engine.layout
            snap.litCells = s.engine.litCells
            snap.controlValues = s.engine.controlValues
        }
        if !events.isEmpty { midi?.send(events) }   // MIDI first: lowest latency
        let down = fingers.filter(\.isDown)
        if playing && !touches.isEmpty { activity.touched(at: now) }   // no screen saver while playing
        snap.touches = down
        if progress != nil || calibrated != nil {
            snap.layout = .empty
            snap.litCells = []
            snap.calibration = progress
        }
        latest.withLock { $0 = snap }
        if tapped { onActivationTap() }
        if let verdict { onForceVerdict(device.id, verdict == .present) }
        if let calibrated {
            state.withLock { $0.recorder = nil }
            onCalibrationDone(calibrated)
        }
    }

    func activate() {
        state.withLock { s in
            _ = s.engine.releaseAll()   // nothing should sound here; just start clean
            s.mode = .waitingForLift
        }
    }

    /// Stops playing and silences every note.
    func deactivate() {
        let events = state.withLock { s in
            s.mode = .inactive
            s.detector.reset()
            return s.engine.releaseAll()
        }
        midi?.send(events)
        midi?.allNotesOff()
        latest.withLock { $0 = PlaySnapshot() }
    }

    /// Switches the layout (also while playing): sounding notes are released first.
    func setLayout(_ layout: Layout) {
        let events = state.withLock { $0.engine.setLayout(layout) }
        midi?.send(events)
        // Show the new layout at once, not only with the next touch frame (owner,
        // 2026-12-04: after Control+digit the window changed only on the next touch).
        latest.withLock { snap in
            snap.layout = layout
            snap.litCells = []
        }
    }
}
