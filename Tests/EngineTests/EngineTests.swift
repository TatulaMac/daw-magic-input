import Engine
import LayoutModel
import Testing
import TouchInput

/// The M1 grid: 12 × 3 chromatic, C3 bottom-left, rows an octave apart.
let grid = Layout(name: "grid", zones: [Zone(frame: .full, kind: .notes(NotesZone(columns: 12, rows: 3, baseNote: 48)))])

@Suite struct EngineTests {
    @Test func fingerDownPlaysAndLiftReleases() {
        var engine = Engine(layout: grid)
        #expect(engine.process([Touch(id: 1, x: 0.05, y: 0.1)]) == [.noteOn(channel: 0, note: 48, velocity: 100)])
        #expect(engine.process([Touch(id: 1, x: 0.05, y: 0.1)]).isEmpty)   // held: nothing new
        #expect(engine.process([]) == [.noteOff(channel: 0, note: 48)])
        #expect(engine.litCells.isEmpty)
    }

    @Test func movingFingerKeepsItsOriginalNote() {
        var engine = Engine(layout: grid)
        _ = engine.process([Touch(id: 1, x: 0.05, y: 0.1)])
        #expect(engine.process([Touch(id: 1, x: 0.9, y: 0.9)]).isEmpty)
        #expect(engine.process([]) == [.noteOff(channel: 0, note: 48)])
    }

    @Test func notDownStatesDoNotPlay() {
        var engine = Engine(layout: grid)
        #expect(engine.process([Touch(id: 1, x: 0.5, y: 0.5, isDown: false)]).isEmpty)
    }

    @Test func liftStateReleasesEvenIfStillReported() {
        var engine = Engine(layout: grid)
        _ = engine.process([Touch(id: 7, x: 0.5, y: 0.5)])
        #expect(engine.process([Touch(id: 7, x: 0.5, y: 0.5, isDown: false)]) == [.noteOff(channel: 0, note: 66)])   // middle row: 48 + 12 + 6
    }

    @Test func chordAndPartialRelease() {
        var engine = Engine(layout: grid)
        let on = engine.process([Touch(id: 1, x: 0.01, y: 0.1), Touch(id: 2, x: 0.34, y: 0.1)])
        #expect(on == [.noteOn(channel: 0, note: 48, velocity: 100), .noteOn(channel: 0, note: 52, velocity: 100)])
        #expect(engine.process([Touch(id: 2, x: 0.34, y: 0.1)]) == [.noteOff(channel: 0, note: 48)])
    }

    @Test func releaseAllSilencesEverything() {
        var engine = Engine(layout: grid)
        _ = engine.process([Touch(id: 3, x: 0.01, y: 0.1), Touch(id: 1, x: 0.01, y: 0.9)])
        #expect(engine.releaseAll() == [.noteOff(channel: 0, note: 72), .noteOff(channel: 0, note: 48)])
        #expect(engine.litCells.isEmpty)
        #expect(engine.releaseAll().isEmpty)
    }
}

@Suite struct ZoneEngineTests {
    let layout = Layout(name: "t", zones: [
        Zone(frame: ZoneFrame(x: 0, y: 0, width: 0.5, height: 1),
             kind: .notes(NotesZone(columns: 7, rows: 1, baseNote: 60, scale: .major, channel: 2))),
        Zone(frame: ZoneFrame(x: 0.5, y: 0, width: 0.25, height: 1), kind: .slider(SliderZone(controller: 74))),
        Zone(frame: ZoneFrame(x: 0.75, y: 0, width: 0.25, height: 1),
             kind: .xyPad(XYPadZone(controllerX: 20, controllerY: 21))),
    ])

    @Test func notesUseZoneScaleAndChannel() {
        var engine = Engine(layout: layout)
        // 3rd column of C major from C4 = E4 (64).
        #expect(engine.process([Touch(id: 1, x: 0.18, y: 0.5)]) == [.noteOn(channel: 2, note: 64, velocity: 100)])
        #expect(engine.litCells == [CellRef(zone: 0, column: 2, row: 0)])
    }

