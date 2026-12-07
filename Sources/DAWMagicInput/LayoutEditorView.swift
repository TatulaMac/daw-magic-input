// The layout editor window: the surface on the left (same shape and drawing as the
// overlay window), the selected zone's settings on the right. Click a zone to select
// it, drag it to move, drag a handle to resize; zones snap to a grid. "+" adds a zone.
import AppKit
import LayoutModel
import SwiftUI

struct LayoutEditorView: View {
    static let windowID = "layoutEditor"
    let app: AppModel

    var body: some View {
        let _ = app.language          // redraw all texts when the language changes
        if let editor = app.editor {
            EditorContent(app: app, editor: editor)
        } else {
            ContentUnavailableView(L("editor.nothingOpen"), systemImage: "square.grid.3x3")
                .frame(minWidth: 500, minHeight: 300)
        }
    }

    @MainActor static func hostingView(app: AppModel) -> NSView {   // diagnostics (--demo-editor)
        NSHostingView(rootView: LayoutEditorView(app: app))
    }
}

private struct EditorContent: View {
    let app: AppModel
    @Bindable var editor: LayoutEditorModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                if editor.isBuiltIn {
                    Text(L("editor.builtInNote"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                EditorSurface(editor: editor, aspectRatio: app.surfaceAspectRatio)
                    .contextMenu { zoneMenu }
            }
            .padding(16)
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Inspector(editor: editor)
                .frame(width: 290)
        }
        .navigationTitle(editor.layout.name)
        .toolbar {
            ToolbarItemGroup {
                Button(L("editor.undo"), systemImage: "arrow.uturn.backward") { editor.undo() }
                    .disabled(!editor.canUndo)
                    .keyboardShortcut("z")
                Button(L("editor.redo"), systemImage: "arrow.uturn.forward") { editor.redo() }
                    .disabled(!editor.canRedo)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            ToolbarItemGroup {
                Toggle(L("editor.snap"), systemImage: "grid", isOn: $editor.snap)
                    .help(L("editor.snap"))
                Button(L("editor.delete"), systemImage: "trash") { editor.deleteSelected() }
                    .disabled(editor.selection == nil)
                Menu(L("editor.add"), systemImage: "plus") {
                    ForEach(ZoneKind.Template.allCases, id: \.self) { t in
                        Button(Self.kindName(t)) { editor.add(t) }
                    }
                }
                .help(L("editor.add"))
            }
        }
        .alert(L("editor.noSpace.title"), isPresented: $editor.noSpace) {
            Button(L("manage.ok")) { editor.noSpace = false }
        } message: {
            Text(L("editor.noSpace.message"))
        }
        .alert(L("editor.noRoom.title"), isPresented: $editor.noRoomToGrow) {
            Button(L("manage.ok")) { editor.noRoomToGrow = false }
        } message: {
            Text(L("editor.noRoom.message"))
        }
        .alert(L("editor.saveError"), isPresented: Binding(get: { editor.errorText != nil },
                                                           set: { if !$0 { editor.errorText = nil } })) {
            Button(L("manage.ok")) { editor.errorText = nil }
        } message: {
            Text(editor.errorText ?? "")
        }
    }

    @ViewBuilder private var zoneMenu: some View {
        Menu(L("editor.add")) {
            ForEach(ZoneKind.Template.allCases, id: \.self) { t in
                Button(Self.kindName(t)) { editor.add(t) }
            }
        }
        if editor.selection != nil {
            Divider()
            Button(L("editor.duplicate")) { editor.duplicateSelected() }
            Divider()
            Button(L("editor.delete")) { editor.deleteSelected() }
        }
    }

    static func kindName(_ t: ZoneKind.Template) -> String {
        switch t {
        case .notes: L("editor.kind.notes")
        case .keyboard: L("editor.kind.keyboard")
        case .slider: L("editor.kind.slider")
        case .xyPad: L("editor.kind.xyPad")
        }
    }
}

// MARK: - Surface

private struct EditorSurface: View {
    let editor: LayoutEditorModel
    let aspectRatio: Double

