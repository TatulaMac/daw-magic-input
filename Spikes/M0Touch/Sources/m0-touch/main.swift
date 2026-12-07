// M0 spike, step 1: do raw touches arrive globally from the Magic Trackpad?
//
// Usage:
//   m0-touch list                     list multitouch devices and exit
//   m0-touch [seconds] [--log FILE]   print touches for N seconds (default 30),
//                                     then a summary; optionally also write a log
//   m0-touch midi [seconds] [--log FILE]
//                                     play notes on virtual MIDI source "DMI M0"
//                                     (default 120 s; Ctrl+C stops and sends note-offs)
//   m0-touch block [seconds] [--log FILE]
//                                     like midi, plus block cursor/clicks/gestures;
//                                     Esc stops (default 30 s)
import AppKit
import CMultitouch
import Foundation
import Synchronization

// MARK: - Output

nonisolated(unsafe) var logHandle: FileHandle?

func out(_ line: String) {
    print(line)
    fflush(stdout)
    // Throwing API: a failed log write must never crash the spike.
    try? logHandle?.write(contentsOf: Data((line + "\n").utf8))
}

// MARK: - Stats (written from the framework's callback thread)

struct DeviceStats {
    var frames = 0
    var framesWithTouches = 0
    var maxFingers = 0
    var minX: Float = .infinity, maxX: Float = -.infinity
    var minY: Float = .infinity, maxY: Float = -.infinity
    var minZ: Float = .infinity, maxZ: Float = -.infinity
    var states = Set<Int32>()
    var firstTimestamp: Double = 0
    var lastTimestamp: Double = 0
    var lastPrintTimestamp: Double = 0
    var contactIntervals = 0          // frame-to-frame gaps while touching
    var contactIntervalSum: Double = 0
    var previousHadTouches = false
}

let stats = Mutex<[UInt: DeviceStats]>([:])
nonisolated(unsafe) var deviceList: CFArray?
nonisolated(unsafe) var deviceNames: [UInt: String] = [:]
nonisolated(unsafe) var midi: MidiSource?
let player = Mutex(NotePlayer())

// Called on MultitouchSupport's own thread, so it must not be main-actor isolated
// (Swift 6 would trap at runtime).
let frameCallback: MTFrameCallback = { @Sendable device, touches, count, timestamp, _ in
    let key = UInt(bitPattern: device)
    var line: String?
    stats.withLock { all in
        var s = all[key] ?? DeviceStats()
        if s.frames == 0 { s.firstTimestamp = timestamp }
        let dt = timestamp - s.lastTimestamp
        if s.previousHadTouches, count > 0, dt > 0, dt < 0.1 {
            s.contactIntervals += 1
            s.contactIntervalSum += dt
        }
        s.previousHadTouches = count > 0
        s.frames += 1
        s.lastTimestamp = timestamp
        if count > 0, let touches {
            s.framesWithTouches += 1
            s.maxFingers = max(s.maxFingers, Int(count))
            var parts: [String] = []
            for i in 0..<Int(count) {
                let t = touches[i]
                let p = t.normalized.position
                s.minX = min(s.minX, p.x); s.maxX = max(s.maxX, p.x)
                s.minY = min(s.minY, p.y); s.maxY = max(s.maxY, p.y)
                s.minZ = min(s.minZ, t.zTotal); s.maxZ = max(s.maxZ, t.zTotal)
                s.states.insert(t.state)
                parts.append(String(format: "#%d st=%d x=%.3f y=%.3f z=%.3f",
                                    t.identifier, t.state, p.x, p.y, t.zTotal))
            }
            // Throttle printing to ~20 lines per second per device.
            if midi == nil, !shapeMode, timestamp - s.lastPrintTimestamp >= 0.05 {
                s.lastPrintTimestamp = timestamp
                line = "[\(deviceNames[key] ?? "?")] \(count) finger(s): " + parts.joined(separator: " | ")
            }
        }
        all[key] = s
    }
    if let line { out(line) }
    if shapeMode, let touches, count > 0, machSeconds() >= shapeStart {
        if pressureMode { recordPressure(touches, Int(count)) } else { recordShape(touches, Int(count)) }
    }
    if let midi {
        let now = machSeconds()
        let buffer = UnsafeBufferPointer(start: touches, count: touches == nil ? 0 : Int(count))
        let lines = player.withLock { $0.handle(buffer, midi: midi, now: now) }
        for l in lines { out(l) }
    }
}

// MARK: - Devices

