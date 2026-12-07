import Foundation
import LayoutModel
import Presets
import Testing

@Suite struct NotesZoneTests {
    @Test func chromaticGridMatchesM1() {
        let z = NotesZone(columns: 12, rows: 3, baseNote: 48)
        #expect(z.note(column: 0, row: 0) == 48)
        #expect(z.note(column: 11, row: 0) == 59)
        #expect(z.note(column: 11, row: 2) == 83)
        #expect(z.cell(localX: 1, localY: 1) == (11, 2))          // edge clamped into the last cell
        #expect(z.cell(localX: -1, localY: 0.5) == (0, 1))
    }

    @Test func scalesWrapAcrossOctaves() {
        let z = NotesZone(columns: 15, rows: 1, baseNote: 48, scale: .major)
        #expect((0..<8).map { z.note(column: $0, row: 0) } == [48, 50, 52, 53, 55, 57, 59, 60])
        #expect(z.note(column: 14, row: 0) == 72)
        #expect(NotesZone(columns: 1, rows: 1, baseNote: 125, rowInterval: 12).note(column: 0, row: 1) == 127)
    }
}

@Suite struct SliderTests {
    @Test func valueAndFraction() {
        let s = SliderZone(controller: 1)
        #expect(s.value(localX: 0.9, localY: 0) == 0)
        #expect(s.value(localX: 0.9, localY: 1) == 127)
        let h = SliderZone(orientation: .horizontal, controller: 1, minValue: 100, maxValue: 0)   // inverted
        #expect(h.value(localX: 0, localY: 0.5) == 100)
        #expect(h.value(localX: 1, localY: 0.5) == 0)
        #expect(h.fraction(of: 50) == 0.5)
    }
}

@Suite struct LayoutTests {
    @Test func zoneIndexPicksTopmost() {
        let l = Layout(name: "x", zones: [
            Zone(frame: .full, kind: .slider(SliderZone(controller: 1))),
            Zone(frame: ZoneFrame(x: 0, y: 0, width: 0.5, height: 0.5), kind: .slider(SliderZone(controller: 2))),
        ])
        #expect(l.zoneIndex(atX: 0.25, y: 0.25) == 1)
        #expect(l.zoneIndex(atX: 0.75, y: 0.75) == 0)
        #expect(Layout.empty.zoneIndex(atX: 0.5, y: 0.5) == nil)
    }

    @Test func jsonRoundTripAndShape() throws {
        let layout = BuiltInPreset.noteGridAndXYPad.layout
        let data = try JSONEncoder().encode(layout)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""type":"xyPad""#))
        #expect(text.contains(#""schemaVersion":1"#))
        #expect(try JSONDecoder().decode(Layout.self, from: data) == layout)
    }

    @Test func newerSchemaIsRejected() {
        let json = #"{"schemaVersion": 99, "name": "future", "zones": []}"#
        #expect(throws: LayoutError.unsupportedSchemaVersion(99)) {
            try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        }
    }
}

@Suite struct BuiltInPresetTests {
    @Test(arguments: BuiltInPreset.allCases)
    func presetIsValid(_ preset: BuiltInPreset) throws {
        let layout = preset.layout
        #expect(!layout.zones.isEmpty)
        for zone in layout.zones {
            let f = zone.frame
            #expect(f.x >= -1e-9 && f.y >= -1e-9 && f.x + f.width <= 1 + 1e-9 && f.y + f.height <= 1 + 1e-9)
            #expect(f.width > 0 && f.height > 0)
        }
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(Layout.self, from: data) == layout)
    }

    @Test func noteGridIsContinuousChromatic() {
        guard case let .notes(z) = BuiltInPreset.noteGrid.layout.zones[0].kind else { Issue.record(); return }
        #expect(z.note(column: 0, row: 0) == 48)
        #expect(z.note(column: 0, row: 1) == 56)     // row 2 continues after G3 (55)
        #expect(z.note(column: 7, row: 5) == 95)
    }

    @Test func keyboardHasTwoOctavesPlusC() throws {
        guard case let .keyboard(k) = BuiltInPreset.keyboard.layout.zones[0].kind else { Issue.record(); return }
        let keys = k.keys
        #expect(keys.count == 25)
        #expect(Set(keys.map { Int($0.note) }) == Set(48...72))
        #expect(keys.filter(\.isBlack).count == 10)
        // A black key lies on top of the white keys: the far end between C and D plays C#.
        #expect(k.key(localX: 1.0 / 15, localY: 0.9)?.note == 49)
        let near = try #require(k.key(localX: 1.0 / 15, localY: 0.2))
        #expect(near.note == 48 || near.note == 50)
        #expect(k.key(localX: 0.999, localY: 0.5)?.note == 72)
    }

    @Test func keyboardRoundTripsAsJSON() throws {
        let layout = BuiltInPreset.keyboardAndSliders.layout
        let data = try JSONEncoder().encode(layout)
        #expect(String(decoding: data, as: UTF8.self).contains("\"type\":\"keyboard\""))
        #expect(try JSONDecoder().decode(Layout.self, from: data) == layout)
    }
}
