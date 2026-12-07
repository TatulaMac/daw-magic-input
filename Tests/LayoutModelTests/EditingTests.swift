import LayoutModel
import Testing

@Suite struct EditingTests {
    let f = ZoneFrame(x: 0.25, y: 0.25, width: 0.5, height: 0.5)

    @Test func moveSnapsAndStaysOnSurface() {
        let m = f.moved(dx: 0.03, dy: -0.01, grid: 24)
        #expect(abs(m.x - 7.0 / 24) < 1e-9 && abs(m.y - 6.0 / 24) < 1e-9 && m.width == 0.5)
        let far = f.moved(dx: 2, dy: -2, grid: nil)
        #expect(far.x == 0.5 && far.y == 0)
    }

    @Test func resizeMovesOnlyTheHandlesEdges() {
        let r = f.resized(.topRight, toX: 0.9, y: 1.2, grid: 24)
        #expect(r.x == 0.25 && r.y == 0.25)
        #expect(abs(r.x + r.width - 0.875) < 1e-9 || abs(r.x + r.width - 0.9166666) < 1e-6)
        #expect(r.y + r.height == 1)
        let l = f.resized(.left, toX: 0.1, y: 0.0, grid: nil)
        #expect(l.x == 0.1 && l.y == 0.25 && l.height == 0.5 && abs(l.width - 0.65) < 1e-9)
    }

    @Test func resizeKeepsMinimumSize() {
        let r = f.resized(.right, toX: 0.0, y: 0.5, grid: nil)
        #expect(abs(r.width - ZoneFrame.minimumSide) < 1e-9 && r.x == 0.25)
    }

    @Test func templatesRoundTrip() {
        for t in ZoneKind.Template.allCases {
            #expect(ZoneKind.make(t, channel: 5).template == t)
            #expect(ZoneKind.make(t, channel: 5).channel == 5)
        }
    }
}

@Suite struct NoOverlapTests {
    // A keyboard on the left half, a slider right of it.
    let keys = ZoneFrame(x: 0, y: 0, width: 0.5, height: 0.5)
    let slider = ZoneFrame(x: 0.75, y: 0, width: 0.125, height: 1)

    @Test func resizeStopsAtNeighbour() {
        let r = keys.resized(.right, toX: 0.95, y: 0.25, grid: nil, avoiding: [slider])
        #expect(r.maxX == 0.75 && r.x == 0)
        // Above the slider's rows? The slider is full height, so it still blocks.
        let up = keys.resized(.top, toX: 0.25, y: 1, grid: nil, avoiding: [slider])
        #expect(up.height == 1)                         // nothing above the keyboard itself
    }

    @Test func moveStopsAtNeighbourAndCannotJumpOver() {
        let m = keys.moved(dx: 0.9, dy: 0, grid: nil, avoiding: [slider])
        #expect(m.x == 0.25)                            // right edge meets the slider at 0.75
        let small = ZoneFrame(x: 0, y: 0, width: 0.1, height: 0.1)
        #expect(small.moved(dx: 0.85, dy: 0, grid: nil, avoiding: [slider]).maxX == 0.75)
    }

    @Test func moveSlidesAlongAnotherAxis() {
        let above = ZoneFrame(x: 0, y: 0.5, width: 0.5, height: 0.5)
        let m = keys.moved(dx: 0.1, dy: 0.3, grid: nil, avoiding: [above, slider])
        #expect(abs(m.x - 0.1) < 1e-9 && m.y == 0)     // sideways yes, up into "above" no
    }

    @Test func alreadyOverlappingNeighbourDoesNotBlock() {
        let overlapping = ZoneFrame(x: 0.4, y: 0, width: 0.2, height: 0.2)
        #expect(keys.moved(dx: -0.0, dy: 0.1, grid: nil, avoiding: [overlapping]).y == 0.1)
    }

    @Test func freeSpotFindsRoomOrNone() {
        let full = [ZoneFrame.full]
        #expect(ZoneFrame.freeSpot(preferred: ZoneFrame(x: 0.25, y: 0.25, width: 0.5, height: 0.5), avoiding: full, grid: 24) == nil)
        let half = [ZoneFrame(x: 0, y: 0, width: 0.5, height: 1)]
        let spot = ZoneFrame.freeSpot(preferred: ZoneFrame(x: 0.25, y: 0.25, width: 0.5, height: 0.5), avoiding: half, grid: 24)
        #expect(spot == ZoneFrame(x: 0.5, y: 0, width: 0.5, height: 0.5))
        // No room for the full size, but for a smaller one.
        let most = [ZoneFrame(x: 0, y: 0, width: 0.875, height: 1)]
        let small = try? #require(ZoneFrame.freeSpot(preferred: ZoneFrame(x: 0, y: 0, width: 0.5, height: 0.5), avoiding: most, grid: 24))
        #expect(small.map { $0.x >= 0.875 && !$0.overlaps(most[0]) } == true)
    }
}
