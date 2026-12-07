// Hides the mouse cursor while the app is active.
//
// A background app (this app is never frontmost) cannot hide the cursor with the
// public CGDisplayHideCursor alone. The widely used workaround is the private
// connection property "SetsCursorInBackground". It is looked up at runtime with
// dlsym, so if a future macOS removes it we simply fall back to the public call
// (cursor may then stay visible) instead of failing to launch.
// PRIVATE API — see CLAUDE.md, "Private APIs in use".
import CoreGraphics
import Darwin
import Foundation

public final class CursorHider: @unchecked Sendable {   // main thread only
    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias SetPropertyFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private var hidden = false
    public private(set) var backgroundHidingAvailable = false

    public init() {
        let path = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
        guard let handle = dlopen(path, RTLD_NOW),
              let mainSym = dlsym(handle, "CGSMainConnectionID"),
              let setSym = dlsym(handle, "CGSSetConnectionProperty") else { return }
        let main = unsafeBitCast(mainSym, to: MainConnectionFn.self)
        let set = unsafeBitCast(setSym, to: SetPropertyFn.self)
        let cid = main()
        backgroundHidingAvailable =
            set(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }

    public func hide() {
        guard !hidden else { return }
        CGDisplayHideCursor(CGMainDisplayID())
        hidden = true
    }

    /// Hides the cursor again after something outside the app showed it (the screen
    /// saver ending shows it — owner, 2026-12-06). Show + hide keeps the counted calls
    /// balanced whether or not the system reset its hide count.
    public func rehide() {
        guard hidden else { return }
        CGDisplayShowCursor(CGMainDisplayID())
        CGDisplayHideCursor(CGMainDisplayID())
    }

    public func show() {
        guard hidden else { return }
        CGDisplayShowCursor(CGMainDisplayID())   // hide/show calls are counted; keep them balanced
        hidden = false
    }
}
