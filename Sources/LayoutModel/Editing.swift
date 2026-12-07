// Geometry for the layout editor: moving and resizing zones, snapped to a grid and
// kept on the surface. Pure, so it is unit-tested.

/// A drag handle of a selected zone. "Top" is the far edge (high y), like in the window.
public enum ZoneHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeft: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    var movesRight: Bool { [.topRight, .right, .bottomRight].contains(self) }
    var movesTop: Bool { [.topLeft, .top, .topRight].contains(self) }
    var movesBottom: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }

    /// Where the handle sits on a frame (surface coordinates).
    public func point(on f: ZoneFrame) -> (x: Double, y: Double) {
        let x = movesLeft ? f.x : movesRight ? f.x + f.width : f.x + f.width / 2
        let y = movesBottom ? f.y : movesTop ? f.y + f.height : f.y + f.height / 2
        return (x, y)
    }
}

extension ZoneFrame {
    /// Smallest zone side (share of the surface).
    public static let minimumSide = 1.0 / 24

    static func snap(_ v: Double, _ grid: Int?) -> Double {
        guard let grid, grid > 0 else { return v }
        return (v * Double(grid)).rounded() / Double(grid)
    }

    /// Moved by (dx, dy), its corner snapped to the grid, kept fully on the surface.
    public func moved(dx: Double, dy: Double, grid: Int?) -> ZoneFrame {
        let nx = Self.snap(x + dx, grid), ny = Self.snap(y + dy, grid)
        return ZoneFrame(x: min(max(nx, 0), 1 - width), y: min(max(ny, 0), 1 - height), width: width, height: height)
    }

