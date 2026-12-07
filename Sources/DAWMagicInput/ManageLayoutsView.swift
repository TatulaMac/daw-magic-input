// "Manage Layouts…": one list of all layouts. Dragging changes the order and with it
// the shortcuts (the first ten shown get ⌃1 … ⌃0); the checkbox shows / hides a layout
// in the menu. Built-ins can be duplicated and hidden; user layouts can also be
// renamed and deleted (moved to the Trash). The M3 editor will add "Edit".
import AppKit
import Presets
import SwiftUI

struct ManageLayoutsView: View {
    static let windowID = "manageLayouts"
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    @State private var selection: String?
    @State private var renameID: String?
    @State private var newName = ""
    @State private var deleteID: String?
    @State private var errorText: String?

    private var selected: LayoutEntry? { selection.flatMap { model.library.entry(id: $0) } }

    var body: some View {
        let _ = model.language          // redraw all texts when the language changes
        VStack(alignment: .leading, spacing: 12) {
            Text(L("manage.explanation"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(selection: $selection) {
                ForEach(model.library.entries) { entry in
                    row(entry).tag(entry.id)
                }
                .onMove { model.moveLayouts(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            // Right-click menu, and double-click (primary action) = use the layout.
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let e = model.library.entry(id: id) {
                    actions(for: e)
                }
            } primaryAction: { ids in
                if let id = ids.first, model.library.entry(id: id)?.layout != nil { model.selectLayout(id) }
            }
            HStack {
                if let e = selected {
                    actions(for: e)
                } else {
                    actions(for: nil)
                }
                Spacer()
                Button(L("manage.new")) {
                    run {
                        let id = try model.newLayout()
                        selection = id
                        edit(id)
                    }
                }
                Button(L("manage.showInFinder")) { model.showLayoutsFolder() }
            }
        }
        .padding(16)
        .frame(minWidth: 460, minHeight: 360)
        .alert(L("manage.rename.title"), isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField(L("manage.rename.field"), text: $newName)
            Button(L("manage.rename.confirm")) {
                if let id = renameID { run { selection = try model.renameLayout(id, to: newName) } }
                renameID = nil
            }
            Button(L("manage.cancel"), role: .cancel) { renameID = nil }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } })) {
            Button(L("manage.delete.confirm"), role: .destructive) {
                if let id = deleteID { run { try model.deleteLayout(id); selection = nil } }
                deleteID = nil
            }
            Button(L("manage.cancel"), role: .cancel) { deleteID = nil }
        } message: {
            Text(L("manage.delete.message"))
        }
        .alert(L("manage.error.title"), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(L("manage.ok")) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .onAppear { model.reloadLibrary() }
    }

    private var deleteTitle: String {
        guard let id = deleteID, let e = model.library.entry(id: id) else { return "" }
        return L("manage.delete.title \(model.displayName(e))")
    }

    /// Duplicate / Rename… / Delete… for a layout (buttons and right-click menu).
    @ViewBuilder
    private func actions(for e: LayoutEntry?) -> some View {
        let editable = e != nil && e?.isBuiltIn == false
        Button(L("manage.edit")) { if let e { edit(e.id) } }
            .disabled(e?.layout == nil)
        Button(L("manage.duplicate")) {
            if let e { run { selection = try model.duplicateLayout(e.id) } }
        }
        .disabled(e?.layout == nil)
        Button(L("manage.rename")) {
            guard let e else { return }
            newName = model.displayName(e)
            renameID = e.id
        }
        .disabled(!editable || e?.layout == nil)
        Button(L("manage.delete")) { deleteID = e?.id }
            .disabled(!editable)
    }

    private func edit(_ id: String) {
        model.openEditor(id)
        openWindow(id: LayoutEditorView.windowID)
    }

    /// Runs a change and shows an error if it fails.
    private func run(_ action: () throws -> Void) {
        do { try action() } catch { errorText = error.localizedDescription }
    }

    @ViewBuilder
    private func row(_ entry: LayoutEntry) -> some View {
        let shown = !model.library.hidden.contains(entry.id)
        HStack(spacing: 10) {
            Toggle(L("manage.showInMenu"), isOn: Binding(get: { shown && entry.layout != nil },
                                                         set: { model.setLayoutHidden(entry.id, !$0) }))
                .labelsHidden()
                .disabled(entry.layout == nil)
                .help(L("manage.showInMenu"))
            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayName(entry))
                    .foregroundStyle(shown && entry.layout != nil ? .primary : .secondary)
                if entry.layout == nil {
                    Text(L("manage.unreadable")).font(.caption).foregroundStyle(.red)
                } else {
                    // Every row has a second line, so all rows are equally tall (owner, 2026-12-04).
                    Text(entry.isBuiltIn ? L("manage.builtIn") : L("manage.custom"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.layoutID == entry.id {
                Image(systemName: "checkmark").foregroundStyle(.secondary)
                    .help(L("manage.inUse"))
            }
            if let slot = model.library.shortcutSlot(of: entry.id) {
                Text("⌃\(LayoutLibrary.digit(forSlot: slot))")      // same symbols in every language
                    .font(.body).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, alignment: .trailing)
            } else {
                Color.clear.frame(width: 28, height: 1)
            }
        }
        .padding(.vertical, 2)
    }
}

extension ManageLayoutsView {
    /// For diagnostics (`--demo-manage`): the view in an AppKit hosting view.
    @MainActor static func hostingView(model: AppModel) -> NSView {
        NSHostingView(rootView: ManageLayoutsView(model: model))
    }
}
