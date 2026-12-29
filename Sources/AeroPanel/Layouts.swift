import Foundation

/// One window as AeroSpace lists it.
struct WindowInfo: Identifiable, Equatable {
    let id: Int
    var workspace: String
    let bundleId: String
    let appName: String
    /// `h_tiles`, `v_accordion`, …, `floating`, or a macOS state such as `macos_native_minimized`.
    var layout: String

    var tiled: Bool { layout.hasSuffix("_tiles") || layout.hasSuffix("_accordion") }
    var floating: Bool { layout == "floating" }

    static let format = "%{window-id}|%{workspace}|%{app-bundle-id}|%{window-layout}|%{app-name}"

    init(id: Int, workspace: String, bundleId: String, appName: String, layout: String) {
        self.id = id
        self.workspace = workspace
        self.bundleId = bundleId
        self.appName = appName
        self.layout = layout
    }

    /// Reads a line in `format`; nil when it looks different.
    init?(line: String) {
        let f = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 5, let id = Int(f[0]) else { return nil }
        self.init(id: id, workspace: f[1], bundleId: f[2], appName: f[4], layout: f[3])
    }
}

/// A place in a column. It remembers the app, because window ids do not survive a restart.
struct LayoutSlot: Codable, Equatable {
    /// Bundle id; nil takes any window without a place of its own.
    var app: String?
    var name: String?
}

struct LayoutColumn: Codable, Equatable {
    /// Stacked (accordion) or tiled below each other.
    var stacked = false
    var slots: [LayoutSlot]
}

/// The columns of one workspace, from left to right.
struct WorkspaceLayout: Codable, Equatable {
    var workspace: String
    var columns: [LayoutColumn]

    /// Why AeroSpace would reject this workspace name; nil when it is fine.
    static func problem(withName name: String) -> String? {
        let reserved: Set = ["focused", "non-focused", "visible", "invisible", "non-visible", "active", "non-active",
                             "inactive", "back-and-forth", "back_and_forth", "previous", "prev", "next", "monitor",
                             "workspace", "monitors", "workspaces", "all", "none", "mouse", "target"]
        if name.isEmpty { return "Enter a name." }
        if reserved.contains(name) { return "AeroSpace reserves the name “\(name)”." }
        if name.hasPrefix("-") || name.hasPrefix("_") { return "The name cannot start with “-” or “_”." }
        if name.contains(where: { $0.isWhitespace || $0 == "," || $0 == "|" }) {
            return "The name cannot contain spaces, commas or “|”."
        }
        return nil
    }
}

/// Kept layouts, stored next to the panel settings in `layouts.json`.
enum LayoutStore {
    static var url: URL { PanelConfig.url.deletingLastPathComponent().appendingPathComponent("layouts.json") }
    static var displayPath: String { (url.path as NSString).abbreviatingWithTildeInPath }

    static func load() -> (layouts: [WorkspaceLayout], error: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], nil) }
        do { return (try JSONDecoder().decode([WorkspaceLayout].self, from: Data(contentsOf: url)), nil) }
        catch { return ([], "\(displayPath) cannot be read; kept workspaces are off") }
    }

    /// Returns an error message on failure.
    static func save(_ layouts: [WorkspaceLayout]) -> String? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try enc.encode(layouts).write(to: url, options: .atomic)
            return nil
        } catch { return "\(displayPath): \(error.localizedDescription)" }
    }
}

struct SlotKey: Hashable {
    let workspace: String
    let column: Int
    let slot: Int
}

/// Which window goes where. Pure computation; `LayoutManager` carries it out.
struct LayoutPlan: Equatable {
    struct Entry: Equatable {
        /// The place in the layout; nil for a further window that a stack took in.
        var key: SlotKey?
        var window: Int?
        /// Needs a placeholder window.
        var placeholder = false
    }
    struct Column: Equatable {
        var stacked: Bool
        var entries: [Entry]
    }

    /// What the arrangement depends on. While it stays the same, windows moved by hand are left alone.
    struct Signature: Equatable {
        var windows: Set<Int>
        var placeholders: Set<SlotKey>
    }

    var columns: [Column] = []
    /// Tiled windows without a place; they follow as columns of their own.
    var extras: [Int] = []
    var signature = Signature(windows: [], placeholders: [])

    var assigned: [SlotKey: Int] {
        var r: [SlotKey: Int] = [:]
        for e in columns.flatMap(\.entries) { if let k = e.key, let w = e.window { r[k] = w } }
        return r
    }

