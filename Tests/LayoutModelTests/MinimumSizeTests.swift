import LayoutModel
import Testing

@Suite struct MinimumSizeTests {
    let u = 1.0 / 24

    @Test func minimumDependsOnContent() {
        let grid = ZoneKind.notes(NotesZone(columns: 4, rows: 3, baseNote: 48, channel: 0))
        #expect(grid.minimumSize == ZoneSize(width: 8 * u, height: 6 * u))
        let keys = ZoneKind.keyboard(KeyboardZone(lowestNote: 48, octaves: 2))
        #expect(keys.minimumSize == ZoneSize(width: 15 * u, height: 3 * u))
        #expect(ZoneKind.slider(SliderZone(controller: 1)).minimumSize == ZoneSize(width: 2 * u, height: 3 * u))
    }

    @Test func resizeStopsAtMinimum() {
        let f = ZoneFrame(x: 0, y: 0, width: 0.5, height: 0.5)
        let r = f.resized(.topRight, toX: 0, y: 0, grid: 24, minimum: ZoneSize(width: 8 * u, height: 6 * u))
        #expect(abs(r.width - 8 * u) < 1e-9 && abs(r.height - 6 * u) < 1e-9)
        // A zone already below the minimum (older file) keeps its size, it doesn't jump.
        let small = ZoneFrame(x: 0, y: 0, width: 2 * u, height: 2 * u)
        let s = small.resized(.right, toX: 0, y: 0, grid: 24, minimum: ZoneSize(width: 8 * u, height: 6 * u))
        #expect(abs(s.width - 2 * u) < 1e-9)
    }

    @Test func freeSpotNeverBelowMinimum() {
        // Only a 3-cell-wide column is free; a zone needing 4 cells finds nothing.
        let taken = [ZoneFrame(x: 3 * u, y: 0, width: 1 - 3 * u, height: 1)]
        let pref = ZoneFrame(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        #expect(ZoneFrame.freeSpot(preferred: pref, minimum: ZoneSize(width: 4 * u, height: 4 * u),
                                   avoiding: taken, grid: 24) == nil)
        let spot = ZoneFrame.freeSpot(preferred: pref, minimum: ZoneSize(width: 3 * u, height: 3 * u),
                                      avoiding: taken, grid: 24)
        #expect(spot != nil && spot!.width >= 3 * u - 1e-9)
    }

    @Test func growsWhereThereIsRoom() {
        let f = ZoneFrame(x: 0.5, y: 0, width: 4 * u, height: 4 * u)
        let right = ZoneFrame(x: 0.5 + 4 * u, y: 0, width: 0.5 - 4 * u, height: 1)
        // Can't grow to the right (neighbour) → grows to the left instead.
        let g = f.grown(toAtLeast: ZoneSize(width: 8 * u, height: 4 * u), avoiding: [right])
        #expect(g != nil && abs(g!.maxX - f.maxX) < 1e-9 && abs(g!.width - 8 * u) < 1e-9)
        #expect(f.grown(toAtLeast: ZoneSize(width: 2, height: 0), avoiding: []) == nil)
        let wall = ZoneFrame(x: 0, y: 0, width: 0.5, height: 1)
        #expect(f.grown(toAtLeast: ZoneSize(width: 8 * u, height: 4 * u), avoiding: [right, wall]) == nil)
    }
}
