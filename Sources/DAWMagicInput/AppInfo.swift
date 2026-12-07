// The product name shown to people lives here (and in Package.swift / build.sh).
// Chosen by the owner 2026-12-05.
import Foundation

enum AppInfo {
    static let name = "DAW Magic Input"
    /// Name of the virtual MIDI input that DAWs show.
    static let midiSourceName = name
    /// The public repository (source, releases, issues).
    static let repositoryURL = URL(string: "https://github.com/TatulaMac/daw-magic-input")!
}
