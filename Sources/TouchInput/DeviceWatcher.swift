// Tells the app when a multitouch device (Magic Trackpad, Magic Mouse, built-in
// trackpad) appears or disappears, e.g. switched off or reconnected over Bluetooth.
// Public IOKit notifications on the driver class "AppleMultitouchDevice" (seen in
// ioreg for the owner's Magic Trackpad, 2026-12-05). The app then re-reads the device
// list from MultitouchSource.
import Foundation
import IOKit

public final class DeviceWatcher: @unchecked Sendable {   // used on the main thread only
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private let onChange: @MainActor () -> Void
    private var pending: DispatchWorkItem?

    /// `onChange` runs on the main thread, shortly after a change (the device needs a
    /// moment before MultitouchSupport lists it).
    public init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"),
                                                          watcherCallback, me, &iterator)
            guard result == KERN_SUCCESS else { continue }
            Self.drain(iterator)        // devices already present; also arms the notification
            iterators.append(iterator)
        }
    }

    deinit {
        for i in iterators { IOObjectRelease(i) }
        if let port { IONotificationPortDestroy(port) }
    }

    static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 { IOObjectRelease(object) }
    }

    fileprivate func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [onChange] in MainActor.assumeIsolated { onChange() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}

private let watcherCallback: IOServiceMatchingCallback = { refcon, iterator in
    DeviceWatcher.drain(iterator)
    guard let refcon else { return }
    Unmanaged<DeviceWatcher>.fromOpaque(refcon).takeUnretainedValue().changed()
}
