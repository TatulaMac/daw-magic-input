// LayoutModel: what the touch surface is divided into. Pure data, saved as JSON.
//
// Coordinates are those of the touch surface: 0…1 on both axes, origin at the
// BOTTOM-LEFT, y grows upward (the same as touches from TouchInput).
//
// Overlap rule: zones later in `zones` lie on top. A finger belongs to the topmost
// zone under the point where it LANDED and stays with that zone until it lifts.
// A finger that lands outside every zone does nothing until it lifts.

/// A rectangle on the touch surface (normalized, origin bottom-left).
public struct ZoneFrame: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public static let full = ZoneFrame(x: 0, y: 0, width: 1, height: 1)

    /// Edges count as inside; where two zones share an edge the upper one wins.
    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= x + width && py >= y && py <= y + height
    }

    /// The point in this frame's own 0…1 coordinates, clamped to the frame.
    public func local(x px: Double, y py: Double) -> (x: Double, y: Double) {
        func f(_ v: Double, _ origin: Double, _ size: Double) -> Double {
            size > 0 ? min(1, max(0, (v - origin) / size)) : 0
        }
        return (f(px, x, width), f(py, y, height))
    }
}

/// Which notes the columns of a note zone walk through.
public enum Scale: String, Codable, Sendable, CaseIterable {
    case chromatic, major, naturalMinor, majorPentatonic, minorPentatonic

    /// Semitones above the root within one octave.
    public var steps: [Int] {
        switch self {
        case .chromatic: Array(0..<12)
        case .major: [0, 2, 4, 5, 7, 9, 11]
        case .naturalMinor: [0, 2, 3, 5, 7, 8, 10]
        case .majorPentatonic: [0, 2, 4, 7, 9]
        case .minorPentatonic: [0, 3, 5, 7, 10]
        }
    }

    /// Semitones above the root for scale degree `degree` (0 = root), across octaves.
    public func offset(degree: Int) -> Int {
        let s = steps
        let d = max(0, degree)
        return (d / s.count) * 12 + s[d % s.count]
    }
}

/// A grid of note cells. Columns walk the scale left→right; each row up adds
/// `rowInterval` semitones. A 1 × 1 zone is a single key (used by the piano preset).
public struct NotesZone: Codable, Sendable, Equatable {
    public var columns: Int
    public var rows: Int
    /// MIDI note of the bottom-left cell (60 = C4 in the convention used here, 48 = C3).
    public var baseNote: Int
    public var scale: Scale
    public var rowInterval: Int
    /// MIDI channel 0…15 (shown to people as 1…16).
    public var channel: UInt8
    public var velocity: UInt8

    public init(columns: Int, rows: Int, baseNote: Int, scale: Scale = .chromatic,
                rowInterval: Int = 12, channel: UInt8 = 0, velocity: UInt8 = 100) {
        self.columns = columns; self.rows = rows; self.baseNote = baseNote; self.scale = scale
        self.rowInterval = rowInterval; self.channel = channel; self.velocity = velocity
    }

    /// Cell under a point given in the zone's own 0…1 coordinates.
    public func cell(localX: Double, localY: Double) -> (column: Int, row: Int) {
        let cols = max(1, columns), rws = max(1, rows)
        return (min(cols - 1, max(0, Int(localX * Double(cols)))),
                min(rws - 1, max(0, Int(localY * Double(rws)))))
    }

    /// MIDI note of a cell, clamped to 0…127.
    public func note(column: Int, row: Int) -> UInt8 {
        UInt8(min(127, max(0, baseNote + row * rowInterval + scale.offset(degree: column))))
    }
}

public enum SliderOrientation: String, Codable, Sendable {
    case horizontal, vertical
}

/// A fader that sends one control change (CC). The value follows the finger's
/// position along the slider (bottom/left = `minValue`).
public struct SliderZone: Codable, Sendable, Equatable {
    public var orientation: SliderOrientation
    public var channel: UInt8
    public var controller: UInt8
    public var minValue: UInt8
    public var maxValue: UInt8

    public init(orientation: SliderOrientation = .vertical, channel: UInt8 = 0, controller: UInt8,
                minValue: UInt8 = 0, maxValue: UInt8 = 127) {
        self.orientation = orientation; self.channel = channel; self.controller = controller
        self.minValue = minValue; self.maxValue = maxValue
    }

    public func value(localX: Double, localY: Double) -> UInt8 {
        let f = orientation == .vertical ? localY : localX
        return UInt8(min(127, max(0, (Double(minValue) + f * (Double(maxValue) - Double(minValue))).rounded())))
    }

    /// Where a value sits along the slider, 0…1 (for drawing).
    public func fraction(of value: UInt8) -> Double {
        guard maxValue != minValue else { return 0 }
        return min(1, max(0, (Double(value) - Double(minValue)) / (Double(maxValue) - Double(minValue))))
    }
}

/// A two-dimensional pad: x sends one CC, y another (full range 0…127).
public struct XYPadZone: Codable, Sendable, Equatable {
    public var channel: UInt8
    public var controllerX: UInt8
    public var controllerY: UInt8

    public init(channel: UInt8 = 0, controllerX: UInt8, controllerY: UInt8) {
        self.channel = channel; self.controllerX = controllerX; self.controllerY = controllerY
    }

