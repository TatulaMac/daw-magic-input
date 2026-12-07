// M0 spike, step 2: one touch -> one MIDI note on a CoreMIDI virtual source.
import CMultitouch
import CoreMIDI
import Foundation
import Synchronization

/// Virtual MIDI source that DAWs see as an input device.
final class MidiSource: @unchecked Sendable {
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()

    init?(name: String) {
        guard MIDIClientCreateWithBlock(name as CFString, &client, nil) == noErr,
              MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source) == noErr
        else { return nil }
    }

    /// Sends one MIDI 1.0 channel-voice message wrapped in a Universal MIDI Packet.
    func send(status: UInt8, data1: UInt8, data2: UInt8) {
        let word: UInt32 = (0x2 << 28) | (UInt32(status) << 16) | (UInt32(data1) << 8) | UInt32(data2)
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        var w = word
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &w)
        MIDIReceivedEventList(source, &list)
    }

    func noteOn(_ note: UInt8, velocity: UInt8, channel: UInt8 = 0) { send(status: 0x90 | channel, data1: note, data2: velocity) }
    func noteOff(_ note: UInt8, channel: UInt8 = 0) { send(status: 0x80 | channel, data1: note, data2: 0) }
}

/// Converts touch frames into note on/off. Each finger plays one note chosen by
/// its position: 12 columns (chromatic) x 2 rows -> C3 (48) ... B4 (71).
struct NotePlayer {
    var active: [Int32: UInt8] = [:]       // finger identifier -> sounding note
    var processing: [Double] = []          // seconds from callback entry to MIDI send
    var clockOffsets: [Double] = []        // host time at callback minus touch timestamp
    var hostTimes: [Double] = []           // host time at callback, same index
    var notesPlayed = 0

    static func note(x: Float, y: Float) -> UInt8 {
        let col = min(11, max(0, Int(x * 12)))
        let row = y >= 0.5 ? 1 : 0
        return UInt8(48 + row * 12 + col)
    }

    /// Returns log lines describing what was sent.
    mutating func handle(_ touches: UnsafeBufferPointer<MTTouch>, midi: MidiSource, now: Double) -> [String] {
        var lines: [String] = []
        var seen = Set<Int32>()
        for t in touches {
            let down = t.state == 3 || t.state == 4   // make touch / touching
            guard down else { continue }
            seen.insert(t.identifier)
            if active[t.identifier] == nil {
                let n = Self.note(x: t.normalized.position.x, y: t.normalized.position.y)
                midi.noteOn(n, velocity: 100)
                active[t.identifier] = n
                notesPlayed += 1
                let sentAt = machSeconds()
                processing.append(sentAt - now)
                clockOffsets.append(now - t.timestamp)
                hostTimes.append(now)
                lines.append(String(format: "NOTE ON  %3d (finger #%d)  callback->send %.3f ms  host=%.4f offset=%.4f",
                                    n, t.identifier, (sentAt - now) * 1000, now, now - t.timestamp))
            }
        }
        for (id, n) in active where !seen.contains(id) {
            midi.noteOff(n)
            active[id] = nil
            lines.append(String(format: "NOTE OFF %3d (finger #%d)", n, id))
        }
        return lines
    }

    /// Returns how many notes were still sounding.
    mutating func allOff(midi: MidiSource) -> Int {
        for n in active.values { midi.noteOff(n) }
        defer { active.removeAll() }
        return active.count
    }
}

/// Host time in seconds. NOTE (measured 2026-12-03): MTTouch.timestamp is NOT on this
/// clock for the Bluetooth Magic Trackpad (offset ≈ 34 000 s, not sleep time), so it is
/// only used for jitter: offset minus the smallest offset seen.
func machSeconds() -> Double {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(mach_absolute_time()) * Double(info.numer) / Double(info.denom) / 1e9
}
