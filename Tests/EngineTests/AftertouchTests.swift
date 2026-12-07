import Engine
import LayoutModel
import Testing
import TouchInput

@Suite struct AftertouchTests {
    let a = Aftertouch(mode: .channel, start: 30, full: 500)

    func engine(_ mode: AftertouchMode) -> Engine {
        let layout = Layout(name: "t", zones: [Zone(frame: ZoneFrame(x: 0, y: 0, width: 1, height: 1),
                                                    kind: .notes(NotesZone(columns: 2, rows: 1, baseNote: 60, channel: 0, velocity: 100)))])
        var e = Engine(layout: layout)
        var at = a; at.mode = mode
        e.aftertouch = at
        return e
    }

    @Test func forceMapsToPressure() {
        #expect(a.value(force: 0) == 0)
        #expect(a.value(force: 30) == 0)          // a resting finger: no pressure
        #expect(a.value(force: 500) == 127)
        #expect(a.value(force: 990) == 127)
        #expect(a.value(force: 265) == 64)
    }

    @Test func channelPressureFollowsTheFirmestNoteAndResets() {
        var e = engine(.channel)
        #expect(e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 10)]) == [.noteOn(channel: 0, note: 60, velocity: 100)])
        // Pressing harder: channel pressure; unchanged force sends nothing.
        #expect(e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 265)]) == [.channelPressure(channel: 0, value: 64)])
        #expect(e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 265)]) == [])
        // A second, lighter note doesn't lower it; the firmer one wins.
        let two = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 265), Touch(id: 2, x: 0.75, y: 0.5, force: 40)])
        #expect(two == [.noteOn(channel: 0, note: 61, velocity: 100)])
        // Firm finger lifts: pressure drops to the other note's value.
        let lift = e.process([Touch(id: 2, x: 0.75, y: 0.5, force: 40)])
        #expect(lift == [.noteOff(channel: 0, note: 60), .channelPressure(channel: 0, value: 3)])
        // Last note lifts: pressure back to 0.
        #expect(e.process([]) == [.noteOff(channel: 0, note: 61), .channelPressure(channel: 0, value: 0)])
    }

    @Test func polyphonicPressurePerNote() {
        var e = engine(.polyphonic)
        _ = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 10), Touch(id: 2, x: 0.75, y: 0.5, force: 10)])
        let press = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 500), Touch(id: 2, x: 0.75, y: 0.5, force: 10)])
        #expect(press == [.polyPressure(channel: 0, note: 60, value: 127)])
        // Lifting a pressed note resets its pressure before the note-off.
        let lift = e.process([Touch(id: 2, x: 0.75, y: 0.5, force: 10)])
        #expect(lift == [.polyPressure(channel: 0, note: 60, value: 0), .noteOff(channel: 0, note: 60)])
    }

    @Test func releaseAllClearsChannelPressure() {
        var e = engine(.channel)
        _ = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 500)])
        #expect(e.releaseAll() == [.noteOff(channel: 0, note: 60), .channelPressure(channel: 0, value: 0)])
    }

    @Test func offOrWithoutForceSendsNoPressure() {
        var e = engine(.channel)
        e.aftertouch = nil
        _ = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 10)])
        #expect(e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 500)]) == [])
        // Device without force sensing: nothing either.
        var m = engine(.channel)
        _ = m.process([Touch(id: 1, x: 0.25, y: 0.5, force: 0)])
        #expect(m.process([Touch(id: 1, x: 0.25, y: 0.5, force: 0)]) == [])
    }
}
