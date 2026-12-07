import Engine
import LayoutModel
import Testing
import TouchInput

@Suite struct DynamicsTests {
    let d = Dynamics(curve: .normal, softForce: 2, hardForce: 120)

    @Test func forceMapsToVelocityRange() {
        #expect(d.velocity(force: 0) == 8)          // never inaudible
        #expect(d.velocity(force: 2) == 8)
        #expect(d.velocity(force: 120) == 127)
        #expect(d.velocity(force: 990) == 127)      // a firm press clamps
        let mid = d.velocity(force: 61)
        #expect(mid > 60 && mid < 75)
    }

    @Test func curvesBendTheMiddle() {
        var s = d; s.curve = .sensitive
        var f = d; f.curve = .firm
        let force = 30.0
        #expect(s.velocity(force: force) > d.velocity(force: force))
        #expect(f.velocity(force: force) < d.velocity(force: force))
    }

    func gridLayout() -> Layout {
        Layout(name: "t", zones: [Zone(frame: ZoneFrame(x: 0, y: 0, width: 1, height: 1),
                                       kind: .notes(NotesZone(columns: 2, rows: 1, baseNote: 60, channel: 0, velocity: 100)))])
    }

    @Test func engineUsesForceOnceTheDeviceReportsIt() {
        var e = Engine(layout: gridLayout())
        e.dynamics = d
        // A device that never reported force (mechanical trackpad): the layout's velocity.
        let first = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 0)])
        #expect(first == [.noteOn(channel: 0, note: 60, velocity: 100)])
        // Once force shows up, velocity follows it.
        let second = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 5), Touch(id: 2, x: 0.75, y: 0.5, force: 120)])
        #expect(second == [.noteOn(channel: 0, note: 61, velocity: 127)])
    }

    @Test func fixedVelocityWithoutDynamics() {
        var e = Engine(layout: gridLayout())
        let ev = e.process([Touch(id: 1, x: 0.25, y: 0.5, force: 120)])
        #expect(ev == [.noteOn(channel: 0, note: 60, velocity: 100)])
    }

    @Test func bundledTrackpadProfilesKnowTheirForce() {
        let byID = Dictionary(uniqueKeysWithValues: DeviceProfile.bundled.map { ($0.id, $0) })
        #expect(byID["magic-trackpad"]?.force == DeviceProfile.ForceRange(soft: 2, hard: 120, pressureStart: 30, pressureFull: 500))
        #expect(byID["magic-mouse"]?.force == nil)
    }
}