    @Test func sliderFollowsFingerAndSendsOnlyChanges() {
        var engine = Engine(layout: layout)
        #expect(engine.process([Touch(id: 1, x: 0.6, y: 0)]) == [.controlChange(channel: 0, controller: 74, value: 0)])
        #expect(engine.process([Touch(id: 1, x: 0.6, y: 0)]).isEmpty)
        #expect(engine.process([Touch(id: 1, x: 0.6, y: 1)]) == [.controlChange(channel: 0, controller: 74, value: 127)])
        // Sliding out sideways keeps controlling the slider; lift sends nothing.
        #expect(engine.process([Touch(id: 1, x: 0.1, y: 0.5)]) == [.controlChange(channel: 0, controller: 74, value: 64)])
        #expect(engine.process([]).isEmpty)
        #expect(engine.controlValues[ControlKey(channel: 0, controller: 74)] == 64)
    }

    @Test func slidersReachEndValuesBeforeThePhysicalEdge() {
        var engine = Engine(layout: layout)
        #expect(engine.process([Touch(id: 1, x: 0.6, y: 0.91)]) == [.controlChange(channel: 0, controller: 74, value: 127)])
        #expect(engine.process([Touch(id: 1, x: 0.6, y: 0.09)]) == [.controlChange(channel: 0, controller: 74, value: 0)])
    }

    @Test func innerEdgesAreNotPulledIn() {
        let engine = Engine(layout: layout)
        let f = engine.controlFrame(ZoneFrame(x: 0.5, y: 0.2, width: 0.25, height: 0.5))
        #expect(f == ZoneFrame(x: 0.5, y: 0.2, width: 0.25, height: 0.5))
        let g = engine.controlFrame(.full)
        #expect(abs(g.x - 0.065) < 1e-9 && abs(g.y + g.height - 0.91) < 1e-9)
    }

    @Test func xyPadSendsTwoControllers() {
        var engine = Engine(layout: layout)
        #expect(engine.process([Touch(id: 1, x: 1, y: 0)]) ==
                [.controlChange(channel: 0, controller: 20, value: 127), .controlChange(channel: 0, controller: 21, value: 0)])
    }

    @Test func fingerOutsideEveryZoneDoesNothingEvenIfItSlidesIn() {
        let half = Layout(name: "h", zones: [Zone(frame: ZoneFrame(x: 0, y: 0, width: 0.5, height: 1),
                                                    kind: .notes(NotesZone(columns: 1, rows: 1, baseNote: 60)))])
        var engine = Engine(layout: half)
        #expect(engine.process([Touch(id: 1, x: 0.9, y: 0.5)]).isEmpty)
        #expect(engine.process([Touch(id: 1, x: 0.2, y: 0.5)]).isEmpty)
        #expect(engine.process([]).isEmpty)
    }

    @Test func topmostZoneWins() {
        let stacked = Layout(name: "s", zones: [
            Zone(frame: .full, kind: .notes(NotesZone(columns: 1, rows: 1, baseNote: 60))),
            Zone(frame: ZoneFrame(x: 0.4, y: 0.4, width: 0.2, height: 0.2), kind: .notes(NotesZone(columns: 1, rows: 1, baseNote: 61))),
        ])
        var engine = Engine(layout: stacked)
        #expect(engine.process([Touch(id: 1, x: 0.5, y: 0.5), Touch(id: 2, x: 0.1, y: 0.1)]) ==
                [.noteOn(channel: 0, note: 61, velocity: 100), .noteOn(channel: 0, note: 60, velocity: 100)])
    }

    @Test func setLayoutReleasesSoundingNotes() {
        var engine = Engine(layout: layout)
        _ = engine.process([Touch(id: 1, x: 0.01, y: 0.5)])
        #expect(engine.setLayout(grid) == [.noteOff(channel: 2, note: 60)])
        #expect(engine.litCells.isEmpty)
    }
}

@Suite struct KeyboardEngineTests {
    @Test func keyboardZonePlaysKeysAndLightsThem() {
        let layout = Layout(name: "k", zones: [Zone(frame: .full, kind: .keyboard(KeyboardZone(lowestNote: 48, octaves: 1, channel: 3)))])
        var e = Engine(layout: layout)
        // 8 white keys; the first black key (C#) sits around x = 1/8 on the far part.
        #expect(e.process([Touch(id: 1, x: 0.125, y: 0.9)]) == [.noteOn(channel: 3, note: 49, velocity: 100)])
        #expect(e.litCells == [CellRef(zone: 0, column: 49, row: 0)])
        #expect(e.process([Touch(id: 1, x: 0.125, y: 0.9), Touch(id: 2, x: 0.05, y: 0.2)])
                == [.noteOn(channel: 3, note: 48, velocity: 100)])
        #expect(e.process([]) == [.noteOff(channel: 3, note: 49), .noteOff(channel: 3, note: 48)])
    }
}