    /// The edges belonging to `handle` follow the point (snapped, on the surface);
    /// the zone never gets smaller than `minimum` (default: `minimumSide` both ways).
    /// A zone that is already smaller (older files) can't shrink further, but keeps its size.
    public func resized(_ handle: ZoneHandle, toX px: Double, y py: Double, grid: Int?,
                        minimum: ZoneSize? = nil) -> ZoneFrame {
        let mw = min(minimum?.width ?? Self.minimumSide, width)
        let mh = min(minimum?.height ?? Self.minimumSide, height)
        var minX = x, maxX = x + width, minY = y, maxY = y + height
        let sx = min(max(Self.snap(px, grid), 0), 1), sy = min(max(Self.snap(py, grid), 0), 1)
        if handle.movesLeft { minX = min(sx, maxX - mw) }
        if handle.movesRight { maxX = max(sx, minX + mw) }
        if handle.movesBottom { minY = min(sy, maxY - mh) }
        if handle.movesTop { maxY = max(sy, minY + mh) }
        minX = max(0, minX); minY = max(0, minY); maxX = min(1, maxX); maxY = min(1, maxY)
        return ZoneFrame(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

extension ZoneKind {
    /// What the editor creates for "Add …".
    public enum Template: String, CaseIterable, Sendable { case notes, keyboard, slider, xyPad }

    public var template: Template {
        switch self {
        case .notes: .notes
        case .keyboard: .keyboard
        case .slider: .slider
        case .xyPad: .xyPad
        }
    }

    /// A new zone of a kind, with sensible values (keeps the MIDI channel of `channel`).
    public static func make(_ t: Template, channel: UInt8 = 0) -> ZoneKind {
        switch t {
        case .notes: .notes(NotesZone(columns: 4, rows: 4, baseNote: 48, rowInterval: 4, channel: channel))
        case .keyboard: .keyboard(KeyboardZone(lowestNote: 48, octaves: 1, channel: channel))
        case .slider: .slider(SliderZone(channel: channel, controller: 1))
        case .xyPad: .xyPad(XYPadZone(channel: channel, controllerX: 74, controllerY: 71))
        }
    }

    public var channel: UInt8 {
        switch self {
        case .notes(let z): z.channel
        case .keyboard(let z): z.channel
        case .slider(let z): z.channel
        case .xyPad(let z): z.channel
        }
    }

    /// Where a new zone of this kind is placed.
    public static func defaultFrame(_ t: Template) -> ZoneFrame {
        switch t {
        case .slider: ZoneFrame(x: 11.0 / 24, y: 0, width: 2.0 / 24, height: 1)
        case .keyboard: ZoneFrame(x: 0, y: 0, width: 1, height: 0.5)
        case .notes, .xyPad: ZoneFrame(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        }
    }
}

// MARK: - No overlaps (owner, 2026-12-05)
//
// In the editor zones never overlap: a zone being moved or resized stops at its
// neighbours, and a new zone is only placed where there is room. (The engine still
// handles overlapping zones — older files have them — by the topmost-wins rule.)

extension ZoneFrame {
    private static let eps = 1e-9

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }

    func overlapsX(_ o: ZoneFrame) -> Bool { minX < o.maxX - Self.eps && maxX > o.minX + Self.eps }
    func overlapsY(_ o: ZoneFrame) -> Bool { minY < o.maxY - Self.eps && maxY > o.minY + Self.eps }

    /// True if the two share area (touching edges is fine).
    public func overlaps(_ o: ZoneFrame) -> Bool { overlapsX(o) && overlapsY(o) }

    /// Like `moved`, but stops at the zones in `obstacles` (it can't jump over them).
    /// Obstacles it already overlaps (older files) are ignored, so it never gets stuck.
    public func moved(dx: Double, dy: Double, grid: Int?, avoiding obstacles: [ZoneFrame]) -> ZoneFrame {
        let target = moved(dx: dx, dy: dy, grid: grid)
        let blockers = obstacles.filter { !overlaps($0) }
        // Horizontal step (in the zone's current rows), then vertical (in the new columns).
        var nx = target.x
        for o in blockers where overlapsY(o) {
            if nx > x, o.minX >= maxX - Self.eps { nx = min(nx, o.minX - width) }
            if nx < x, o.maxX <= minX + Self.eps { nx = max(nx, o.maxX) }
        }
        var f = ZoneFrame(x: nx, y: y, width: width, height: height)
        var ny = target.y
        for o in blockers where f.overlapsX(o) {
            if ny > y, o.minY >= maxY - Self.eps { ny = min(ny, o.minY - height) }
            if ny < y, o.maxY <= minY + Self.eps { ny = max(ny, o.maxY) }
        }
        f.y = ny
        return blockers.contains(where: f.overlaps) ? self : f
    }

    /// Like `resized`, but the moving edges stop at the zones in `obstacles`.
    public func resized(_ handle: ZoneHandle, toX px: Double, y py: Double, grid: Int?,
                        minimum: ZoneSize? = nil, avoiding obstacles: [ZoneFrame]) -> ZoneFrame {
        let target = resized(handle, toX: px, y: py, grid: grid, minimum: minimum)
        let blockers = obstacles.filter { !overlaps($0) }
        var lo = target.minX, hi = target.maxX
        for o in blockers where target.overlapsY(o) {
            if handle.movesRight, o.minX >= maxX - Self.eps { hi = min(hi, o.minX) }
            if handle.movesLeft, o.maxX <= minX + Self.eps { lo = max(lo, o.maxX) }
        }
        var f = ZoneFrame(x: lo, y: target.y, width: hi - lo, height: target.height)
        var bottom = f.minY, top = f.maxY
        for o in blockers where f.overlapsX(o) {
            if handle.movesTop, o.minY >= maxY - Self.eps { top = min(top, o.minY) }
            if handle.movesBottom, o.maxY <= minY + Self.eps { bottom = max(bottom, o.maxY) }
        }
        f.y = bottom
        f.height = top - bottom
        if !blockers.contains(where: f.overlaps), f.width > 0, f.height > 0 { return f }
        // A corner dragged diagonally into a neighbour: keep the part that fits.
        let onlyX = ZoneFrame(x: f.x, y: y, width: f.width, height: height)
        if !blockers.contains(where: onlyX.overlaps) { return onlyX }
        let onlyY = ZoneFrame(x: x, y: f.y, width: width, height: f.height)
        if !blockers.contains(where: onlyY.overlaps) { return onlyY }
        return self
    }

    /// Where a new zone can go: `preferred` if it is free, else the first free grid place
    /// of the same size (bottom-left first), else of a smaller size (halved step by step,
    /// never below `minimum`). nil = no room left.
    public static func freeSpot(preferred: ZoneFrame, minimum: ZoneSize = ZoneSize(width: 0, height: 0),
                                avoiding obstacles: [ZoneFrame], grid: Int) -> ZoneFrame? {
        if !obstacles.contains(where: preferred.overlaps) { return preferred }
        let g = Double(grid)
        // Smallest size in whole grid cells (a hair of tolerance for 2/24 etc.).
        let minW = max(1, Int((minimum.width * g - 1e-6).rounded(.up)))
        let minH = max(1, Int((minimum.height * g - 1e-6).rounded(.up)))
        guard minW <= grid, minH <= grid else { return nil }
        var w = max(minW, Int((preferred.width * g).rounded()))
        var h = max(minH, Int((preferred.height * g).rounded()))
        while true {
            for row in 0...(grid - h) {
                for col in 0...(grid - w) {
                    let f = ZoneFrame(x: Double(col) / g, y: Double(row) / g, width: Double(w) / g, height: Double(h) / g)
                    if !obstacles.contains(where: f.overlaps) { return f }
                }
            }
            if w == minW && h == minH { return nil }
            w = max(minW, w / 2)
            h = max(minH, h / 2)
        }
    }

    /// This frame made at least `size` large (each corner tried as the fixed point, kept
    /// on the surface) without overlapping `obstacles`. Itself if already large enough;
    /// nil if there is no room.
    public func grown(toAtLeast size: ZoneSize, avoiding obstacles: [ZoneFrame]) -> ZoneFrame? {
        let w = max(width, size.width), h = max(height, size.height)
        if w == width && h == height { return self }
        guard w <= 1 + Self.eps, h <= 1 + Self.eps else { return nil }
        let blockers = obstacles.filter { !overlaps($0) }
        for (gx, gy) in [(x, y), (maxX - w, y), (x, maxY - h), (maxX - w, maxY - h)] {
            let f = ZoneFrame(x: min(max(gx, 0), 1 - w), y: min(max(gy, 0), 1 - h), width: w, height: h)
            if !blockers.contains(where: f.overlaps) { return f }
        }
        return nil
    }
}

// MARK: - Minimum zone size (owner, 2026-12-05)
//
// A zone may not get so small that its labels ("C#3", "CC 74") no longer fit or a
// fingertip can't hit one cell. Sizes are in grid cells of the editor's 24 × 24 grid.
// On the Magic Trackpad one cell is ≈ 6.5 × 4.6 mm; in the smallest overlay window
// (50 %) on a 13" screen ≈ 25 × 18 pt. The 11 pt labels need: a note name ≈ 22 pt wide
// + 6 pt inset (→ 2 × 2 cells per note), a C on a white key ≈ 16 pt (→ 1 cell wide, and
// 3 cells high so it fits under the black keys), "CC 127" + value ≈ 40 pt (→ slider
// 2 × 3), two pad lines "X: CC 74" / "Y: CC 71" (→ 3 × 3). Labels that still don't fit
// (very small screens) are left out by the drawing, never drawn outside.

/// A size on the surface (shares of 0–1).
public struct ZoneSize: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
}

extension ZoneKind {
    /// The smallest frame this zone may have (may exceed 1 = doesn't fit at all).
    public var minimumSize: ZoneSize {
        let (w, h): (Int, Int) = switch self {
        case .notes(let z): (max(1, z.columns) * 2, max(1, z.rows) * 2)
        case .keyboard(let z): (max(1, z.octaves) * 7 + 1, 3)
        case .slider(let z): z.orientation == .vertical ? (2, 3) : (3, 2)
        case .xyPad: (3, 3)
        }
        return ZoneSize(width: Double(w) / 24, height: Double(h) / 24)
    }
}