    public func values(localX: Double, localY: Double) -> (x: UInt8, y: UInt8) {
        (UInt8((localX * 127).rounded()), UInt8((localY * 127).rounded()))
    }
}

/// A piano-style keyboard: white keys over the whole height, black keys on the far
/// part (towards the top of the surface), lying on top of the white keys. One zone,
/// so the editor moves and resizes it as a whole. It starts and ends on a C.
public struct KeyboardZone: Codable, Sendable, Equatable {
    /// MIDI note of the lowest key; should be a C (48 = C3).
    public var lowestNote: Int
    public var octaves: Int
    public var channel: UInt8
    public var velocity: UInt8

    public init(lowestNote: Int = 48, octaves: Int = 2, channel: UInt8 = 0, velocity: UInt8 = 100) {
        self.lowestNote = lowestNote; self.octaves = octaves; self.channel = channel; self.velocity = velocity
    }

    public struct Key: Sendable, Equatable {
        public var note: UInt8
        public var isBlack: Bool
        /// In the zone's own 0…1 coordinates (origin bottom-left).
        public var frame: ZoneFrame
    }

    /// Share of the height covered by black keys, and their width relative to a white key.
    public static let blackHeight = 0.55
    public static let blackWidth = 0.6

    /// White keys first, then black keys (which lie on top).
    public var keys: [Key] {
        let whiteSteps = [0, 2, 4, 5, 7, 9, 11]
        let whiteCount = max(1, octaves) * 7 + 1               // ends on a C
        let w = 1 / Double(whiteCount)
        var white: [Key] = []
        var black: [Key] = []
        func note(_ n: Int) -> UInt8 { UInt8(min(127, max(0, n))) }
        for i in 0..<whiteCount {
            let n = lowestNote + (i / 7) * 12 + whiteSteps[i % 7]
            white.append(Key(note: note(n), isBlack: false, frame: ZoneFrame(x: Double(i) * w, y: 0, width: w, height: 1)))
            // A black key follows C, D, F, G and A (not E, B, and not the last key).
            if [0, 1, 3, 4, 5].contains(i % 7) && i < whiteCount - 1 {
                let bw = w * Self.blackWidth
                black.append(Key(note: note(n + 1), isBlack: true,
                                 frame: ZoneFrame(x: Double(i + 1) * w - bw / 2, y: 1 - Self.blackHeight,
                                                  width: bw, height: Self.blackHeight)))
            }
        }
        return white + black
    }

    /// The key under a point in the zone's own coordinates (black keys win).
    public func key(localX: Double, localY: Double) -> Key? {
        let k = keys
        return k.last(where: { $0.isBlack && $0.frame.contains(x: localX, y: localY) })
            ?? k.first(where: { !$0.isBlack && $0.frame.contains(x: localX, y: localY) })
            ?? k.first(where: { !$0.isBlack && localX >= $0.frame.x && localX <= $0.frame.x + $0.frame.width })
    }
}

public enum ZoneKind: Sendable, Equatable {
    case notes(NotesZone)
    case keyboard(KeyboardZone)
    case slider(SliderZone)
    case xyPad(XYPadZone)
}

/// One area of the surface. In JSON the kind's fields sit next to "type":
/// `{"type": "slider", "frame": {...}, "controller": 74, ...}`.
public struct Zone: Codable, Sendable, Equatable {
    public var name: String?
    public var frame: ZoneFrame
    public var kind: ZoneKind

    public init(name: String? = nil, frame: ZoneFrame, kind: ZoneKind) {
        self.name = name; self.frame = frame; self.kind = kind
    }

    private enum CodingKeys: String, CodingKey { case name, frame, type }
    private enum KindType: String, Codable { case notes, keyboard, slider, xyPad }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        frame = try c.decode(ZoneFrame.self, forKey: .frame)
        switch try c.decode(KindType.self, forKey: .type) {
        case .notes: kind = .notes(try NotesZone(from: decoder))
        case .keyboard: kind = .keyboard(try KeyboardZone(from: decoder))
        case .slider: kind = .slider(try SliderZone(from: decoder))
        case .xyPad: kind = .xyPad(try XYPadZone(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch kind {
        case .notes(let z): try z.encode(to: encoder)
        case .keyboard(let z): try z.encode(to: encoder)
        case .slider(let z): try z.encode(to: encoder)
        case .xyPad(let z): try z.encode(to: encoder)
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(frame, forKey: .frame)
        let type: KindType = switch kind {
        case .notes: .notes
        case .keyboard: .keyboard
        case .slider: .slider
        case .xyPad: .xyPad
        }
        try c.encode(type, forKey: .type)
    }
}

public enum LayoutError: Error, Equatable {
    /// The file was written by a newer version of the app.
    case unsupportedSchemaVersion(Int)
}

public struct Layout: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var name: String
    /// Bottom to top: later zones lie on top of earlier ones.
    public var zones: [Zone]
    public init(name: String, zones: [Zone]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.name = name
        self.zones = zones
    }

    public static let empty = Layout(name: "", zones: [])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw LayoutError.unsupportedSchemaVersion(schemaVersion)
        }
        name = try c.decode(String.self, forKey: .name)
        zones = try c.decode([Zone].self, forKey: .zones)
    }

    /// Index of the topmost zone containing the point, or nil.
    public func zoneIndex(atX x: Double, y: Double) -> Int? {
        zones.indices.last { zones[$0].frame.contains(x: x, y: y) }
    }
}
