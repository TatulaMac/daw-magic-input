import Foundation
import LayoutModel
@testable import Presets
import Testing

@Suite struct LayoutLibraryTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dmi-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func builtInsTakeTheFirstSlots() {
        let lib = LayoutLibrary(directory: tempDir())
        #expect(lib.entries.count == BuiltInPreset.allCases.count)
        #expect(lib.entry(forSlot: 0)?.id == "builtin:noteGrid")
        #expect(lib.shortcutSlot(of: "builtin:sliders") == 5)
        #expect(LayoutLibrary.digit(forSlot: 0) == "1")
        #expect(LayoutLibrary.digit(forSlot: 9) == "0")
    }

    @Test func arrangeKeepsSavedOrderAndAppendsNew() {
        let r = LayoutLibrary.arrange(saved: ["c", "gone", "a"], available: ["a", "b", "c", "d"])
        #expect(r == ["c", "a", "b", "d"])
    }

    @Test func hiddenLayoutsLoseTheirSlotAndOthersMoveUp() {
        var lib = LayoutLibrary(directory: tempDir())
        lib.setHidden("builtin:noteGrid", true)
        #expect(lib.shortcutSlot(of: "builtin:noteGrid") == nil)
        #expect(lib.entry(forSlot: 0)?.id == "builtin:noteGridAndXYPad")
    }

    @Test func moveChangesShortcuts() {
        var lib = LayoutLibrary(directory: tempDir())
        lib.move(fromOffsets: IndexSet(integer: 5), toOffset: 0)       // Sliders to the top
        #expect(lib.entry(forSlot: 0)?.id == "builtin:sliders")
        #expect(lib.entry(forSlot: 1)?.id == "builtin:noteGrid")
        lib.move(fromOffsets: IndexSet(integer: 0), toOffset: 6)       // and back to the end
        #expect(lib.order.last == "builtin:sliders")
    }

    @Test func duplicateRenameDeleteRoundTrip() throws {
        let dir = tempDir()
        var lib = LayoutLibrary(directory: dir)
        let copy = try lib.duplicate("builtin:keyboard", name: "My Keys")
        #expect(copy == "user:My Keys.json")
        #expect(lib.order[3] == copy)                                   // right after Keyboard
        #expect(lib.entry(id: copy)?.layout?.zones == BuiltInPreset.keyboard.layout.zones)
        let second = try lib.duplicate("builtin:keyboard", name: "My Keys")
        #expect(second == "user:My Keys 2.json")

        lib.setHidden(copy, true)
        let place = try #require(lib.order.firstIndex(of: copy))
        let renamed = try lib.rename(copy, to: "Bass / Lead")
        #expect(renamed == "user:Bass - Lead.json")
        #expect(lib.entry(id: renamed)?.layout?.name == "Bass / Lead")
        #expect(lib.hidden.contains(renamed))                            // stays hidden
        #expect(lib.order[place] == renamed)                            // keeps its place
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("My Keys.json").path))

        // A reloaded library (next launch) sees the same files in the saved order.
        let again = LayoutLibrary(directory: dir, order: lib.order, hidden: lib.hidden)
        #expect(again.order == lib.order)

        try lib.delete(renamed)
        #expect(lib.entry(id: renamed) == nil)
        #expect(lib.entries.count == BuiltInPreset.allCases.count + 1)
    }

    @Test func unreadableFileIsListedButNotShown() throws {
        let dir = tempDir()
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("Broken.json"))
        let lib = LayoutLibrary(directory: dir)
        let e = try #require(lib.entry(id: "user:Broken.json"))
        #expect(e.layout == nil && e.problem != nil)
        #expect(!lib.visible.contains(e))
    }
}
