// Calibration (owner, 2026-12-06): the same measurements as the Terminal spikes, as a
// short guided run inside the app, so anyone can tune the app to their own device and
// hand. Pure logic here (recording + evaluation, tested); the app shows the steps.
//
// Steps: soft taps and hard taps (first-frame force → velocity range), a resting finger
// and firm presses (→ aftertouch range). Force only: the edge reach stays in the device
// profile (owner, 2026-12-06: an edge stroke was removed — the trackpad reports touches up
// to the very edge (two runs: 0 … 1), but while playing a slider the finger stops at the
// rim earlier, so the measured value made the end values hard to reach). A device without
// force ends the run after the soft taps. Evaluation uses plain statistics (percentiles,
// medians) and checks that the user followed the instructions.
import Foundation
import TouchInput

public enum CalibrationStep: String, Codable, Sendable, CaseIterable {
    /// In run order. Hard taps come last (owner, 2026-12-06): after them people kept
    /// hitting hard into the resting-finger step before reading the new instruction.
    case softTaps, resting, pressing, hardTaps

    /// How many taps / holds / presses the step collects.
    public var target: Int {
        switch self {
        case .softTaps, .hardTaps: 12
        case .resting, .pressing: 3
        }
    }
}

/// Raw measurements of one run; saved with the result so they can be checked later.
public struct CalibrationSamples: Codable, Sendable, Equatable {
    /// Force in the first frame of each soft / hard tap.
    public var softTaps: [Double] = []
    public var hardTaps: [Double] = []
    /// Median force of a finger lying still (one value per hold).
    public var resting: [Double] = []
    /// Highest force of each firm press.
    public var pressing: [Double] = []
    /// True when the soft taps showed no force at all: the run ended there.
    public var forceAbsent = false
    public init() {}
}

/// What the overlay shows during a run.
public struct CalibrationProgress: Sendable, Equatable {
    public var step: CalibrationStep
    /// 1-based position of the step in this run, and how many steps the run has.
    public var stepNumber: Int
    public var stepCount: Int
    public var done: Int
    /// Waiting for every finger to lift before the step can start.
    public var waitingForLift: Bool
    /// The pause before the step: counting starts at this time (host clock); nil = counting.
    public var startsAt: Double?

    public init(step: CalibrationStep, stepNumber: Int, stepCount: Int, done: Int, waitingForLift: Bool,
                startsAt: Double? = nil) {
        self.step = step; self.stepNumber = stepNumber; self.stepCount = stepCount
        self.done = done; self.waitingForLift = waitingForLift; self.startsAt = startsAt
    }
}

public struct CalibrationRecorder: Sendable {
    public private(set) var samples = CalibrationSamples()
    private var steps = CalibrationStep.allCases
    private var index = 0
    private var done = 0
    private var waitingForLift = true
    /// All fingers were up since the last step ended (or since the start).
    private var liftSeen = false
    /// Between steps: counting starts no earlier than this (a moment to read the new step).
    private var resumeAt = 0.0
    public static let pauseBetweenSteps = 1.5
    /// Per finger: landing time, first-frame force, highest force, forces while resting.
    private struct Contact { var start: Double; var first: Double; var peak: Double; var rest: [Double]; var counted: Bool }
    private var contacts: [Int: Contact] = [:]
    private var tapPeaks: [Double] = []

    public init() {}

    public var isFinished: Bool { index >= steps.count }

    public var progress: CalibrationProgress? {
        guard !isFinished else { return nil }
        return CalibrationProgress(step: steps[index], stepNumber: index + 1, stepCount: steps.count,
                                   done: done, waitingForLift: waitingForLift && !liftSeen,
                                   startsAt: waitingForLift && liftSeen ? resumeAt : nil)
    }

