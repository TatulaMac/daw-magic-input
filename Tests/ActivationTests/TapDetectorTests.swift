import CoreGraphics
@testable import Activation
import Testing
import TouchInput

private func fingers(_ n: Int, dx: Double = 0) -> [Touch] {
    (0..<n).map { Touch(id: $0, x: 0.2 + Double($0) * 0.12 + dx, y: 0.5) }
}

@Suite struct TapDetectorTests {
    @Test func fiveFingerStaticTapIsRecognized() {
        var d = TapDetector(fingers: 5)
        do { let r = d.process(fingers(5), at: 0.00); #expect(!r) }
        do { let r = d.process(fingers(5), at: 0.10); #expect(!r) }
        do { let r = d.process([], at: 0.20); #expect(r) }
    }

    @Test func fingersMayLandOneByOne() {
        var d = TapDetector(fingers: 5)
        for n in 1...5 { do { let r = d.process(fingers(n), at: Double(n) * 0.02); #expect(!r) } }
        do { let r = d.process(fingers(3), at: 0.15); #expect(!r) }   // lifting one by one
        do { let r = d.process([], at: 0.2); #expect(r) }
    }

    @Test func wrongFingerCountIsIgnored() {
        var d = TapDetector(fingers: 5)
        _ = d.process(fingers(4), at: 0)
        do { let r = d.process([], at: 0.1); #expect(!r) }
        var d3 = TapDetector(fingers: 3)
        _ = d3.process(fingers(4), at: 0)      // more fingers than required
        do { let r = d3.process([], at: 0.1); #expect(!r) }
    }

    @Test func movementCancelsTheTap() {
        var d = TapDetector(fingers: 5)
        _ = d.process(fingers(5), at: 0)
        _ = d.process(fingers(5, dx: 0.05), at: 0.1)
        do { let r = d.process([], at: 0.2); #expect(!r) }
    }

    @Test func smallJitterIsAllowed() {
        var d = TapDetector(fingers: 5)
        _ = d.process(fingers(5), at: 0)
        _ = d.process(fingers(5, dx: 0.01), at: 0.1)
        do { let r = d.process([], at: 0.2); #expect(r) }
    }

    @Test func longHoldIsNotATap() {
        var d = TapDetector(fingers: 5)
        _ = d.process(fingers(5), at: 0)
        do { let r = d.process([], at: 0.8); #expect(!r) }
    }

    @Test func liftingTouchesDoNotCountAsDown() {
        var d = TapDetector(fingers: 3)
        _ = d.process(fingers(3), at: 0)
        let lifting = fingers(3).map { Touch(id: $0.id, x: $0.x, y: $0.y, isDown: false) }
        do { let r = d.process(lifting, at: 0.1); #expect(r) }
    }

    @Test func detectorStartsFreshAfterEachGesture() {
        var d = TapDetector(fingers: 5)
        _ = d.process(fingers(5), at: 0)
        _ = d.process(fingers(5, dx: 0.1), at: 0.1)
        do { let r = d.process([], at: 0.2); #expect(!r) }           // moved: rejected
        _ = d.process(fingers(5), at: 1.0)
        do { let r = d.process([], at: 1.1); #expect(r) }            // next clean tap works
    }
}

@Suite struct ShortcutKeyTests {
    @Test func controlDigitMapsToSlots() {
        #expect(InputBlocker.shortcutSlot(keyCode: 18, flags: .maskControl) == 0)        // ⌃1
        #expect(InputBlocker.shortcutSlot(keyCode: 29, flags: .maskControl) == 9)        // ⌃0
        #expect(InputBlocker.shortcutSlot(keyCode: 18, flags: [.maskControl, .maskShift]) == 0)
        #expect(InputBlocker.shortcutSlot(keyCode: 18, flags: []) == nil)                // plain 1 goes to the DAW
        #expect(InputBlocker.shortcutSlot(keyCode: 18, flags: [.maskControl, .maskCommand]) == nil)
        #expect(InputBlocker.shortcutSlot(keyCode: 0, flags: .maskControl) == nil)       // ⌃A
    }
}