    private enum Drag {
        case move(Int, start: ZoneFrame)
        case resize(Int, ZoneHandle, start: ZoneFrame)
        case none
    }
    @State private var drag: Drag?
    private static let handleMargin: CGFloat = 8

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: LayoutDrawing.windowCornerRadius, style: .continuous)
                .fill(.black)
            GeometryReader { geo in
                let size = geo.size
                Canvas { ctx, size in
                    let drawing = LayoutDrawing()
                    if editor.snap { drawGrid(&ctx, size) }
                    drawing.draw(editor.layout, in: &ctx, size: size)
                }
                // Selection in its own layer, larger than the surface, so handles on the
                // outer edge are not cut in half.
                .overlay {
                    Canvas { ctx, _ in
                        ctx.translateBy(x: Self.handleMargin, y: Self.handleMargin)
                        if let zone = editor.selectedZone { drawSelection(zone.frame, LayoutDrawing(), &ctx, size) }
                    }
                    .padding(-Self.handleMargin)
                    .allowsHitTesting(false)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { changed($0, size) }
                    .onEnded { _ in
                        drag = nil
                        editor.gestureEnded()
                    })
            }
            .padding(LayoutDrawing.padding)
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .focusable()
        .focusEffectDisabled()
        .onDeleteCommand { editor.deleteSelected() }
    }

    private func point(_ p: CGPoint, _ size: CGSize) -> (x: Double, y: Double) {
        (Double(p.x / size.width), Double(1 - p.y / size.height))
    }

    private func changed(_ value: DragGesture.Value, _ size: CGSize) {
        let grid = editor.snap ? LayoutEditorModel.grid : nil
        if drag == nil {
            drag = begin(at: value.startLocation, size)
        }
        let start = point(value.startLocation, size), now = point(value.location, size)
        switch drag {
        case .move(let i, let frame):
            guard value.translation != .zero else { return }
            // Zones never overlap: it stops at its neighbours (owner, 2026-12-05).
            let moved = frame.moved(dx: now.x - start.x, dy: now.y - start.y, grid: grid,
                                    avoiding: editor.obstacles(except: i))
            editor.gestureChanged { $0.zones[i].frame = moved }
        case .resize(let i, let handle, let frame):
            // Never smaller than its labels and a fingertip need (owner, 2026-12-05).
            let resized = frame.resized(handle, toX: now.x, y: now.y, grid: grid,
                                        minimum: editor.layout.zones[i].kind.minimumSize,
                                        avoiding: editor.obstacles(except: i))
            editor.gestureChanged { $0.zones[i].frame = resized }
        default:
            break
        }
    }

    /// What a press starts: a handle of the selected zone → resize; a zone → select +
    /// move (the topmost zone under the point); empty space → deselect.
    private func begin(at location: CGPoint, _ size: CGSize) -> Drag {
        if let i = editor.selection, let zone = editor.selectedZone {
            for handle in ZoneHandle.allCases {
                let h = handle.point(on: zone.frame)
                let hp = CGPoint(x: h.x * size.width, y: (1 - h.y) * size.height)
                if hypot(hp.x - location.x, hp.y - location.y) <= 9 { return .resize(i, handle, start: zone.frame) }
            }
        }
        let p = point(location, size)
        guard let i = editor.layout.zoneIndex(atX: p.x, y: p.y) else {
            editor.selection = nil
            return .none
        }
        editor.selection = i
        return .move(i, start: editor.layout.zones[i].frame)
    }

    private func drawGrid(_ ctx: inout GraphicsContext, _ size: CGSize) {
        var p = Path()
        for i in 1..<LayoutEditorModel.grid {
            let f = CGFloat(i) / CGFloat(LayoutEditorModel.grid)
            p.move(to: CGPoint(x: f * size.width, y: 0)); p.addLine(to: CGPoint(x: f * size.width, y: size.height))
            p.move(to: CGPoint(x: 0, y: f * size.height)); p.addLine(to: CGPoint(x: size.width, y: f * size.height))
        }
        ctx.stroke(p, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
    }

    private func drawSelection(_ frame: ZoneFrame, _ drawing: LayoutDrawing, _ ctx: inout GraphicsContext, _ size: CGSize) {
        let r = drawing.rect(frame, size)
        ctx.stroke(Path(r), with: .color(.accentColor), lineWidth: 2)
        for handle in ZoneHandle.allCases {
            let h = handle.point(on: frame)
            let c = CGPoint(x: h.x * size.width, y: (1 - h.y) * size.height)
            let box = CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)
            ctx.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(.white))
            ctx.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(.accentColor), lineWidth: 1.5)
        }
    }
}

