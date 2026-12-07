// Touch input: device discovery and raw touches normalized to 0...1.
// Everything that depends on the private MultitouchSupport.framework is in this
// module (and the CMultitouch C bridge) behind the `TouchSource` protocol.
import CMultitouch
import CoreFoundation
import Foundation
import Synchronization

/// One finger on the surface in one frame.
public struct Touch: Sendable, Equatable {
    /// Stable while the finger stays down.
    public var id: Int
    /// Normalized position, origin bottom-left, 0...1.
    public var x: Double
    public var y: Double
    /// Approximate contact size/pressure reported by the device (not true force).
    public var pressure: Double
    /// Pressing force of this finger (Force Touch devices; 0 elsewhere). Magic Trackpad:
    /// light touch ≈ 0–12, firm press up to ≈ 1000; already set in the first frame.
    public var force: Double
    /// True while the finger is in contact (make-touch / touching).
    public var isDown: Bool
    /// Contact ellipse axes as reported by the device (≈ mm; fingertip ≈ 6–9 × 5–6.6,
    /// palm ≈ 10–20 × 7.6–12.8 — measured 2026-12-04, see CLAUDE.md).
    public var majorAxis: Double
    public var minorAxis: Double

    public init(id: Int, x: Double, y: Double, pressure: Double = 0.5, force: Double = 0, isDown: Bool = true,
                majorAxis: Double = 7, minorAxis: Double = 6) {
        self.id = id; self.x = x; self.y = y; self.pressure = pressure; self.force = force; self.isDown = isDown
        self.majorAxis = majorAxis; self.minorAxis = minorAxis
    }
}

/// A multitouch input device as reported by the system.
public struct TouchDevice: Sendable, Equatable, Identifiable {
    public var id: UInt64
    public var isBuiltIn: Bool
    public var familyID: Int
    /// Physical sensor size in millimetres, if the device reports it.
    public var sensorSize: SensorSize?

    public init(id: UInt64, isBuiltIn: Bool, familyID: Int, sensorSize: SensorSize?) {
        self.id = id; self.isBuiltIn = isBuiltIn; self.familyID = familyID; self.sensorSize = sensorSize
    }
}

public struct SensorSize: Sendable, Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
    public var aspectRatio: Double { width / height }
}

/// Receives frames: all current touches of one device. Called on a framework thread.
public typealias TouchHandler = @Sendable (_ device: TouchDevice, _ touches: [Touch]) -> Void

public protocol TouchSource: AnyObject, Sendable {
    var devices: [TouchDevice] { get }
    func start(_ handler: @escaping TouchHandler)
    func stop()
}

public enum TouchInputError: Error {
    case frameworkUnavailable(String)
}

/// `TouchSource` backed by the private MultitouchSupport.framework.
public final class MultitouchSource: TouchSource, @unchecked Sendable {
    private let refs: [MTDeviceRef]
    private let list: CFArray
    public let devices: [TouchDevice]

    public init() throws {
        if let err = mt_load() { throw TouchInputError.frameworkUnavailable(String(cString: err)) }
        guard let list = mt_device_list() else { throw TouchInputError.frameworkUnavailable("no device list") }
        self.list = list
        var refs: [MTDeviceRef] = []
        var devices: [TouchDevice] = []
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let ref = UnsafeMutableRawPointer(mutating: raw)
            var w: Int32 = 0, h: Int32 = 0
            let size = mt_device_dimensions(ref, &w, &h)
                ? SensorSize(width: Double(w) / 100, height: Double(h) / 100) : nil
            refs.append(ref)
            devices.append(TouchDevice(id: mt_device_id(ref), isBuiltIn: mt_device_is_builtin(ref),
                                       familyID: Int(mt_device_family_id(ref)), sensorSize: size))
        }
        self.refs = refs
        self.devices = devices
    }

    public func start(_ handler: @escaping TouchHandler) {
        Registry.shared.withLock { reg in
            for (ref, device) in zip(refs, devices) {
                reg[UInt(bitPattern: ref)] = (device, handler)
            }
        }
        for ref in refs { mt_device_start(ref, frameCallback) }
    }

    public func stop() {
        for ref in refs { mt_device_stop(ref, frameCallback) }
        Registry.shared.withLock { reg in
            for ref in refs { reg[UInt(bitPattern: ref)] = nil }
        }
    }
}

/// The C callback has no context pointer, so handlers are looked up by device.
private enum Registry {
    static let shared = Mutex<[UInt: (TouchDevice, TouchHandler)]>([:])
}

/// Runs on MultitouchSupport's own thread; must stay non-isolated.
private let frameCallback: MTFrameCallback = { @Sendable ref, raw, count, _, _ in
    guard let entry = Registry.shared.withLock({ $0[UInt(bitPattern: ref)] }) else { return }
    var touches: [Touch] = []
    if let raw, count > 0 {
        touches.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let t = raw[i]
            touches.append(Touch(id: Int(t.identifier),
                                 x: Double(t.normalized.position.x),
                                 y: Double(t.normalized.position.y),
                                 pressure: Double(t.zTotal),
                                 force: Double(t.force),
                                 isDown: t.state == 3 || t.state == 4,
                                 majorAxis: Double(t.majorAxis),
                                 minorAxis: Double(t.minorAxis)))
        }
    }
    entry.1(entry.0, touches)
}