func describe(_ device: MTDeviceRef) -> String {
    var w: Int32 = 0, h: Int32 = 0
    let dims = mt_device_dimensions(device, &w, &h)
        ? String(format: "%.1f x %.1f mm", Double(w) / 100, Double(h) / 100)
        : "unknown size"
    return "family=\(mt_device_family_id(device)) builtIn=\(mt_device_is_builtin(device)) "
        + "id=0x\(String(mt_device_id(device), radix: 16)) sensor=\(dims)"
}

func loadDevices() -> [MTDeviceRef] {
    if let err = mt_load() {
        out("ERROR: \(String(cString: err))")
        exit(1)
    }
    out("sizeof(MTTouch) = \(mt_touch_size()) (expected 96)")
    guard let list = mt_device_list() else {
        out("ERROR: MTDeviceCreateList returned nothing")
        exit(1)
    }
    let count = CFArrayGetCount(list)
    var devices: [MTDeviceRef] = []
    for i in 0..<count {
        if let raw = CFArrayGetValueAtIndex(list, i) {
            devices.append(UnsafeMutableRawPointer(mutating: raw))
        }
    }
    out("Found \(devices.count) multitouch device(s):")
    for (i, d) in devices.enumerated() {
        let name = "dev\(i)"
        deviceNames[UInt(bitPattern: d)] = name
        out("  \(name): \(describe(d))")
    }
    // Keep the CFArray alive for the whole process: it owns the devices.
    deviceList = list
    return devices
}

// MARK: - Main

var args = Array(CommandLine.arguments.dropFirst())
if let i = args.firstIndex(of: "--log"), i + 1 < args.count {
    let path = args[i + 1]
    FileManager.default.createFile(atPath: path, contents: nil)
    logHandle = FileHandle(forWritingAtPath: path)
    args.removeSubrange(i...(i + 1))
}