// MARK: - Inspector

private struct Inspector: View {
    @Bindable var editor: LayoutEditorModel
    @State private var name = ""

    var body: some View {
        Form {
            Section(L("editor.layoutSection")) {
                TextField(L("editor.name"), text: $name)
                    .onSubmit { editor.rename(name) }
            }
            if let zone = editor.selectedZone {
                Section(L("editor.zoneSection")) {
                    Picker(L("editor.type"), selection: Binding(
                        get: { zone.kind.template },
                        set: { t in editor.editSelectedZone { $0.kind = .make(t, channel: $0.kind.channel) } })) {
                        ForEach(ZoneKind.Template.allCases, id: \.self) { Text(EditorContent.kindName($0)).tag($0) }
                    }
                    parameters(zone.kind)
                }
            } else {
                Section {
                    Text(L("editor.noSelection")).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { name = editor.layout.name }
        .onChange(of: editor.layout.name) { name = editor.layout.name }
    }

    @ViewBuilder
    private func parameters(_ kind: ZoneKind) -> some View {
        switch kind {
        case .notes(let z):
            NumberRow(L("editor.columns"), z.columns, 1...16) { v in set { if case .notes(var n) = $0 { n.columns = v; $0 = .notes(n) } } }
            NumberRow(L("editor.rows"), z.rows, 1...12) { v in set { if case .notes(var n) = $0 { n.rows = v; $0 = .notes(n) } } }
            NoteRow(L("editor.lowestNote"), z.baseNote, step: 1) { v in set { if case .notes(var n) = $0 { n.baseNote = v; $0 = .notes(n) } } }
            Picker(L("editor.scale"), selection: Binding(get: { z.scale }, set: { v in
                set { if case .notes(var n) = $0 { n.scale = v; $0 = .notes(n) } } })) {
                ForEach(Scale.allCases, id: \.self) { Text(Self.scaleName($0)).tag($0) }
            }
            NumberRow(L("editor.rowInterval"), z.rowInterval, 0...24) { v in set { if case .notes(var n) = $0 { n.rowInterval = v; $0 = .notes(n) } } }
            ChannelRow(z.channel) { v in set { if case .notes(var n) = $0 { n.channel = v; $0 = .notes(n) } } }
            NumberRow(L("editor.velocity"), Int(z.velocity), 1...127) { v in set { if case .notes(var n) = $0 { n.velocity = UInt8(v); $0 = .notes(n) } } }
        case .keyboard(let k):
            NoteRow(L("editor.lowestNote"), k.lowestNote, step: 12) { v in set { if case .keyboard(var n) = $0 { n.lowestNote = v; $0 = .keyboard(n) } } }
            NumberRow(L("editor.octaves"), k.octaves, 1...4) { v in set { if case .keyboard(var n) = $0 { n.octaves = v; $0 = .keyboard(n) } } }
            ChannelRow(k.channel) { v in set { if case .keyboard(var n) = $0 { n.channel = v; $0 = .keyboard(n) } } }
            NumberRow(L("editor.velocity"), Int(k.velocity), 1...127) { v in set { if case .keyboard(var n) = $0 { n.velocity = UInt8(v); $0 = .keyboard(n) } } }
        case .slider(let s):
            Picker(L("editor.orientation"), selection: Binding(get: { s.orientation }, set: { v in
                set { if case .slider(var n) = $0 { n.orientation = v; $0 = .slider(n) } } })) {
                Text(L("editor.vertical")).tag(SliderOrientation.vertical)
                Text(L("editor.horizontal")).tag(SliderOrientation.horizontal)
            }
            NumberRow(L("editor.cc"), Int(s.controller), 0...127) { v in set { if case .slider(var n) = $0 { n.controller = UInt8(v); $0 = .slider(n) } } }
            NumberRow(L("editor.min"), Int(s.minValue), 0...127) { v in set { if case .slider(var n) = $0 { n.minValue = UInt8(v); $0 = .slider(n) } } }
            NumberRow(L("editor.max"), Int(s.maxValue), 0...127) { v in set { if case .slider(var n) = $0 { n.maxValue = UInt8(v); $0 = .slider(n) } } }
            ChannelRow(s.channel) { v in set { if case .slider(var n) = $0 { n.channel = v; $0 = .slider(n) } } }
        case .xyPad(let p):
            NumberRow(L("editor.ccX"), Int(p.controllerX), 0...127) { v in set { if case .xyPad(var n) = $0 { n.controllerX = UInt8(v); $0 = .xyPad(n) } } }
            NumberRow(L("editor.ccY"), Int(p.controllerY), 0...127) { v in set { if case .xyPad(var n) = $0 { n.controllerY = UInt8(v); $0 = .xyPad(n) } } }
            ChannelRow(p.channel) { v in set { if case .xyPad(var n) = $0 { n.channel = v; $0 = .xyPad(n) } } }
        }
    }

    private func set(_ change: @escaping (inout ZoneKind) -> Void) {
        editor.editSelectedZone { change(&$0.kind) }
    }

    static func scaleName(_ s: Scale) -> String {
        switch s {
        case .chromatic: L("scale.chromatic")
        case .major: L("scale.major")
        case .naturalMinor: L("scale.naturalMinor")
        case .majorPentatonic: L("scale.majorPentatonic")
        case .minorPentatonic: L("scale.minorPentatonic")
        }
    }
}

/// A number with a text field and a stepper; out-of-range input is clamped.
private struct NumberRow: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let set: (Int) -> Void

    init(_ title: String, _ value: Int, _ range: ClosedRange<Int>, set: @escaping (Int) -> Void) {
        self.title = title; self.value = value; self.range = range; self.set = set
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: Binding(get: { value }, set: { set(min(max($0, range.lowerBound), range.upperBound)) }),
                          format: .number.grouping(.never))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 48)
                Stepper(title, value: Binding(get: { value }, set: { set($0) }), in: range)
                    .labelsHidden()
            }
        }
    }
}

/// MIDI channel shown as 1…16 (stored 0…15).
private struct ChannelRow: View {
    let channel: UInt8
    let set: (UInt8) -> Void
    init(_ channel: UInt8, set: @escaping (UInt8) -> Void) { self.channel = channel; self.set = set }

    var body: some View {
        NumberRow(L("editor.channel"), Int(channel) + 1, 1...16) { set(UInt8($0 - 1)) }
    }
}

/// A MIDI note shown by name ("C3"); `step` 12 moves by octaves (keyboards start on C).
private struct NoteRow: View {
    let title: String
    let note: Int
    let step: Int
    let set: (Int) -> Void
    init(_ title: String, _ note: Int, step: Int, set: @escaping (Int) -> Void) {
        self.title = title; self.note = note; self.step = step; self.set = set
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text(LayoutDrawing.noteName(UInt8(min(127, max(0, note)))))
                    .monospacedDigit()
                Stepper(title, value: Binding(get: { note }, set: { set($0) }), in: 0...(127 - (step == 12 ? 12 : 0)), step: step)
                    .labelsHidden()
            }
        }
    }
}
