// Built-in layouts. Their display names are localized in the app (key "preset.<rawValue>").
import LayoutModel

public enum BuiltInPreset: String, CaseIterable, Sendable {
    case noteGrid, noteGridAndXYPad, keyboard, keyboardAndSliders, twoKeyboards, sliders

    public var layout: Layout {
        Layout(name: rawValue, zones: zones)
    }

    private var zones: [Zone] {
        switch self {
        case .noteGrid:
            // 8 × 6 cells, about square on the Magic Trackpad (156 × 110 mm → 19.5 × 18.4 mm).
            // Chromatic and continuous: C3 bottom-left, each row goes on where the one
            // below ended (rowInterval = columns), so every note appears once (C3…B6).
            return [Zone(frame: .full, kind: .notes(NotesZone(columns: 8, rows: 6, baseNote: 48, rowInterval: 8)))]

        case .keyboardAndSliders:
            // Keyboard C3–C5 on the left 3/4 + 3 vertical sliders:
            // CC 1 modulation, CC 11 expression, CC 74 brightness/cutoff.
            return Self.keyboard(lowestC: 48, octaves: 2, in: ZoneFrame(x: 0, y: 0, width: 0.75, height: 1))
                + Self.sliders([1, 11, 74], from: 0.75, to: 1)

        case .noteGridAndXYPad:
            // Left half: the Note Grid's square cells, 4 × 6, continuous chromatic C3…B4.
            // Right half: XY pad (x = CC 74, y = CC 71).
            return [
                Zone(frame: ZoneFrame(x: 0, y: 0, width: 0.5, height: 1),
                     kind: .notes(NotesZone(columns: 4, rows: 6, baseNote: 48, rowInterval: 4))),
                Zone(frame: ZoneFrame(x: 0.5, y: 0, width: 0.5, height: 1),
                     kind: .xyPad(XYPadZone(controllerX: 74, controllerY: 71))),
            ]

        case .sliders:
            // 8 faders with commonly used CC numbers: modulation, expression,
            // cutoff, resonance, attack, release, reverb, chorus.
            return Self.sliders([1, 11, 74, 71, 73, 72, 91, 93], from: 0, to: 1)

        case .keyboard:
            return Self.keyboard(lowestC: 48, octaves: 2, in: .full)

        case .twoKeyboards:
            // Two keyboards stacked: C3–C5 near the player, C5–C7 on the far half.
            return Self.keyboard(lowestC: 48, octaves: 2, in: ZoneFrame(x: 0, y: 0, width: 1, height: 0.5))
                + Self.keyboard(lowestC: 72, octaves: 2, in: ZoneFrame(x: 0, y: 0.5, width: 1, height: 0.5))
        }
    }

    /// Vertical sliders side by side between `from` and `to` (x, normalized).
    private static func sliders(_ controllers: [UInt8], from: Double, to: Double) -> [Zone] {
        let w = (to - from) / Double(controllers.count)
        return controllers.enumerated().map { i, cc in
            Zone(frame: ZoneFrame(x: from + Double(i) * w, y: 0, width: w, height: 1),
                 kind: .slider(SliderZone(controller: cc)))
        }
    }

    /// A keyboard (one zone) inside `area`.
    private static func keyboard(lowestC: Int, octaves: Int, in area: ZoneFrame) -> [Zone] {
        [Zone(frame: area, kind: .keyboard(KeyboardZone(lowestNote: lowestC, octaves: octaves)))]
    }
}