    /// Feeds one frame (`time` in seconds, host clock). Returns true when the run has finished.
    public mutating func process(_ touches: [Touch], at time: Double) -> Bool {
        guard !isFinished else { return true }
        let down = touches.filter(\.isDown)
        if waitingForLift {
            // Fingers must have been up once; then the step starts after the pause, also on
            // a frame with a finger already down again. (Before, it waited for an empty frame
            // after the pause — but the device stops sending frames soon after the last finger
            // lifts, so a finger laid down early waited forever: owner, 2026-12-06.)
            if down.isEmpty { liftSeen = true }
            guard liftSeen, time >= resumeAt else { return false }
            waitingForLift = false
            contacts = [:]
        }
        let step = steps[index]
        var lifted: [Contact] = []
        for id in contacts.keys where !down.contains(where: { $0.id == id }) {
            lifted.append(contacts.removeValue(forKey: id)!)
        }
        for t in down {
            if var c = contacts[t.id] {
                c.peak = max(c.peak, t.force)
                let age = time - c.start
                if step == .resting, !c.counted {
                    if age >= 0.5 { c.rest.append(t.force) }
                    if age >= 1.5 {
                        c.counted = true
                        samples.resting.append(Self.median(c.rest))
                        done += 1
                    }
                }
                contacts[t.id] = c
            } else {
                contacts[t.id] = Contact(start: time, first: t.force, peak: t.force, rest: [], counted: false)
                switch step {
                case .softTaps: samples.softTaps.append(t.force); done += 1
                case .hardTaps: samples.hardTaps.append(t.force); done += 1
                default: break
                }
            }
        }
        for c in lifted {
            if step == .softTaps { tapPeaks.append(c.peak) }
            if step == .pressing, time - c.start >= 0.3 {
                samples.pressing.append(c.peak)
                done += 1
            }
        }
        // A step ends when its target is reached and every finger has lifted.
        guard done >= step.target, down.isEmpty else { return false }
        if step == .softTaps, tapPeaks.allSatisfy({ $0 <= 0 }) {
            // Not a single soft tap showed any force, not even later in the touch:
            // the device has no force sensor. Nothing more to measure.
            samples.forceAbsent = true
            index = steps.count
        } else {
            index += 1
        }
        done = 0
        contacts = [:]
        waitingForLift = true
        liftSeen = true            // a step only ends with every finger up
        resumeAt = time + Self.pauseBetweenSteps
        return isFinished
    }

    static func median(_ v: [Double]) -> Double { percentile(v, 0.5) }

    static func percentile(_ v: [Double], _ p: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        let pos = p * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }
}

/// Why a run gave no usable result (nothing is saved then).
public enum CalibrationProblem: String, Error, Sendable {
    /// Soft and hard taps pressed about the same.
    case tapsTooSimilar
    /// The firm presses were hardly firmer than the resting finger.
    case pressTooWeak
    /// The device senses no force: nothing to calibrate.
    case noForce
}

public enum Calibration {
    /// Turns a run into device-profile values, or says what went wrong.
    /// Velocity: `soft` = the softest soft taps (10th percentile), `hard` = a typical hard tap
    /// (median), so the user's own soft…hard range spans velocity 8…127. (The 90th percentile
    /// was too high: hard taps vary a lot — owner's run 32…497 — and only the very hardest
    /// would have reached 127.)
    /// Aftertouch: starts above a resting finger (90th percentile × 1.25), full at 80 % of a
    /// typical firm press, so 127 is reachable without straining.
    public static func evaluate(_ s: CalibrationSamples) -> Result<DeviceProfile.ForceRange, CalibrationProblem> {
        guard !s.forceAbsent, !s.softTaps.isEmpty else { return .failure(.noForce) }
        let p = CalibrationRecorder.percentile
        let softMedian = p(s.softTaps, 0.5), hardMedian = p(s.hardTaps, 0.5)
        guard hardMedian >= 2 * softMedian, hardMedian >= softMedian + 2 else { return .failure(.tapsTooSimilar) }
        let soft = p(s.softTaps, 0.1), hard = hardMedian
        let start = max(p(s.resting, 0.9) * 1.25, 1)
        let full = 0.8 * p(s.pressing, 0.5)
        guard full >= 2 * start, full >= start + 5 else { return .failure(.pressTooWeak) }
        return .success(.init(soft: round1(soft), hard: round1(hard), pressureStart: round1(start), pressureFull: round1(full)))
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
}
