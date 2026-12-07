// Draws a layout: shared by the overlay window (with fingers and lit cells) and the
// layout editor (without). Coordinates: the layout uses the surface's 0…1 with origin
// bottom-left; the view has y down.
import Engine
import LayoutModel
import SwiftUI
import TouchInput

struct LayoutDrawing {
    var transparency: Double = 0
    /// The overlay window's corner radius; element corners in a window corner follow it.
    static let windowCornerRadius: CGFloat = 18

    /// "C3", "C#3" … (C3 = MIDI 48). The same in every language.
    static func noteName(_ note: UInt8) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[Int(note) % 12])\(Int(note) / 12 - 1)"
    }

    /// Fills are translucent white/black, so over the black backdrop they look like the
    /// original greys and over glass the glass shows through. Keys keep enough
    /// contrast at every transparency.
    struct Palette {
        let cell, cCell, whiteKey, blackKey, control: Color
        init(transparency t: Double) {
            cell = .white.opacity(0.16 - 0.04 * t)
            cCell = .white.opacity(0.24 - 0.02 * t)
            whiteKey = .white.opacity(0.8 - 0.25 * t)
            // Opaque: a translucent black key let the gap between the white keys
            // underneath show through as a line (owner, 2026-12-04).
            blackKey = Color(white: 0.08)
            control = .white.opacity(0.12 - 0.04 * t)
        }
    }

    /// Space between the window edge and the drawing, and between neighbouring elements.
    static let padding: CGFloat = 4
    static let gap: CGFloat = 1.5
    /// Corner radius of elements between each other.
    static let innerRadius: CGFloat = 4
    /// Corner radius of an element corner that sits in a window corner: concentric
    /// with the window's rounded corner (window radius minus the distance to it).
    static let outerRadius = LayoutDrawing.windowCornerRadius - padding - gap

    /// A rounded rectangle whose corners lying in a corner of the drawing area follow
    /// the window's corner (`outerRadius`); all other corners use `innerRadius`.
    func rounded(_ r: CGRect, in size: CGSize) -> Path {
        let t: CGFloat = 2
        let left = r.minX <= Self.gap + t, right = r.maxX >= size.width - Self.gap - t
        let top = r.minY <= Self.gap + t, bottom = r.maxY >= size.height - Self.gap - t
        func radius(_ inCorner: Bool) -> CGFloat {
            min(inCorner ? Self.outerRadius : Self.innerRadius, r.width / 2, r.height / 2)
        }
        return UnevenRoundedRectangle(topLeadingRadius: radius(top && left),
                                      bottomLeadingRadius: radius(bottom && left),
                                      bottomTrailingRadius: radius(bottom && right),
                                      topTrailingRadius: radius(top && right),
                                      style: .continuous).path(in: r)
    }

    private static let controlColor = Color(red: 0.25, green: 0.72, blue: 0.66)

    /// Surface coordinates (origin bottom-left, y up) → view rectangle (y down).
    func rect(_ f: ZoneFrame, _ size: CGSize) -> CGRect {
        CGRect(x: f.x * size.width, y: (1 - f.y - f.height) * size.height,
               width: f.width * size.width, height: f.height * size.height)
    }

    /// Draws every zone of `layout` (later zones on top), then the fingers.
    func draw(_ layout: LayoutModel.Layout, in ctx: inout GraphicsContext, size: CGSize, litCells: Set<CellRef> = [],
              controlValues: [ControlKey: UInt8] = [:], touches: [Touch] = []) {
        let pal = Palette(transparency: transparency)
        for (index, zone) in layout.zones.enumerated() {
            let r = rect(zone.frame, size)
            switch zone.kind {
            case .notes(let notes):
                drawNotes(notes, zone: index, in: r, ctx: &ctx, lit: litCells, pal: pal, size: size)
            case .keyboard(let keyboard):
                drawKeyboard(keyboard, zone: index, in: r, ctx: &ctx, lit: litCells, pal: pal, size: size)
            case .slider(let slider):
                let value = controlValues[ControlKey(channel: slider.channel, controller: slider.controller)]
                drawSlider(slider, value: value, in: r, ctx: &ctx, pal: pal, size: size)
            case .xyPad(let pad):
                let vx = controlValues[ControlKey(channel: pad.channel, controller: pad.controllerX)]
                let vy = controlValues[ControlKey(channel: pad.channel, controller: pad.controllerY)]
                drawPad(pad, x: vx, y: vy, in: r, ctx: &ctx, pal: pal, size: size)
            }
        }
        for t in touches {
            let p = CGPoint(x: t.x * size.width, y: (1 - t.y) * size.height)
            let r: CGFloat = 12
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                     with: .color(.white.opacity(0.85)))
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                       with: .color(.black.opacity(0.5)), lineWidth: 1)
        }
    }

    private func label(_ text: String, color: Color = .white.opacity(0.7)) -> Text {
        // Note names ("C3") and "CC 74" are the same in every language.
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
    }

    /// Draws a label only if it fits into `room` (a label never sticks out of its zone;
    /// the editor keeps zones large enough, this covers very small windows).
    private func draw(_ text: Text, at p: CGPoint, anchor: UnitPoint, room: CGSize, in ctx: inout GraphicsContext) {
        let resolved = ctx.resolve(text)
        let need = resolved.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
        guard need.width <= room.width, need.height <= room.height else { return }
        ctx.draw(resolved, at: p, anchor: anchor)
    }

    private func drawNotes(_ notes: NotesZone, zone: Int, in r: CGRect, ctx: inout GraphicsContext,
                           lit: Set<CellRef>, pal: Palette, size: CGSize) {
        let cols = max(1, notes.columns), rows = max(1, notes.rows)
        let cw = r.width / CGFloat(cols), ch = r.height / CGFloat(rows)
        // A 1 × 1 zone is a single key (piano preset): drawn as a white or black key.
        let isKey = cols == 1 && rows == 1
        for row in 0..<rows {
            for col in 0..<cols {
                let cell = CGRect(x: r.minX + CGFloat(col) * cw, y: r.maxY - CGFloat(row + 1) * ch,
                                  width: cw, height: ch).insetBy(dx: Self.gap, dy: Self.gap)
                let note = notes.note(column: col, row: row)
                let isC = note % 12 == 0
                let isBlack = [1, 3, 6, 8, 10].contains(Int(note) % 12)
                let sounding = lit.contains(CellRef(zone: zone, column: col, row: row))
                let fill: Color
                if sounding { fill = .accentColor }
                else if isKey { fill = isBlack ? pal.blackKey : pal.whiteKey }
                else { fill = isC ? pal.cCell : pal.cell }
                let shape = rounded(cell, in: size)
                ctx.fill(shape, with: .color(fill))
                if isKey && isBlack {
                    ctx.stroke(shape, with: .color(Color(white: 0.45)), lineWidth: 1)
                }
                // Grid cells: every note named, bottom-left. Keyboard keys: only the Cs,
                // like on a real keyboard, centred on the key (like the CC labels on sliders).
                if isKey && isC {
                    draw(label(Self.noteName(note), color: sounding ? .white.opacity(0.8) : .black.opacity(0.6)),
                         at: CGPoint(x: cell.midX, y: cell.maxY - 6), anchor: .bottom,
                         room: CGSize(width: cell.width - 4, height: cell.height - 8), in: &ctx)
                } else if !isKey {
                    draw(label(Self.noteName(note), color: .white.opacity(isC ? 0.8 : 0.5)),
                         at: CGPoint(x: cell.minX + 6, y: cell.maxY - 6), anchor: .bottomLeading,
                         room: CGSize(width: cell.width - 8, height: cell.height - 8), in: &ctx)
                }
            }
        }
    }

    private func drawKeyboard(_ keyboard: KeyboardZone, zone: Int, in r: CGRect, ctx: inout GraphicsContext,
                              lit: Set<CellRef>, pal: Palette, size: CGSize) {
        for key in keyboard.keys {
            // Key frame is local (origin bottom-left) → view rectangle inside r.
            let k = CGRect(x: r.minX + key.frame.x * r.width, y: r.maxY - (key.frame.y + key.frame.height) * r.height,
                           width: key.frame.width * r.width, height: key.frame.height * r.height)
                .insetBy(dx: Self.gap, dy: Self.gap)
            let sounding = lit.contains(CellRef(zone: zone, column: Int(key.note), row: 0))
            let shape = rounded(k, in: size)
            ctx.fill(shape, with: .color(sounding ? .accentColor : (key.isBlack ? pal.blackKey : pal.whiteKey)))
            if key.isBlack {
                ctx.stroke(shape, with: .color(Color(white: 0.45)), lineWidth: 1)
            } else if key.note % 12 == 0 {
                // Only the Cs are named, like on a real keyboard; centred on the key,
                // below the black keys (they cover the top 55 %).
                draw(label(Self.noteName(key.note), color: sounding ? .white.opacity(0.8) : .black.opacity(0.6)),
                     at: CGPoint(x: k.midX, y: k.maxY - 6), anchor: .bottom,
                     room: CGSize(width: k.width - 4, height: r.height * 0.45 - 8), in: &ctx)
            }
        }
    }

    private func drawSlider(_ slider: SliderZone, value: UInt8?, in r: CGRect, ctx: inout GraphicsContext, pal: Palette, size: CGSize) {
        let box = r.insetBy(dx: Self.gap, dy: Self.gap)
        ctx.fill(rounded(box, in: size), with: .color(pal.control))
        if let value {
            let f = slider.fraction(of: value)
            let filled = slider.orientation == .vertical
                ? CGRect(x: box.minX, y: box.maxY - box.height * f, width: box.width, height: box.height * f)
                : CGRect(x: box.minX, y: box.minY, width: box.width * f, height: box.height)
            var inBox = ctx
            inBox.clip(to: rounded(box, in: size))
            inBox.fill(rounded(filled, in: size), with: .color(Self.controlColor.opacity(0.75)))
        }
        let room = CGSize(width: box.width - 4, height: box.height - 8)
        draw(label("CC \(slider.controller)"), at: CGPoint(x: box.midX, y: box.minY + 6), anchor: .top,
             room: room, in: &ctx)
        if let value {
            draw(label("\(value)"), at: CGPoint(x: box.midX, y: box.minY + 22), anchor: .top,
                 room: CGSize(width: room.width, height: box.height - 24), in: &ctx)
        }
    }

    private func drawPad(_ pad: XYPadZone, x: UInt8?, y: UInt8?, in r: CGRect, ctx: inout GraphicsContext, pal: Palette, size: CGSize) {
        let box = r.insetBy(dx: Self.gap, dy: Self.gap)
        let boxShape = rounded(box, in: size)
        ctx.fill(boxShape, with: .color(pal.control))
        var ctx = ctx                     // lines below stay inside the rounded pad
        ctx.clip(to: boxShape)
        for i in 1..<4 {   // faint quarter lines
            let fx = box.minX + box.width * CGFloat(i) / 4, fy = box.minY + box.height * CGFloat(i) / 4
            var p = Path()
            p.move(to: CGPoint(x: fx, y: box.minY)); p.addLine(to: CGPoint(x: fx, y: box.maxY))
            p.move(to: CGPoint(x: box.minX, y: fy)); p.addLine(to: CGPoint(x: box.maxX, y: fy))
            ctx.stroke(p, with: .color(.white.opacity(0.06)), lineWidth: 1)
        }
        if let x, let y {
            let px = box.minX + box.width * CGFloat(x) / 127
            let py = box.maxY - box.height * CGFloat(y) / 127
            var p = Path()
            p.move(to: CGPoint(x: px, y: box.minY)); p.addLine(to: CGPoint(x: px, y: box.maxY))
            p.move(to: CGPoint(x: box.minX, y: py)); p.addLine(to: CGPoint(x: box.maxX, y: py))
            ctx.stroke(p, with: .color(Self.controlColor.opacity(0.8)), lineWidth: 2)
        }
        // Two lines, so a narrow pad still has room for them.
        let room = CGSize(width: box.width - 10, height: box.height - 8)
        draw(label("X: CC \(pad.controllerX)"), at: CGPoint(x: box.minX + 6, y: box.minY + 6), anchor: .topLeading,
             room: room, in: &ctx)
        draw(label("Y: CC \(pad.controllerY)"), at: CGPoint(x: box.minX + 6, y: box.minY + 21), anchor: .topLeading,
             room: CGSize(width: room.width, height: box.height - 23), in: &ctx)
    }
}
