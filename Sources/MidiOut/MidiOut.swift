// MidiOut: CoreMIDI virtual source with note-off safety.
import CoreMIDI
import Engine
import Synchronization

public enum MidiOutError: Error {
    case clientCreation(OSStatus)
    case sourceCreation(OSStatus)
}

/// A virtual MIDI source that DAWs see as an input. Tracks sounding notes so that
/// `allNotesOff()` can silence everything (no stuck notes).
public final class MidiOutput: Sendable {
    private let client: MIDIClientRef
    private let source: MIDIEndpointRef
    private let sounding = Mutex<Set<UInt16>>([])   // channel << 8 | note

    public init(name: String) throws {
        var client = MIDIClientRef()
        var status = MIDIClientCreateWithBlock(name as CFString, &client, nil)
        guard status == noErr else { throw MidiOutError.clientCreation(status) }
        var source = MIDIEndpointRef()
        status = MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source)
        guard status == noErr else { throw MidiOutError.sourceCreation(status) }
        self.client = client
        self.source = source
    }

    deinit {
        allNotesOff()
        MIDIEndpointDispose(source)
        MIDIClientDispose(client)
    }

    public func send(_ events: [MidiEvent]) {
        for e in events { send(e) }
    }

    public func send(_ event: MidiEvent) {
        switch event {
        case let .noteOn(ch, note, vel):
            sounding.withLock { _ = $0.insert(UInt16(ch) << 8 | UInt16(note)) }
            sendWord(status: 0x90 | (ch & 0x0F), data1: note & 0x7F, data2: vel & 0x7F)
        case let .noteOff(ch, note):
            sounding.withLock { _ = $0.remove(UInt16(ch) << 8 | UInt16(note)) }
            sendWord(status: 0x80 | (ch & 0x0F), data1: note & 0x7F, data2: 0)
        case let .controlChange(ch, controller, value):
            sendWord(status: 0xB0 | (ch & 0x0F), data1: controller & 0x7F, data2: value & 0x7F)
        case let .channelPressure(ch, value):
            sendWord(status: 0xD0 | (ch & 0x0F), data1: value & 0x7F, data2: 0)
        case let .pitchBend(ch, value):
            sendWord(status: 0xE0 | (ch & 0x0F), data1: UInt8(value & 0x7F), data2: UInt8((value >> 7) & 0x7F))
        case let .polyPressure(ch, note, value):
            sendWord(status: 0xA0 | (ch & 0x0F), data1: note & 0x7F, data2: value & 0x7F)
        }
    }

    /// Note-off for every note we started, then "All Notes Off" (CC 123) on those channels.
    public func allNotesOff() {
        let notes = sounding.withLock { s in defer { s.removeAll() }; return s }
        var channels = Set<UInt8>()
        for key in notes {
            let ch = UInt8(key >> 8), note = UInt8(key & 0xFF)
            channels.insert(ch)
            sendWord(status: 0x80 | ch, data1: note, data2: 0)
        }
        for ch in channels {
            sendWord(status: 0xD0 | ch, data1: 0, data2: 0)      // no pressure left behind
            sendWord(status: 0xE0 | ch, data1: 0, data2: 0x40)   // pitch bend centre
            sendWord(status: 0xB0 | ch, data1: 123, data2: 0)
        }
    }

    /// One MIDI 1.0 channel-voice message as a Universal MIDI Packet (group 0).
    private func sendWord(status: UInt8, data1: UInt8, data2: UInt8) {
        var word: UInt32 = (0x2 << 28) | (UInt32(status) << 16) | (UInt32(data1) << 8) | UInt32(data2)
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
        MIDIReceivedEventList(source, &list)
    }
}
