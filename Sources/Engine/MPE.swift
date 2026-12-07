// MPE — MIDI Polyphonic Expression (owner, 2026-12-05). A per-layout option.
// Every sounding note gets its own MIDI channel (lower zone: manager channel 1,
// member channels 2–16), so each finger can bend, slide and press on its own:
//   - sliding sideways  → pitch bend of that note (relative to where it landed;
//                          one cell / key width ≈ one semitone, small dead zone),
//   - sliding up/down    → CC 74 ("slide"/"timbre"), the position on the cell or key,
//   - pressing harder    → channel pressure on the note's channel.
// Bend range: the MPE default of ±48 semitones, also announced to the synth.
import LayoutModel

public enum MPE {
    /// Manager channel (channel 1) and member channels (2…16), 0-based.
    public static let managerChannel: UInt8 = 0
    public static let memberChannels: [UInt8] = Array(1...15)
    public static let bendRange = 48.0
    /// Sideways movement (in semitones) ignored before bending starts, so a finger
    /// that only wobbles stays in tune.
    public static let deadZone = 0.15

    /// RPN messages: lower zone with 15 member channels, ±48 semitones on the members.
    public static func configuration() -> [MidiEvent] {
        rpn(channel: managerChannel, number: 6, value: UInt8(memberChannels.count))
            + memberChannels.flatMap { rpn(channel: $0, number: 0, value: UInt8(bendRange)) }
    }

    /// Turns the zone off again (when a non-MPE layout takes over).
    public static func off() -> [MidiEvent] { rpn(channel: managerChannel, number: 6, value: 0) }

    static func rpn(channel: UInt8, number: UInt8, value: UInt8) -> [MidiEvent] {
        [.controlChange(channel: channel, controller: 101, value: 0),
         .controlChange(channel: channel, controller: 100, value: number),
         .controlChange(channel: channel, controller: 6, value: value),
         .controlChange(channel: channel, controller: 38, value: 0),
         .controlChange(channel: channel, controller: 101, value: 127),   // RPN null
         .controlChange(channel: channel, controller: 100, value: 127)]
    }

    /// 14-bit pitch bend for a bend in semitones (8192 = none).
    public static func bendValue(semitones: Double) -> UInt16 {
        UInt16(min(16383, max(0, (8192 + semitones / bendRange * 8192).rounded())))
    }

    /// Semitones from a sideways movement given in "notes" (1 = one cell / semitone),
    /// with the dead zone: nothing inside it, then catching up so one full cell is
    /// still exactly one semitone.
    public static func bend(notes d: Double) -> Double {
        let a = abs(d)
        guard a > deadZone else { return 0 }
        let s = a >= 1 ? a : (a - deadZone) / (1 - deadZone)
        return d < 0 ? -s : s
    }
}

/// One MPE note: everything needed to follow its finger.
struct MPEVoice: Sendable {
    var channel: UInt8
    var landX: Double
    /// Semitones per unit of surface x (one cell / key width ≈ one semitone).
    var semitonesPerX: Double
    /// The surface y range of the cell or key (CC 74 0…127 over it).
    var slideLow: Double
    var slideHigh: Double
    var bend: UInt16 = 8192
    var slide: UInt8 = 0
    var pressure: UInt8 = 0

    func slideValue(y: Double) -> UInt8 {
        let span = max(slideHigh - slideLow, 1e-9)
        return UInt8((min(max((y - slideLow) / span, 0), 1) * 127).rounded())
    }

    func bendValue(x: Double) -> UInt16 {
        MPE.bendValue(semitones: MPE.bend(notes: (x - landX) * semitonesPerX))
    }
}
