// Engine: pure, hardware-free logic. Touch frames + layout in, MIDI events out.
import LayoutModel
import TouchInput

public enum MidiEvent: Sendable, Equatable {
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8)
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    /// Channel pressure (aftertouch for the whole channel).
    case channelPressure(channel: UInt8, value: UInt8)
    /// Polyphonic key pressure (aftertouch for one note).
    case polyPressure(channel: UInt8, note: UInt8, value: UInt8)
    /// Pitch bend, 14 bit (8192 = centre).
    case pitchBend(channel: UInt8, value: UInt16)
}

/// One cell of a note zone (for lighting it up in the overlay).
public struct CellRef: Hashable, Sendable {
    public var zone: Int
    public var column: Int
    public var row: Int
    public init(zone: Int, column: Int, row: Int) { self.zone = zone; self.column = column; self.row = row }
}

/// A control change number on a channel.
public struct ControlKey: Hashable, Sendable {
    public var channel: UInt8
    public var controller: UInt8
    public init(channel: UInt8, controller: UInt8) { self.channel = channel; self.controller = controller }
}

/// Turns successive touch frames into MIDI events according to a `Layout`.
/// - Note cells: a finger plays the note of the cell it landed on and keeps it
///   until it lifts (no glide).
/// - Sliders / XY pads: a finger controls the zone it landed on, also when it
///   slides out of it (the value is clamped); a CC is sent only when it changes.
public struct Engine: Sendable {
    public private(set) var layout: Layout

    private enum Binding: Sendable {
        case note(CellRef, channel: UInt8, note: UInt8)
        case control(zone: Int)
        /// Landed outside every zone: does nothing until it lifts.
        case nothing
    }

    /// Finger id → what the finger is doing.
    private var bindings: [Int: Binding] = [:]
    /// Last value sent per controller (kept across fingers, like a real fader).
    public private(set) var controlValues: [ControlKey: UInt8] = [:]

    /// The part of the surface a fingertip's centre can actually reach. Near the
    /// physical edge the finger hits the trackpad's rim first: the owner could only
    /// get a full-height slider to ≈116–117 of 127 (2026-12-04), i.e. ≈ 0.91 of the
    /// height. Sliders and XY pads therefore reach their end values already at this
    /// boundary wherever they touch the surface edge. Vertical margin from that
    /// observation; the horizontal one (≈ 10 mm, like vertically) is a guess.
    public var reach: ZoneFrame
    public static let defaultReach = ZoneFrame(x: 0.065, y: 0.09, width: 0.87, height: 0.82)

    /// Velocity from force; nil = the fixed velocity set in the layout's zones.
    public var dynamics: Dynamics?
    /// Becomes true once the device has reported any force. Until then (and forever on
    /// devices without force sensing, e.g. a mechanical MacBook trackpad) notes use the
    /// layout's fixed velocity instead of the quietest one.
    public private(set) var sawForce = false

    /// Aftertouch from the force of held notes; nil = off.
    public var aftertouch: Aftertouch? {
        didSet { if aftertouch?.mode != oldValue?.mode { pressures.removeAll(); channelPressures.removeAll() } }
    }
    /// Finger id → last pressure sent (polyphonic) or computed (channel) for its note.
    private var pressures: [Int: UInt8] = [:]
    /// Channel → last channel pressure sent.
    private var channelPressures: [UInt8: UInt8] = [:]

    /// MPE for every layout (a setting of the whole app, like on MPE hardware): every note
    /// on its own channel (2–16) with its own bend, slide and pressure; sliders and XY pads
    /// on channel 1; zone channels unused. Change it with `setMPE`.
    public private(set) var mpe = false

    /// Switches MPE on or off; returns note-offs (and, when turning it off, the message
    /// that ends the MPE zone in the synth).
    public mutating func setMPE(_ on: Bool) -> [MidiEvent] {
        guard on != mpe else { return [] }
        var events = releaseAll()
        if mpe { events += MPE.off() }
        mpe = on
        return events
    }

