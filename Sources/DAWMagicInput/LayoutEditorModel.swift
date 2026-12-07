// The layout being edited. Every change is saved at once (no Save button, like Notes
// or Freeform) and can be undone. Built-in layouts are never changed: the first change
// makes the user's own copy, and the editor goes on with that copy.
import Foundation
import LayoutModel
import Observation
import Presets

@MainActor @Observable
final class LayoutEditorModel {
    /// The layout's id in the library (changes when a built-in becomes a copy, or on rename).
    private(set) var entryID: String
    private(set) var isBuiltIn: Bool
    private(set) var layout: Layout
    var selection: Int?
    /// Snap zones to a 24 × 24 grid while moving / resizing.
    var snap = true
    static let grid = 24
    var errorText: String?
    /// "No free space" message (add / duplicate found no room).
    var noSpace = false
    /// "Not enough room" message: a setting would need a larger zone than fits.
    var noRoomToGrow = false

    private var undoStack: [Layout] = []
    private var redoStack: [Layout] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    @ObservationIgnored private unowned let app: AppModel
    /// A move / resize in progress: the state before it, for one undo step.
    @ObservationIgnored private var gestureStart: Layout?

    init(app: AppModel, entryID: String, isBuiltIn: Bool, layout: Layout) {
        self.app = app
        self.entryID = entryID
        self.isBuiltIn = isBuiltIn
        self.layout = layout
    }

    var selectedZone: Zone? { selection.flatMap { layout.zones.indices.contains($0) ? layout.zones[$0] : nil } }

    // MARK: Changes

    /// One change = one undo step, saved at once.
    func edit(_ change: (inout Layout) -> Void) {
        var new = layout
        change(&new)
        guard new != layout else { return }
        undoStack.append(layout)
        redoStack.removeAll()
        layout = new
        save()
    }

    /// A change from the inspector. If the new settings need a larger zone (more columns,
    /// octaves, another type) the zone grows where there is room; if there is none the
    /// change is not made and the editor says so.
    func editSelectedZone(_ change: (inout Zone) -> Void) {
        guard let i = selection, layout.zones.indices.contains(i) else { return }
        var zone = layout.zones[i]
        change(&zone)
        if zone.kind.minimumSize != layout.zones[i].kind.minimumSize {
            guard let frame = zone.frame.grown(toAtLeast: zone.kind.minimumSize,
                                               avoiding: obstacles(except: i)) else {
                noRoomToGrow = true
                return
            }
            zone.frame = frame
        }
        edit { $0.zones[i] = zone }
    }

    /// Dragging: many small updates, one undo step and one save at the end.
    func gestureChanged(_ change: (inout Layout) -> Void) {
        if gestureStart == nil { gestureStart = layout }
        change(&layout)
    }

    func gestureEnded() {
        guard let start = gestureStart else { return }
        gestureStart = nil
        guard start != layout else { return }
        undoStack.append(start)
        redoStack.removeAll()
        save()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(layout)
        layout = previous
        if let s = selection, s >= layout.zones.count { selection = nil }
        save()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(layout)
        layout = next
        if let s = selection, s >= layout.zones.count { selection = nil }
        save()
    }

    // MARK: Zones

    /// Frames of every zone except `index` — what a zone must not overlap.
    func obstacles(except index: Int?) -> [ZoneFrame] {
        layout.zones.indices.filter { $0 != index }.map { layout.zones[$0].frame }
    }

    /// Adds a zone where there is room (zones never overlap); says so if there is none.
    func add(_ template: ZoneKind.Template) {
        let channel = selectedZone?.kind.channel ?? 0
        let kind = ZoneKind.make(template, channel: channel)
        guard let frame = ZoneFrame.freeSpot(preferred: ZoneKind.defaultFrame(template), minimum: kind.minimumSize,
                                             avoiding: obstacles(except: nil), grid: Self.grid) else {
            noSpace = true
            return
        }
        edit { $0.zones.append(Zone(frame: frame, kind: kind)) }
        selection = layout.zones.count - 1
    }

    func deleteSelected() {
        guard let i = selection else { return }
        edit { $0.zones.remove(at: i) }
        selection = nil
    }

    func duplicateSelected() {
        guard let zone = selectedZone else { return }
        guard let frame = ZoneFrame.freeSpot(preferred: zone.frame, minimum: zone.kind.minimumSize,
                                             avoiding: obstacles(except: nil), grid: Self.grid) else {
            noSpace = true
            return
        }
        var copy = zone
        copy.frame = frame
        edit { $0.zones.append(copy) }
        selection = layout.zones.count - 1
    }

    func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit { $0.name = trimmed }
    }

    // MARK: Saving

    private func save() {
        do {
            let saved = try app.saveEditedLayout(entryID, layout)
            if saved.id != entryID || isBuiltIn {
                entryID = saved.id
                isBuiltIn = false
            }
            if saved.name != layout.name { layout.name = saved.name }   // e.g. "Keyboard copy"
        } catch {
            errorText = error.localizedDescription
        }
    }
}
