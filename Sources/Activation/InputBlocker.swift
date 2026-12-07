// While the app is active: swallow cursor movement, clicks, scrolling and trackpad
// gesture events system-wide, and catch Esc. Needs the Accessibility permission.
// Verified in M0 (CLAUDE.md): a HID-level tap also stops system gestures.
import ApplicationServices
import CoreGraphics
import Foundation

public final class InputBlocker: @unchecked Sendable {   // used on the main thread only
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var frozenCursor = CGPoint.zero
    private var onEscape: (() -> Void)?
    private var onShortcut: ((Int) -> Void)?
    private let cursor = CursorHider()

    public init() {}

    public var isActive: Bool { tap != nil }

    /// Installs the event tap. Returns false if macOS refuses (no Accessibility).
    /// `onEscape` runs on the main thread when Esc is pressed; `onShortcut(slot)` when
    /// Control+1 … 9, 0 is pressed (slot 0 … 9; those keys are swallowed).
    @discardableResult
    public func start(onEscape: @escaping () -> Void, onShortcut: @escaping (Int) -> Void = { _ in }) -> Bool {
        guard tap == nil else { return true }
        var mask: CGEventMask = 1 << CGEventMask(CGEventType.keyDown.rawValue)
        for t in Self.blockedTypes { mask |= 1 << CGEventMask(t) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] {
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
                                               options: .defaultTap, eventsOfInterest: mask,
                                               callback: tapCallback, userInfo: me) else { continue }
            tap = port
            self.onEscape = onEscape
            self.onShortcut = onShortcut
            runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            frozenCursor = CGEvent(source: nil)?.location ?? .zero
            CGAssociateMouseAndMouseCursorPosition(0)
            CGEvent.tapEnable(tap: port, enable: true)
            cursor.hide()
            return true
        }
        return false
    }

    /// After the screen saver / display sleep: the system shows the cursor again and lets
    /// it follow the trackpad. Hide it, detach it from the mouse and make sure the tap is on.
    public func reassert() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        CGAssociateMouseAndMouseCursorPosition(0)
        cursor.rehide()
    }

    public func stop() {
        guard let port = tap else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        CFMachPortInvalidate(port)
        // The hidden cursor may have drifted while playing (owner saw up to ~50 px with
        // per-event warping); put it back where it was before showing it again.
        CGWarpMouseCursorPosition(frozenCursor)
        CGAssociateMouseAndMouseCursorPosition(1)
        cursor.show()
        tap = nil
        runLoopSource = nil
        onEscape = nil
        onShortcut = nil
    }

    /// Physical key codes of the digit row 1 … 9, 0 → slot 0 … 9. Key codes, not
    /// characters: on the Czech layout these keys type "+ ě š …" without Shift.
    static let digitSlots: [Int64: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8, 29: 9]

    /// The layout slot for a Control+digit key press (Shift allowed, Command / Option not).
    static func shortcutSlot(keyCode: Int64, flags: CGEventFlags) -> Int? {
        guard flags.contains(.maskControl), flags.isDisjoint(with: [.maskCommand, .maskAlternate]) else { return nil }
        return digitSlots[keyCode]
    }

    /// Raw event type values: mouse buttons/moves/drags, scroll, and the gesture types
    /// (rotate 18, begin/end gesture 19/20, gesture 29, magnify 30, swipe 31,
    /// smart magnify 32, pressure 34) that have no public CGEventType case.
    static let blockedTypes: [UInt32] = [1, 2, 3, 4, 5, 6, 7, 22, 25, 26, 27, 18, 19, 20, 29, 30, 31, 32, 34]
    static let escapeKeyCode: Int64 = 53

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .keyDown:
            if event.getIntegerValueField(.keyboardEventKeycode) == Self.escapeKeyCode {
                let action = onEscape
                DispatchQueue.main.async { action?() }   // don't tear down inside the callback
                return nil
            }
            if let slot = Self.shortcutSlot(keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags) {
                let action = onShortcut
                DispatchQueue.main.async { action?(slot) }
                return nil                                  // the DAW doesn't get it
            }
            return Unmanaged.passUnretained(event)
        default:
            return Self.blockedTypes.contains(type.rawValue) ? nil : Unmanaged.passUnretained(event)
        }
    }
}

private let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let blocker = Unmanaged<InputBlocker>.fromOpaque(userInfo).takeUnretainedValue()
    return blocker.handle(type, event)
}