    /// MPE pressure: force → 0…127 (the mode is not used). nil = no pressure in MPE.
    public var mpePressure: Aftertouch?
    /// MPE notes by finger id.
    private var voices: [Int: MPEVoice] = [:]
    /// Member channel → when it was last freed (oldest free channel is used next).
    private var channelFreed: [UInt8: Int] = [:]
    private var clock = 0
    /// The MPE configuration has been sent since the layout was set / playing started.
    private var mpeAnnounced = false

    /// The velocity of a note started by `t` (zone's fixed velocity as the fallback).
    func velocity(_ t: Touch, fixed: UInt8) -> UInt8 {
        guard let dynamics, sawForce else { return fixed }
        return dynamics.velocity(force: t.force)
    }

    public init(layout: Layout, reach: ZoneFrame = Engine.defaultReach) {
        self.layout = layout
        self.reach = reach
    }

    /// A control zone's frame, with edges on the surface boundary pulled in to `reach`.
    public func controlFrame(_ f: ZoneFrame) -> ZoneFrame {
        let eps = 1e-6
        var minX = f.x, maxX = f.x + f.width, minY = f.y, maxY = f.y + f.height
        if minX <= eps { minX = max(minX, reach.x) }
        if maxX >= 1 - eps { maxX = min(maxX, reach.x + reach.width) }
        if minY <= eps { minY = max(minY, reach.y) }
        if maxY >= 1 - eps { maxY = min(maxY, reach.y + reach.height) }
        guard minX != f.x || minY != f.y || maxX != f.x + f.width || maxY != f.y + f.height,
              maxX > minX, maxY > minY else { return f }
        return ZoneFrame(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Note cells currently sounding.
    public var litCells: Set<CellRef> {
        Set(bindings.values.compactMap { if case let .note(cell, _, _) = $0 { cell } else { nil } })
    }

    /// Notes currently sounding (finger id → note).
    public var soundingNotes: [Int: UInt8] {
        bindings.compactMapValues { if case let .note(_, _, note) = $0 { note } else { nil } }
    }

    /// Processes one frame (all touches currently reported by the device).
    public mutating func process(_ touches: [Touch]) -> [MidiEvent] {
        var events: [MidiEvent] = []
        var down = Set<Int>()
        if !sawForce, touches.contains(where: { $0.force > 0 }) { sawForce = true }
        if mpe, !mpeAnnounced, touches.contains(where: \.isDown) {
            mpeAnnounced = true
            events += MPE.configuration()
        }
        for t in touches where t.isDown {
            down.insert(t.id)
            if let binding = bindings[t.id] {
                switch binding {
                case let .control(zone): events += control(zone: zone, x: t.x, y: t.y)
                case let .note(_, channel, note):
                    if voices[t.id] != nil { events += followVoice(finger: t.id, t) }
                    else { events += pressure(finger: t.id, force: t.force, channel: channel, note: note) }
                case .nothing: break
                }
                continue
            }
            guard let index = layout.zoneIndex(atX: t.x, y: t.y) else {
                bindings[t.id] = .nothing
                continue
            }
            let zone = layout.zones[index]
            switch zone.kind {
            case .notes(let notes):
                let p = zone.frame.local(x: t.x, y: t.y)
                let (column, row) = notes.cell(localX: p.x, localY: p.y)
                let note = notes.note(column: column, row: row)
                let cell = CellRef(zone: index, column: column, row: row)
                if mpe {
                    let cw = zone.frame.width / Double(max(1, notes.columns))
                    let ch = zone.frame.height / Double(max(1, notes.rows))
                    let low = zone.frame.y + Double(row) * ch
                    events += startVoice(finger: t.id, t, cell: cell, note: note,
                                         semitonesPerX: 12 / Double(notes.scale.steps.count) / max(cw, 1e-9),
                                         slide: (low, low + ch), velocity: velocity(t, fixed: notes.velocity))
                    continue
                }
                bindings[t.id] = .note(cell, channel: notes.channel, note: note)
                events.append(.noteOn(channel: notes.channel, note: note, velocity: velocity(t, fixed: notes.velocity)))
                events += pressure(finger: t.id, force: t.force, channel: notes.channel, note: note)
            case .keyboard(let keyboard):
                let p = zone.frame.local(x: t.x, y: t.y)
                guard let key = keyboard.key(localX: p.x, localY: p.y) else {
                    bindings[t.id] = .nothing
                    continue
                }
                // Lit key: column = MIDI note, row 0.
                let cell = CellRef(zone: index, column: Int(key.note), row: 0)
                if mpe {
                    // One octave = 7 white keys = 12 semitones.
                    let white = zone.frame.width / Double(max(1, keyboard.octaves) * 7 + 1)
                    let low = zone.frame.y + key.frame.y * zone.frame.height
                    events += startVoice(finger: t.id, t, cell: cell, note: key.note,
                                         semitonesPerX: 12 / (7 * max(white, 1e-9)),
                                         slide: (low, low + key.frame.height * zone.frame.height),
                                         velocity: velocity(t, fixed: keyboard.velocity))
                    continue
                }
                bindings[t.id] = .note(cell, channel: keyboard.channel, note: key.note)
                events.append(.noteOn(channel: keyboard.channel, note: key.note, velocity: velocity(t, fixed: keyboard.velocity)))
                events += pressure(finger: t.id, force: t.force, channel: keyboard.channel, note: key.note)
            case .slider, .xyPad:
                bindings[t.id] = .control(zone: index)
                events += control(zone: index, x: t.x, y: t.y)
            }
        }
        // Sorted so the output order is deterministic (tests, logs).
        for id in bindings.keys.sorted() where !down.contains(id) {
            if case let .note(_, channel, note) = bindings.removeValue(forKey: id) {
                if voices.removeValue(forKey: id) != nil {
                    clock += 1
                    channelFreed[channel] = clock
                } else if let last = pressures.removeValue(forKey: id), last > 0, aftertouch?.mode == .polyphonic {
                    events.append(.polyPressure(channel: channel, note: note, value: 0))
                }
                events.append(.noteOff(channel: channel, note: note))
            }
        }
        events += channelPressureUpdates()
        return events
    }

    // MARK: MPE

    /// The free member channel freed longest ago (or, if all 15 are busy, the oldest note's).
    private func freeMemberChannel() -> UInt8 {
        let busy = Set(voices.values.map(\.channel))
        let free = MPE.memberChannels.filter { !busy.contains($0) }
        return free.min { (channelFreed[$0] ?? 0) < (channelFreed[$1] ?? 0) } ?? MPE.memberChannels[0]
    }

    /// Bend 0, slide and pressure first (MPE: per-note state before the note-on), then the note.
    private mutating func startVoice(finger: Int, _ t: Touch, cell: CellRef, note: UInt8, semitonesPerX: Double,
                                     slide: (Double, Double), velocity: UInt8) -> [MidiEvent] {
        var v = MPEVoice(channel: freeMemberChannel(), landX: t.x, semitonesPerX: semitonesPerX,
                         slideLow: slide.0, slideHigh: slide.1)
        v.slide = v.slideValue(y: t.y)
        v.pressure = sawForce ? (mpePressure?.value(force: t.force) ?? 0) : 0
        voices[finger] = v
        bindings[finger] = .note(cell, channel: v.channel, note: note)
        return [.pitchBend(channel: v.channel, value: 8192),
                .controlChange(channel: v.channel, controller: 74, value: v.slide),
                .channelPressure(channel: v.channel, value: v.pressure),
                .noteOn(channel: v.channel, note: note, velocity: velocity)]
    }

    /// A held MPE note: bend, slide and pressure when they change.
    private mutating func followVoice(finger: Int, _ t: Touch) -> [MidiEvent] {
        guard var v = voices[finger] else { return [] }
        var events: [MidiEvent] = []
        let bend = v.bendValue(x: t.x)
        if bend != v.bend { v.bend = bend; events.append(.pitchBend(channel: v.channel, value: bend)) }
        let slide = v.slideValue(y: t.y)
        if slide != v.slide { v.slide = slide; events.append(.controlChange(channel: v.channel, controller: 74, value: slide)) }
        if sawForce, let p = mpePressure?.value(force: t.force), p != v.pressure {
            v.pressure = p
            events.append(.channelPressure(channel: v.channel, value: p))
        }
        voices[finger] = v
        return events
    }

    /// Polyphonic: sends the held note's pressure when it changes. Channel: only records it
    /// (`channelPressureUpdates` sends the firmest per channel at the end of the frame).
    private mutating func pressure(finger: Int, force: Double, channel: UInt8, note: UInt8) -> [MidiEvent] {
        guard let aftertouch, sawForce, !mpe else { return [] }
        let value = aftertouch.value(force: force)
        let last = pressures[finger]
        pressures[finger] = value
        guard aftertouch.mode == .polyphonic, value != (last ?? 0) else { return [] }
        return [.polyPressure(channel: channel, note: note, value: value)]
    }

    /// Channel mode: per channel the firmest held note; 0 when its last note is released.
    private mutating func channelPressureUpdates() -> [MidiEvent] {
        guard aftertouch?.mode == .channel, !mpe else { return [] }
        var firmest: [UInt8: UInt8] = [:]
        for (finger, binding) in bindings {
            guard case let .note(_, channel, _) = binding else { continue }
            firmest[channel] = max(firmest[channel] ?? 0, pressures[finger] ?? 0)
        }
        var events: [MidiEvent] = []
        for channel in Set(firmest.keys).union(channelPressures.keys).sorted() {
            let value = firmest[channel] ?? 0
            guard value != (channelPressures[channel] ?? 0) else { continue }
            channelPressures[channel] = value == 0 ? nil : value
            events.append(.channelPressure(channel: channel, value: value))
        }
        return events
    }

    private mutating func control(zone index: Int, x: Double, y: Double) -> [MidiEvent] {
        let zone = layout.zones[index]
        let p = controlFrame(zone.frame).local(x: x, y: y)
        switch zone.kind {
        case .slider(let s):
            return set(ControlKey(channel: mpe ? MPE.managerChannel : s.channel, controller: s.controller),
                       s.value(localX: p.x, localY: p.y))
        case .xyPad(let pad):
            let v = pad.values(localX: p.x, localY: p.y)
            let ch = mpe ? MPE.managerChannel : pad.channel
            return set(ControlKey(channel: ch, controller: pad.controllerX), v.x)
                + set(ControlKey(channel: ch, controller: pad.controllerY), v.y)
        case .notes, .keyboard:
            return []
        }
    }

    private mutating func set(_ key: ControlKey, _ value: UInt8) -> [MidiEvent] {
        guard controlValues[key] != value else { return [] }
        controlValues[key] = value
        return [.controlChange(channel: key.channel, controller: key.controller, value: value)]
    }

    /// Note-off for everything still sounding (deactivate, device loss, quit).
    public mutating func releaseAll() -> [MidiEvent] {
        let events = bindings.keys.sorted().compactMap { id -> MidiEvent? in
            if case let .note(_, channel, note) = bindings[id] { .noteOff(channel: channel, note: note) } else { nil }
        }
        bindings.removeAll()
        voices.removeAll()
        mpeAnnounced = false           // announced again when playing starts
        pressures.removeAll()
        let resets = channelPressures.keys.sorted().map { MidiEvent.channelPressure(channel: $0, value: 0) }
        channelPressures.removeAll()
        return events + resets
    }

    /// Switches to another layout; returns note-offs for what was sounding.
    public mutating func setLayout(_ newLayout: Layout) -> [MidiEvent] {
        let events = releaseAll()
        layout = newLayout
        return events
    }
}
