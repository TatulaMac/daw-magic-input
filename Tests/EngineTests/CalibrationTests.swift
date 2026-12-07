import Engine
import Testing
import TouchInput

@Suite struct ForceSensingTests {
    @Test func forceMeansPresent() {
        var f = ForceSensing()
        #expect(f.process([Touch(id: 1, x: 0.5, y: 0.5, force: 0)]) == nil)
        #expect(f.process([Touch(id: 1, x: 0.5, y: 0.5, force: 3)]) == .present)
        #expect(f.process([Touch(id: 1, x: 0.5, y: 0.5, force: 3)]) == nil)   // only on change
    }

    @Test func manyTouchesWithoutForceMeanAbsent() {
        var f = ForceSensing()
        var verdicts: [ForceSensing.Verdict] = []
        for n in 0..<ForceSensing.touchesNeeded {
            if let v = f.process([Touch(id: n, x: 0.5, y: 0.5)]) { verdicts.append(v) }
            if let v = f.process([]) { verdicts.append(v) }
        }
        #expect(verdicts == [.absent])
        // A late force still corrects it.
        #expect(f.process([Touch(id: 99, x: 0.5, y: 0.5, force: 1)]) == .present)
    }
}

@Suite struct CalibrationTests {
    /// Taps `forces` one after another (each: one frame down, one frame up).
    private func tap(_ r: inout CalibrationRecorder, _ forces: [Double], time: inout Double) {
        for (i, f) in forces.enumerated() {
            _ = r.process([Touch(id: 100 + i, x: 0.5, y: 0.5, force: f)], at: time); time += 0.015
            _ = r.process([], at: time); time += 0.2
        }
    }

    private func hold(_ r: inout CalibrationRecorder, id: Int, force: Double, seconds: Double, time: inout Double) {
        let end = time + seconds
        while time < end {
            _ = r.process([Touch(id: id, x: 0.5, y: 0.5, force: force)], at: time); time += 0.015
        }
        _ = r.process([], at: time); time += 0.2
    }

    /// The pause between steps: no finger for a while.
    private func pause(_ r: inout CalibrationRecorder, time: inout Double) {
        #expect(r.progress?.startsAt != nil)
        time += CalibrationRecorder.pauseBetweenSteps
        _ = r.process([], at: time)
        #expect(r.progress?.startsAt == nil)
    }

    @Test func fullRunGivesProfileValues() throws {
        var r = CalibrationRecorder()
        var time = 0.0
        _ = r.process([], at: time)                                  // no finger: starts counting
        tap(&r, Array(repeating: 6, count: 12), time: &time)
        #expect(r.progress?.step == .resting)
        pause(&r, time: &time)
        for n in 0..<3 { hold(&r, id: 200 + n, force: 10, seconds: 1.6, time: &time) }
        #expect(r.progress?.step == .pressing)
        pause(&r, time: &time)
        for n in 0..<3 { hold(&r, id: 300 + n, force: 600, seconds: 0.5, time: &time) }
        #expect(r.progress?.step == .hardTaps)
        pause(&r, time: &time)
        tap(&r, Array(repeating: 80, count: 11), time: &time)
        _ = r.process([Touch(id: 999, x: 0.5, y: 0.5, force: 80)], at: time); time += 0.015
        let finished = r.process([], at: time)
        #expect(finished)
        let force = try Calibration.evaluate(r.samples).get()
        #expect(force == DeviceProfile.ForceRange(soft: 6, hard: 80, pressureStart: 12.5, pressureFull: 480))
    }

    @Test func noForceEndsAfterSoftTaps() {
        var r = CalibrationRecorder()
        var time = 0.0
        _ = r.process([], at: time)
        tap(&r, Array(repeating: 0, count: 11), time: &time)
        _ = r.process([Touch(id: 999, x: 0.5, y: 0.5)], at: time); time += 0.015
        let finished = r.process([], at: time)
        #expect(finished)
        #expect(r.samples.forceAbsent)
        #expect(throws: CalibrationProblem.noForce) { try Calibration.evaluate(r.samples).get() }
    }

    /// Owner, 2026-12-06: a finger laid down during the pause (no empty frame after it,
    /// the device stops sending them) must still count once the pause is over.
    @Test func fingerLaidDownDuringThePauseCounts() {
        var r = CalibrationRecorder()
        var time = 0.0
        _ = r.process([], at: time)
        tap(&r, Array(repeating: 6, count: 12), time: &time)
        #expect(r.progress?.step == .resting)
        time += 0.3                                       // still in the pause
        let end = time + 3.5                              // pause rest (1.2 s) + 1.5 s still + margin
        while time < end {
            _ = r.process([Touch(id: 777, x: 0.5, y: 0.5, force: 10)], at: time); time += 0.015
        }
        #expect(r.progress?.done == 1)
    }

    @Test func waitsForTheMenuClickFingerToLift() {
        var r = CalibrationRecorder()
        _ = r.process([Touch(id: 1, x: 0.5, y: 0.5)], at: 0)
        #expect(r.progress?.waitingForLift == true)
        _ = r.process([], at: 0.1)
        #expect(r.progress?.waitingForLift == false)
    }

    @Test func checksCatchCarelessRuns() {
        var s = CalibrationSamples()
        s.softTaps = Array(repeating: 40, count: 12)
        s.hardTaps = Array(repeating: 50, count: 12)
        s.resting = [10, 10, 10]; s.pressing = [600, 600, 600]
        #expect(throws: CalibrationProblem.tapsTooSimilar) { try Calibration.evaluate(s).get() }
        s.hardTaps = Array(repeating: 100, count: 12)
        s.pressing = [20, 20, 20]
        #expect(throws: CalibrationProblem.pressTooWeak) { try Calibration.evaluate(s).get() }
    }
}
