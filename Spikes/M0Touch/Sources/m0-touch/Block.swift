// M0 spike, step 4: while "active", swallow cursor movement, clicks, scrolling and
// trackpad gesture events system-wide, and catch Esc to stop.
//
// Safety: the keyboard is never blocked (only Esc is swallowed), the run always ends
// after its time limit, and macOS disables a tap that stops responding.
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

nonisolated(unsafe) var escPressed = false
nonisolated(unsafe) var eventTap: CFMachPort?
nonisolated(unsafe) var swallowed: [UInt32: Int] = [:]
nonisolated(unsafe) var frozenCursor = CGPoint.zero

/// Raw CGEventType values. Gesture-related ones (18–20, 29–32, 34) have no public
/// CGEventType case but are the NSEvent.EventType raw values that pass through taps.
let blockedTypes: [UInt32: String] = [
    1: "leftDown", 2: "leftUp", 3: "rightDown", 4: "rightUp", 5: "mouseMoved",
    6: "leftDragged", 7: "rightDragged", 22: "scrollWheel",
    25: "otherDown", 26: "otherUp", 27: "otherDragged",
    18: "rotate", 19: "beginGesture", 20: "endGesture", 29: "gesture",
    30: "magnify", 31: "swipe", 32: "smartMagnify", 34: "pressure",
]

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    // macOS turns a tap off if it was too slow or on user input; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .keyDown {
        if event.getIntegerValueField(.keyboardEventKeycode) == 53 {   // Esc
            if !escPressed { out("Esc caught by the event tap") }
            escPressed = true
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
    if blockedTypes[type.rawValue] != nil {
        swallowed[type.rawValue, default: 0] += 1
        if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged {
            CGWarpMouseCursorPosition(frozenCursor)
        }
        return nil
    }
    return Unmanaged.passUnretained(event)
}

func logPermissions(_ when: String) {
    out("Permissions \(when): Accessibility(AXIsProcessTrusted)=\(AXIsProcessTrusted()) "
        + "InputMonitoring(CGPreflightListenEventAccess)=\(CGPreflightListenEventAccess()) "
        + "PostEvents(CGPreflightPostEventAccess)=\(CGPreflightPostEventAccess())")
}

/// Installs the tap. Returns false if macOS refused (missing permission).
func startBlocking() -> Bool {
    var mask: CGEventMask = 1 << CGEventMask(CGEventType.keyDown.rawValue)
    for t in blockedTypes.keys { mask |= 1 << CGEventMask(t) }

    for (location, name) in [(CGEventTapLocation.cghidEventTap, "HID"), (.cgSessionEventTap, "session")] {
        if let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                                       eventsOfInterest: mask, callback: tapCallback, userInfo: nil) {
            eventTap = tap
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            frozenCursor = CGEvent(source: nil)?.location ?? .zero
            // Also detach mouse movement from the cursor (second safety layer).
            let assoc = CGAssociateMouseAndMouseCursorPosition(0)
            out("Event tap installed at \(name) level; cursor frozen at \(Int(frozenCursor.x)),\(Int(frozenCursor.y)); "
                + "disassociate=\(assoc == .success ? "ok" : "failed")")
            return true
        }
        out("Event tap at \(name) level: refused by macOS")
    }
    return false
}

func stopBlocking() {
    CGAssociateMouseAndMouseCursorPosition(1)
    if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
    eventTap = nil
    let summary = swallowed.sorted { $0.key < $1.key }
        .map { "\(blockedTypes[$0.key] ?? "\($0.key)")=\($0.value)" }
        .joined(separator: " ")
    out("Blocking stopped. Swallowed events: \(summary.isEmpty ? "none" : summary)")
}

/// Current cursor position in CG (top-left origin) coordinates.
func cursorPosition() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
