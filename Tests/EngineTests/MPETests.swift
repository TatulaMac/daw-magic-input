import Engine
import Foundation
import LayoutModel
import Testing
import TouchInput

@Suite struct MPETests {
    /// 4 chromatic cells side by side (each 0.25 wide = 1 semitone), one row.
    func engine() -> Engine {
        let layout = Layout(name: "t", zones: [Zone(frame: .full,
                                                    kind: .notes(NotesZone(columns: 4, rows: 1, baseNote: 60, channel: 5, velocity: 100)))])
        var e = Engine(layout: layout)
        _ = e.setMPE(true)
        e.mpePressure = Aftertouch(mode: .channel, start: 30, full: 500)
        return e
    }

    @Test func announcesTheZoneOnce() {
        var e = engine()
        let first = e.process([Touch(id: 1, x: 0.1, y: 0.5)])
        #expect(Array(first.prefix(3)) == [.controlChange(channel: 0, controller: 101, value: 0),
                                           .controlChange(channel: 0, controller: 100, value: 6),
                                           .controlChange(channel: 0, controller: 6, value: 15)])
        #expect(first.count == 6 * 16 + 4)       // zone + 15 bend ranges + one note
        #expect(e.process([Touch(id: 1, x: 0.1, y: 0.5)]).isEmpty)
    }

    @Test func everyNoteGetsItsOwnChannel() {
        var e = engine()
        _ = e.process([Touch(id: 1, x: 0.1, y: 0.5)])
        let two = e.process([Touch(id: 1, x: 0.1, y: 0.5), Touch(id: 2, x: 0.6, y: 0.5)])
        #expect(two == [.pitchBend(channel: 2, value: 8192), .controlChange(channel: 2, controller: 74, value: 64),
                        .channelPressure(channel: 2, value: 0), .noteOn(channel: 2, note: 62, velocity: 100)])
        // Released channel is reused last (the oldest free one comes first).
        _ = e.process([Touch(id: 2, x: 0.6, y: 0.5)])           // finger 1 lifts → channel 1 freed
        let three = e.process([Touch(id: 2, x: 0.6, y: 0.5), Touch(id: 3, x: 0.1, y: 0.5)])
        #expect(three.last == .noteOn(channel: 3, note: 60, velocity: 100))
    }

    @Test func slideBendsPressAndRelease() {
        var e = engine()
        _ = e.process([Touch(id: 1, x: 0.1, y: 0.5)])
        // Within the dead zone: no bend.
        #expect(e.process([Touch(id: 1, x: 0.12, y: 0.5)]).isEmpty)
        // One whole cell to the right = +1 semitone (of ±48).
        let up = e.process([Touch(id: 1, x: 0.35, y: 0.5)])
        #expect(up == [.pitchBend(channel: 1, value: MPE.bendValue(semitones: 1))])
        // Up/down: CC 74; harder: pressure on the note's own channel.
        let more = e.process([Touch(id: 1, x: 0.35, y: 1.0, force: 500)])
        #expect(more == [.controlChange(channel: 1, controller: 74, value: 127), .channelPressure(channel: 1, value: 127)])
        #expect(e.process([]) == [.noteOff(channel: 1, note: 60)])
    }

    @Test func bendCurve() {
        #expect(MPE.bend(notes: 0.1) == 0)
        #expect(MPE.bend(notes: 1) == 1)
        #expect(MPE.bend(notes: -2) == -2)
        #expect(abs(MPE.bend(notes: 0.575) - 0.5) < 1e-9)
        #expect(MPE.bendValue(semitones: 0) == 8192)
        #expect(MPE.bendValue(semitones: 48) == 16383)
        #expect(MPE.bendValue(semitones: -48) == 0)
    }

    @Test func controlZonesUseTheManagerChannelAndOldFilesAreNotMPE() throws {
        let layout = Layout(name: "t", zones: [Zone(frame: .full, kind: .slider(SliderZone(channel: 7, controller: 1)))])
        var e = Engine(layout: layout)
        _ = e.setMPE(true)
        let events = e.process([Touch(id: 1, x: 0.5, y: 0.5)])
        #expect(events.last.map { if case .controlChange(0, 1, _) = $0 { true } else { false } } == true)
        // A file saved while MPE was a layout option still loads (the key is ignored).
        let json = #"{"schemaVersion": 1, "name": "old", "zones": [], "mpe": true}"#
        #expect(try JSONDecoder().decode(Layout.self, from: Data(json.utf8)).name == "old")
    }

    @Test func turningMPEOffEndsTheZone() {
        var e = engine()
        _ = e.process([Touch(id: 1, x: 0.1, y: 0.5)])
        let events = e.setMPE(false)
        #expect(events.first == .noteOff(channel: 1, note: 60))
        #expect(events.contains(.controlChange(channel: 0, controller: 100, value: 6)))
        // Plain MIDI again: the zone's own channel.
        #expect(e.process([Touch(id: 2, x: 0.1, y: 0.5)]) == [.noteOn(channel: 5, note: 60, velocity: 100)])
    }
}