out("DMI M0 touch spike (build \(buildStamp)) — macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
let devices = loadDevices()

if args.first == "list" { exit(0) }

logPermissions("at start")
let blockMode = args.first == "block"
let midiMode = args.first == "midi" || blockMode
if args.first == "shape" || args.first == "pressure" || args.first == "pressure2" {
    pressureMode = args.first != "shape"
    multiFingerMode = args.first == "pressure2"
    if pressureMode { shapePhases = multiFingerMode ? multiFingerPhases : pressurePhases }
    args.removeFirst()
    shapeMode = true
    shapeStart = machSeconds() + 5          // 5 s to get ready
}
if midiMode {
    args.removeFirst()
    guard let source = MidiSource(name: "DMI M0") else {
        out("ERROR: could not create the virtual MIDI source")
        exit(1)
    }
    midi = source
    out("Virtual MIDI source \"DMI M0\" is ready. Notes: C3 (48) … B4 (71), left→right, bottom row lower.")
}

nonisolated(unsafe) var stopRequested = false
signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler { stopRequested = true }
sigint.resume()

let seconds = shapeMode ? 5 + shapeTotalSeconds()
    : args.first.flatMap(Double.init) ?? (blockMode ? 60 : midiMode ? 120 : 30)
func shapeTotalSeconds() -> Double { Double(shapePhases.count) * shapePhaseSeconds }
var lastShapePhase = -1
if shapeMode { out(">>> GET READY — measurement starts in 5 s. Follow the instructions below. <<<") }

// Product rule (owner decision 2026-12-04): in block mode the trackpad plays MIDI
// ONLY while blocking is active. Without the permission nothing is played, so a
// tap can never be both a note and a click in the DAW.
var blocking = false
var touchesStarted = false
let runStart = Date()
@MainActor func startTouches() {
    for d in devices { mt_device_start(d, frameCallback) }
    touchesStarted = true
}
@MainActor func activate() {
    blocking = true
    startTouches()
    out("ACTIVE: MIDI on; cursor, clicks, scrolling and gestures are blocked. Press Esc to stop.")
}
if blockMode {
    if startBlocking() {
        activate()
    } else {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        out("WAITING FOR PERMISSION: MIDI stays OFF until Accessibility is granted to DMIM0.")
    }
} else {
    startTouches()
}
out("Listening for \(Int(seconds)) s. Touch the trackpad; switch to another app to test global input.")

let end = Date().addingTimeInterval(seconds)
var lastFront = ""
var cursorMovedChecks = 0, cursorChecks = 0
var stoppedBy = "time limit"
while Date() < end, !stopRequested, !escPressed {
    if shapeMode, machSeconds() >= shapeStart, currentShapePhase() != lastShapePhase {
        lastShapePhase = currentShapePhase()
        out("")
        out(">>> PHASE \(lastShapePhase + 1)/\(shapePhases.count) (\(Int(shapePhaseSeconds)) s): \(shapePhases[lastShapePhase]) <<<")
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    if blockMode, !blocking, AXIsProcessTrusted() {
        out(String(format: "Permission granted after %.1f s (AXIsProcessTrusted=true), trying the tap again…",
                   Date().timeIntervalSince(runStart)))
        if startBlocking() {
            activate()
        } else {
            out("Tap still refused although trusted — will retry.")
        }
    }
    if blocking {
        cursorChecks += 1
        let p = cursorPosition()
        if abs(p.x - frozenCursor.x) > 2 || abs(p.y - frozenCursor.y) > 2 {
            cursorMovedChecks += 1
            out("cursor moved away from frozen point: \(Int(p.x)),\(Int(p.y))")
        }
    }
    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
    if front != lastFront {
        out("--- frontmost app: \(front)")
        lastFront = front
    }
}

if escPressed { stoppedBy = "Esc" } else if stopRequested { stoppedBy = "Ctrl+C" }
if blocking {
    stopBlocking()
    out("Stopped by: \(stoppedBy). Cursor was away from the frozen point in \(cursorMovedChecks) of \(cursorChecks) checks.")
}
logPermissions("at end")
if touchesStarted { for d in devices { mt_device_stop(d, frameCallback) } }
if blockMode, !touchesStarted { out("MIDI was never enabled (no permission during this run).") }
if let midi {
    // Note-off safety: nothing may keep sounding after we stop.
    let released = player.withLock { $0.allOff(midi: midi) }
    out("Stopped: released \(released) still-held note(s) with note-off.")
}

out("")
out("===== SUMMARY =====")
if shapeMode {
    if multiFingerMode { summarizeMultiFinger() } else if pressureMode { summarizePressure() } else { summarizeShapes() }
}
let snapshot = stats.withLock { $0 }
for d in devices {
    let key = UInt(bitPattern: d)
    let name = deviceNames[key] ?? "?"
    guard let s = snapshot[key], s.frames > 0 else {
        out("\(name): no frames received")
        continue
    }
    let span = s.lastTimestamp - s.firstTimestamp
    let hz = span > 0 ? Double(s.frames - 1) / span : 0
    let contactHz = s.contactIntervals > 0 ? Double(s.contactIntervals) / s.contactIntervalSum : 0
    out("\(name): frames=\(s.frames) withTouches=\(s.framesWithTouches) avgRate≈\(Int(hz.rounded())) Hz "
        + "rateWhileTouching≈\(Int(contactHz.rounded())) Hz maxFingers=\(s.maxFingers)")
    if s.framesWithTouches > 0 {
        out(String(format: "  x %.3f…%.3f  y %.3f…%.3f  z %.3f…%.3f  states %@",
                   s.minX, s.maxX, s.minY, s.maxY, s.minZ, s.maxZ,
                   s.states.sorted().map(String.init).joined(separator: ",")))
    }
}

if midiMode {
    let p = player.withLock { $0 }
    func pct(_ v: [Double], _ q: Double) -> Double { v[min(v.count - 1, Int(Double(v.count) * q))] * 1000 }
    if p.processing.isEmpty {
        out("MIDI: no notes played")
    } else {
        let proc = p.processing.sorted()
        // The device clock may run at a slightly different rate than the host clock,
        // which makes the offset drift linearly. Fit offset = a + b*host and use the
        // residuals, so drift is not mistaken for jitter.
        let n = Double(p.hostTimes.count)
        let mx = p.hostTimes.reduce(0, +) / n, my = p.clockOffsets.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (x, y) in zip(p.hostTimes, p.clockOffsets) { sxy += (x - mx) * (y - my); sxx += (x - mx) * (x - mx) }
        let slope = sxx > 0 ? sxy / sxx : 0
        let residuals = zip(p.hostTimes, p.clockOffsets).map { x, y in y - (my + slope * (x - mx)) }
        let minResidual = residuals.min()!
        let jitter = residuals.map { $0 - minResidual }.sorted()
        let rawMin = p.clockOffsets.min()!
        let raw = p.clockOffsets.map { $0 - rawMin }.sorted()
        out(String(format: "      Clock drift device vs host: %.0f ppm (%.2f ms per second)", slope * 1e6, slope * 1000))
        out(String(format: "      Raw offset spread (incl. drift): median %.2f ms, worst %.2f ms",
                   pct(raw, 0.5), raw.last! * 1000))
        out(String(format: "MIDI: %d notes. Our code (callback→send): median %.3f ms, worst %.3f ms",
                   p.notesPlayed, pct(proc, 0.5), proc.last! * 1000))
        out(String(format: "      Arrival jitter (drift removed): median %.2f ms, p95 %.2f ms, worst %.2f ms",
                   pct(jitter, 0.5), pct(jitter, 0.95), jitter.last! * 1000))
    }
}
try? logHandle?.close()
