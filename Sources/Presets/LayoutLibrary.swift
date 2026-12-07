// All layouts the user can choose: the built-ins plus the user's own JSON files, in
// one order chosen by the user. The position decides the shortcut: the first ten
// layouts shown in the menu get Control+1 … 9, 0 (owner decision, 2026-12-04).
//
// User layouts are plain JSON files (see LayoutModel) in one folder, so they can be
// shared, edited by hand, and later written by the editor (M3). The order and the
// hidden set are small lists of ids that the app stores in its settings.
import Foundation
import LayoutModel

public struct LayoutEntry: Identifiable, Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case builtIn(BuiltInPreset)
        /// A file in the library folder (file name with extension).
        case user(fileName: String)
    }

    /// "builtin:<preset>" or "user:<file name>"; stable while the file keeps its name.
    public let id: String
    public let source: Source
    /// nil if the file could not be read (`problem` says why).
    public let layout: Layout?
    public let problem: String?

    public var isBuiltIn: Bool { if case .builtIn = source { true } else { false } }

    public static func builtInID(_ p: BuiltInPreset) -> String { "builtin:\(p.rawValue)" }
    public static func userID(_ fileName: String) -> String { "user:\(fileName)" }
}

public struct LayoutLibrary: Sendable {
    /// Folder with the user's layout files.
    public let directory: URL
    /// Every layout, in the user's order.
    public private(set) var entries: [LayoutEntry] = []
    /// Ids not shown in the menu (and without a shortcut).
    public private(set) var hidden: Set<String>
    public static let shortcutCount = 10

    /// `order` and `hidden` as saved by the app (may name layouts that no longer exist).
    public init(directory: URL, order: [String] = [], hidden: Set<String> = []) {
        self.directory = directory
        self.hidden = hidden
        reload(order: order)
    }

    /// The order to save.
    public var order: [String] { entries.map(\.id) }

    /// Layouts shown in the menu: not hidden and readable.
    public var visible: [LayoutEntry] {
        entries.filter { !hidden.contains($0.id) && $0.layout != nil }
    }

    /// 0…9 = Control+1 … Control+9, Control+0; nil = no shortcut.
    public func shortcutSlot(of id: String) -> Int? {
        guard let i = visible.firstIndex(where: { $0.id == id }), i < Self.shortcutCount else { return nil }
        return i
    }

    /// The digit shown for a slot ("1" … "9", "0").
    public static func digit(forSlot slot: Int) -> String { String((slot + 1) % 10) }

    public func entry(forSlot slot: Int) -> LayoutEntry? {
        let v = visible
        return v.indices.contains(slot) && slot < Self.shortcutCount ? v[slot] : nil
    }

    public func entry(id: String) -> LayoutEntry? { entries.first { $0.id == id } }

    /// Saved order first (only what still exists), then anything new: built-ins in
    /// their default order, user files by name.
    static func arrange(saved: [String], available: [String]) -> [String] {
        let exists = Set(available)
        var seen = Set<String>()
        var result: [String] = []
        for id in saved + available where exists.contains(id) && !seen.contains(id) {
            seen.insert(id)
            result.append(id)
        }
        return result
    }

    /// Reads the folder again (files added, changed or removed outside the app).
    public mutating func reload(order: [String]? = nil) {
        let saved = order ?? self.order
        var found: [String: LayoutEntry] = [:]
        var available: [String] = []
        for p in BuiltInPreset.allCases {
            let e = LayoutEntry(id: LayoutEntry.builtInID(p), source: .builtIn(p), layout: p.layout, problem: nil)
            found[e.id] = e
            available.append(e.id)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in files.filter({ $0.pathExtension.lowercased() == "json" })
            .sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let name = url.lastPathComponent
            var layout: Layout?
            var problem: String?
            do {
                layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url))
            } catch {
                problem = "\(error)"
            }
            let e = LayoutEntry(id: LayoutEntry.userID(name), source: .user(fileName: name), layout: layout, problem: problem)
            found[e.id] = e
            available.append(e.id)
        }
        entries = Self.arrange(saved: saved, available: available).compactMap { found[$0] }
        hidden = hidden.filter { found[$0] != nil }
    }

    // MARK: - Changes made in the Manage Layouts window

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var e = entries
        let moving = source.sorted().map { e[$0] }
        for i in source.sorted(by: >) { e.remove(at: i) }
        let target = destination - source.filter { $0 < destination }.count
        e.insert(contentsOf: moving, at: max(0, min(target, e.count)))
        entries = e
    }

    public mutating func setHidden(_ id: String, _ isHidden: Bool) {
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
    }

    /// Saves a copy of any layout as a new user file, placed right after the original.
    /// Returns the new id.
    @discardableResult
    public mutating func duplicate(_ id: String, name: String) throws -> String {
        guard let index = entries.firstIndex(where: { $0.id == id }), var layout = entries[index].layout else {
            throw CocoaError(.fileReadCorruptFile)
        }
        layout.name = name
        let newID = try write(layout, fileName: uniqueFileName(for: name))
        var order = self.order
        order.insert(newID, at: index + 1)
        reload(order: order)
        return newID
    }

    /// Renames a user layout (its name and its file). Returns the new id.
    @discardableResult
    public mutating func rename(_ id: String, to name: String) throws -> String {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              case .user(let oldFile) = entries[index].source, var layout = entries[index].layout else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return id }
        layout.name = trimmed
        let newFile = uniqueFileName(for: trimmed, ignoring: oldFile)
        let newID = try write(layout, fileName: newFile)
        if newFile != oldFile { try FileManager.default.removeItem(at: directory.appendingPathComponent(oldFile)) }
        var order = self.order
        order[index] = newID
        if hidden.remove(id) != nil { hidden.insert(newID) }
        reload(order: order)
        return newID
    }

    /// Writes a changed user layout back to its file (name changes go through `rename`).
    public mutating func update(_ id: String, layout: Layout) throws {
        guard let entry = entry(id: id), case .user(let file) = entry.source else {
            throw CocoaError(.fileWriteNoPermission)
        }
        _ = try write(layout, fileName: file)
        reload()
    }

    /// Creates a new user layout file at the end of the list. Returns its id.
    @discardableResult
    public mutating func create(_ layout: Layout) throws -> String {
        let id = try write(layout, fileName: uniqueFileName(for: layout.name))
        var order = self.order
        order.append(id)
        reload(order: order)
        return id
    }

    /// Moves a user layout's file to the Trash (recoverable). Built-ins can only be hidden.
    public mutating func delete(_ id: String) throws {
        guard let entry = entry(id: id), case .user(let file) = entry.source else { return }
        try FileManager.default.trashItem(at: directory.appendingPathComponent(file), resultingItemURL: nil)
        hidden.remove(id)
        reload()
    }

    // MARK: - Files

    private func write(_ layout: Layout, fileName: String) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(layout).write(to: directory.appendingPathComponent(fileName), options: .atomic)
        return LayoutEntry.userID(fileName)
    }

    /// "Name.json", or "Name 2.json", … if taken. Characters that file names can't
    /// hold become "-".
    func uniqueFileName(for name: String, ignoring current: String? = nil) -> String {
        var base = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base.hasPrefix(".") { base = "Layout" + base }
        let taken = Set(entries.compactMap { e -> String? in
            if case .user(let f) = e.source, f != current { f.lowercased() } else { nil }
        })
        var candidate = "\(base).json"
        var n = 2
        while taken.contains(candidate.lowercased())
                || (candidate != current && FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path)) {
            candidate = "\(base) \(n).json"
            n += 1
        }
        return candidate
    }
}