    /// - preferred: windows that already have a place keep it.
    /// - dismissed: places whose placeholder the user closed.
    init(_ layout: WorkspaceLayout, windows: [WindowInfo], preferred: [SlotKey: Int] = [:],
         dismissed: Set<SlotKey> = [], placeholders: Bool = true) {
        let settled = Set(preferred.filter { $0.key.workspace == layout.workspace }.values)
        // Minimized, hidden and fullscreen windows still own their place, and so does one that was made to float.
        let here = windows.filter { $0.workspace == layout.workspace && (!$0.floating || settled.contains($0.id)) }
            .sorted { $0.id < $1.id }
        var free = here
        func take(_ match: (WindowInfo) -> Bool) -> WindowInfo? {
            free.firstIndex(where: match).map { free.remove(at: $0) }
        }

        var filled: [SlotKey: WindowInfo] = [:]
        var keys: [(key: SlotKey, slot: LayoutSlot)] = []
        for (c, column) in layout.columns.enumerated() {
            for (s, slot) in column.slots.enumerated() {
                keys.append((SlotKey(workspace: layout.workspace, column: c, slot: s), slot))
            }
        }
        for (key, slot) in keys {
            if let id = preferred[key], let w = take({ $0.id == id && (slot.app == nil || slot.app == $0.bundleId) }) {
                filled[key] = w
            }
        }
        for (key, slot) in keys where filled[key] == nil && slot.app != nil {
            filled[key] = take { $0.bundleId == slot.app }
        }
        // A stack takes in all windows of its apps.
        var more: [Int: [WindowInfo]] = [:]
        for (c, column) in layout.columns.enumerated() where column.stacked {
            let apps = Set(column.slots.compactMap(\.app))
            while let w = take({ apps.contains($0.bundleId) }) { more[c, default: []].append(w) }
        }
        for (key, slot) in keys where filled[key] == nil && slot.app == nil {
            filled[key] = take { $0.tiled }
        }

        for (c, column) in layout.columns.enumerated() {
            var entries: [Entry] = []
            for s in column.slots.indices {
                let key = SlotKey(workspace: layout.workspace, column: c, slot: s)
                if let w = filled[key] {
                    entries.append(Entry(key: key, window: w.id))
                } else {
                    entries.append(Entry(key: key, placeholder: placeholders && !dismissed.contains(key)))
                }
            }
            entries += (more[c] ?? []).map { Entry(window: $0.id) }
            columns.append(Column(stacked: column.stacked, entries: entries))
        }
        extras = free.filter(\.tiled).map(\.id)
        signature = Signature(windows: Set(here.map(\.id)),
                              placeholders: Set(columns.flatMap(\.entries).filter(\.placeholder).compactMap(\.key)))
    }

    /// Window ids per column for AeroSpace. `placeholder` gives the window id of a placeholder.
    /// Only `tiled` windows can be arranged.
    func arrangement(tiled: Set<Int>, placeholder: (SlotKey) -> Int?) -> [(stacked: Bool, windows: [Int])] {
        var result: [(stacked: Bool, windows: [Int])] = columns.map { column in
            var windows = column.entries.compactMap { e -> Int? in
                if let w = e.window { return tiled.contains(w) ? w : nil }
                return nil
            }
            let empty = column.entries.filter(\.placeholder).compactMap { $0.key.flatMap(placeholder) }
            if column.stacked {
                // The last window of a stack is the one on top, so placeholders go below the real ones.
                windows = empty + windows
            } else {
                windows = column.entries.compactMap { e in
                    if let w = e.window { return tiled.contains(w) ? w : nil }
                    return e.placeholder ? e.key.flatMap(placeholder) : nil
                }
            }
            return (column.stacked, windows)
        }
        result += extras.map { (false, [$0]) }
        return result.filter { !$0.windows.isEmpty }
    }

    /// Decides which new windows belong on a kept workspace other than the one they opened on.
    static func pulls(new: Set<Int>, windows: [WindowInfo], layouts: [WorkspaceLayout],
                      preferred: [SlotKey: Int]) -> [Int: String] {
        var windows = windows
        var result: [Int: String] = [:]
        for i in windows.indices where new.contains(windows[i].id) && windows[i].tiled {
            let app = windows[i].bundleId
            func has(_ l: WorkspaceLayout, stacked: Bool? = nil) -> Bool {
                l.columns.contains { c in (stacked == nil || c.stacked == stacked) && c.slots.contains { $0.app == app } }
            }
            if let own = layouts.first(where: { $0.workspace == windows[i].workspace }), has(own) { continue }
            let target = layouts.first { l in
                let plan = LayoutPlan(l, windows: windows, preferred: preferred)
                return plan.columns.flatMap(\.entries).contains { e in
                    guard e.window == nil, let k = e.key else { return false }
                    return l.columns[k.column].slots[k.slot].app == app
                }
            } ?? layouts.first { has($0, stacked: true) }
            if let target {
                windows[i].workspace = target.workspace
                result[windows[i].id] = target.workspace
            }
        }
        return result
    }
}

/// Recognizes the columns of a workspace from where its windows are on the screen.
enum ColumnReader {
    static func columns(_ windows: [WindowInfo], frames: [Int: CGRect]) -> [(stacked: Bool, windows: [WindowInfo])] {
        var result: [(range: ClosedRange<CGFloat>, windows: [WindowInfo])] = []
        let known = windows.filter { frames[$0.id] != nil }.sorted {
            let a = frames[$0.id]!, b = frames[$1.id]!
            return a.minX != b.minX ? a.minX < b.minX : (a.minY, $0.id) < (b.minY, $1.id)
        }
        for w in known {
            let f = frames[w.id]!
            let i = result.firstIndex { column in
                let overlap = min(column.range.upperBound, f.maxX) - max(column.range.lowerBound, f.minX)
                return overlap > 0.5 * min(column.range.upperBound - column.range.lowerBound, f.width)
            }
            if let i {
                result[i].windows.append(w)
            } else {
                result.append((f.minX...f.maxX, [w]))
            }
        }
        return result.map { column in
            let sorted = column.windows.sorted {
                let a = frames[$0.id]!, b = frames[$1.id]!
                return a.minY != b.minY ? a.minY < b.minY : (a.minX, $0.id) < (b.minX, $1.id)
            }
            return (sorted.contains { $0.layout.hasSuffix("_accordion") } && sorted.count > 1, sorted)
        }
    }
}
