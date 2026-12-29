import AppKit
import SwiftUI

/// The layout being drawn in the editor.
final class EditorModel: ObservableObject {
    struct Slot: Identifiable, Equatable {
        let id = UUID()
        var app: String?
        var name: String?
        /// The window dragged here; nil when only the app is known.
        var window: Int?
        var isEmpty: Bool { app == nil }
    }
    struct Column: Identifiable, Equatable {
        let id = UUID()
        var stacked = false
        var slots = [Slot()]
    }

    @Published var name: String
    @Published var keep: Bool
    @Published var columns: [Column]
    let isNew: Bool
    let note: String?
    let existing: Set<String>
    @Published var windows: [WindowInfo]
    @Published var titles: [Int: String] = [:]

    init(name: String, keep: Bool, columns: [Column], isNew: Bool, note: String? = nil, existing: Set<String>, windows: [WindowInfo]) {
        self.name = name
        self.keep = keep
        self.columns = columns
        self.isNew = isNew
        self.note = note
        self.existing = existing
        self.windows = windows
    }

    var placed: Set<Int> { Set(columns.flatMap(\.slots).compactMap(\.window)) }

    /// Why the layout cannot be applied yet.
    var problem: String? {
        if let p = WorkspaceLayout.problem(withName: name) { return p }
        if isNew && existing.contains(name) { return "Workspace \(name) already exists. Right-click it in the panel to edit it." }
        if columns.isEmpty { return "Add a column." }
        if !keep && placed.isEmpty { return "Place a window, or keep the workspace." }
        return nil
    }

    /// Accepts what the list and the places hand out when dragged: `window:<id>` or `place:<uuid>`.
    func drop(_ items: [String], on slot: UUID) -> Bool {
        guard let item = items.first else { return false }
        if item.hasPrefix("window:"), let id = Int(item.dropFirst(7)) { return place(id, on: slot) }
        if item.hasPrefix("place:"), let from = UUID(uuidString: String(item.dropFirst(6))) { return swap(from, slot) }
        return false
    }

    @discardableResult
    func place(_ id: Int, on slot: UUID) -> Bool {
        guard let w = windows.first(where: { $0.id == id }) else { return false }
        change { if $0.window == id { $0 = Self.empty($0) } }
        change { s in
            guard s.id == slot else { return }
            s.app = w.bundleId
            s.name = w.appName
            s.window = id
        }
        return true
    }

    func swap(_ a: UUID, _ b: UUID) -> Bool {
        guard a != b, let x = find(a), let y = find(b) else { return false }
        let first = columns[x.0].slots[x.1]
        columns[x.0].slots[x.1] = columns[y.0].slots[y.1]
        columns[y.0].slots[y.1] = first
        return true
    }

    func clear(_ slot: UUID) { change { if $0.id == slot { $0 = Self.empty($0) } } }

    func remove(_ slot: UUID) {
        guard let (c, s) = find(slot) else { return }
        columns[c].slots.remove(at: s)
        if columns[c].slots.isEmpty { columns.remove(at: c) }
    }

    func move(_ column: UUID, by offset: Int) {
        guard let i = columns.firstIndex(where: { $0.id == column }), columns.indices.contains(i + offset) else { return }
        columns.swapAt(i, i + offset)
    }

    /// The layout to store, and the windows chosen for its places. In a stack, one place per app is enough.
    func result() -> (layout: WorkspaceLayout, chosen: [SlotKey: Int]) {
        var chosen: [SlotKey: Int] = [:]
        var out: [LayoutColumn] = []
        for column in columns {
            var slots: [LayoutSlot] = []
            for s in column.slots {
                if column.stacked, let app = s.app, slots.contains(where: { $0.app == app }) { continue }
                if let w = s.window { chosen[SlotKey(workspace: name, column: out.count, slot: slots.count)] = w }
                slots.append(LayoutSlot(app: s.app, name: s.name))
            }
            out.append(LayoutColumn(stacked: column.stacked, slots: slots))
        }
        return (WorkspaceLayout(workspace: name, columns: out), chosen)
    }

    private static func empty(_ s: Slot) -> Slot {
        var s = s
        s.app = nil
        s.name = nil
        s.window = nil
        return s
    }

    private func find(_ slot: UUID) -> (Int, Int)? {
        for (c, column) in columns.enumerated() {
            if let s = column.slots.firstIndex(where: { $0.id == slot }) { return (c, s) }
        }
        return nil
    }

    private func change(_ body: (inout Slot) -> Void) {
        for c in columns.indices { for s in columns[c].slots.indices { body(&columns[c].slots[s]) } }
    }
}

struct EditorView: View {
    @ObservedObject var editor: EditorModel
    let storeError: String?
    let onApply: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Workspace").font(.system(size: 13, weight: .semibold))
                if editor.isNew {
                    TextField("Name", text: $editor.name).textFieldStyle(.roundedBorder).frame(width: 110)
                } else {
                    Text(editor.name).font(.system(size: 17, weight: .bold, design: .rounded))
                }
                Toggle("Keep this workspace", isOn: $editor.keep)
                    .disabled(storeError != nil)
                    .help(storeError ?? "AeroPanel remembers the layout, restores it after a restart and shows a placeholder for every app that is not open.")
                Spacer()
                Button { editor.columns.append(.init()) } label: { Label("Column", systemImage: "plus") }
            }
            if let note = storeError ?? editor.note {
                Label(note, systemImage: "info.circle").font(.system(size: 11)).foregroundStyle(.orange)
            }
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach($editor.columns) { $column in
                        ColumnEditor(editor: editor, column: $column,
                                     first: column.id == editor.columns.first?.id, last: column.id == editor.columns.last?.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                windowList.frame(width: 230)
            }
            HStack {
                Text(editor.problem ?? hint).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Apply", action: onApply).keyboardShortcut(.defaultAction).disabled(editor.problem != nil)
            }
        }
        .padding(14)
        .frame(minWidth: 720, minHeight: 420)
    }

    private var hint: String {
        editor.keep ? "Empty places get a placeholder window." : "Arranged once; empty places close up."
    }

    private var windowList: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Open windows", hint: "Drag to a place")
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(editor.windows.filter { !editor.placed.contains($0.id) }) { w in
                        HStack(spacing: 6) {
                            Image(nsImage: Icons.icon(w.bundleId)).resizable().frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(w.appName).font(.system(size: 12)).lineLimit(1)
                                if let t = editor.titles[w.id], !t.isEmpty, t != w.appName {
                                    Text(t).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 2)
                            KeyCap(w.workspace)
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
                        .contentShape(Rectangle())
                        .draggable("window:\(w.id)")
                        .help(editor.titles[w.id] ?? w.appName)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .dropDestination(for: String.self) { items, _ in
            // Dragging a place back to the list empties it.
            guard let item = items.first, item.hasPrefix("place:"), let id = UUID(uuidString: String(item.dropFirst(6))) else { return false }
            editor.clear(id)
            return true
        }
    }
}

private struct ColumnEditor: View {
    @ObservedObject var editor: EditorModel
    @Binding var column: EditorModel.Column
    let first: Bool
    let last: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Button { editor.move(column.id, by: -1) } label: { Image(systemName: "chevron.left") }.disabled(first)
                    .help("Move column left")
                Spacer(minLength: 0)
                Button { editor.columns.removeAll { $0.id == column.id } } label: { Image(systemName: "trash") }
                    .help("Remove column")
                Spacer(minLength: 0)
                Button { editor.move(column.id, by: 1) } label: { Image(systemName: "chevron.right") }.disabled(last)
                    .help("Move column right")
            }
            .buttonStyle(.borderless)
            VStack(spacing: column.stacked ? 3 : 6) {
                ForEach(column.slots) { slot in SlotEditor(editor: editor, slot: slot) }
            }
            .padding(column.stacked ? 5 : 0)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(column.stacked ? 0.25 : 0)))
            Button { column.slots.append(.init()) } label: { Label("Place", systemImage: "plus").font(.system(size: 11)) }
                .buttonStyle(.borderless)
            Picker("Mode", selection: $column.stacked) {
                Text("Tiled").tag(false)
                Text("Stacked").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SlotEditor: View {
    @ObservedObject var editor: EditorModel
    let slot: EditorModel.Slot
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 4) {
            if let app = slot.app {
                Image(nsImage: Icons.icon(app)).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 36, maxHeight: 36)
                Text(slot.name ?? app).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if let t = slot.window.flatMap({ editor.titles[$0] }), t != slot.name {
                    Text(t).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                } else if slot.window == nil {
                    Text("not open").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                Text("Empty").font(.system(size: 12)).foregroundStyle(.secondary)
                // The same as dragging, for the keyboard and VoiceOver.
                Menu("Choose…") {
                    ForEach(editor.windows.filter { !editor.placed.contains($0.id) }) { w in
                        Button("\(w.appName) (workspace \(w.workspace))") { editor.place(w.id, on: slot.id) }
                    }
                }
                .fixedSize().controlSize(.small)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(targeted ? 0.22 : slot.isEmpty ? 0.04 : 0.12)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.2),
                          style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: slot.isEmpty ? [5, 4] : [])))
        .overlay(alignment: .topTrailing) {
            Button { slot.isEmpty ? editor.remove(slot.id) : editor.clear(slot.id) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).padding(5)
            .help(slot.isEmpty ? "Remove this place" : "Empty this place")
        }
        .contentShape(Rectangle())
        .draggable("place:\(slot.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in editor.drop(items, on: slot.id) } isTargeted: { targeted = $0 }
    }
}

/// Opens the editor in a window of its own.
final class EditorController: NSObject, NSWindowDelegate {
    private let model: Model
    private let layouts: LayoutManager
    private var window: NSWindow?
    private var loading = false

    init(model: Model, layouts: LayoutManager) {
        self.model = model
        self.layouts = layouts
        super.init()
        layouts.onEdit = { [weak self] in self?.edit($0) }
    }

    func create() {
        guard !focusOpenEditor() else { return }
        let names = Set(model.workspaces.map(\.name) + layouts.layouts.map(\.workspace))
        let free = (1...).first { !names.contains(String($0)) }!
        show(EditorModel(name: String(free), keep: layouts.storeError == nil, columns: [.init(), .init(), .init()], isNew: true,
                         existing: names, windows: layouts.windows))
    }

    func edit(_ workspace: String) {
        guard !focusOpenEditor(), !loading else { return }
        let names = Set(model.workspaces.map(\.name))
        if let layout = layouts.layout(for: workspace) {
            let windows = layouts.windows
            let columns = layouts.plan(for: layout).columns.map { c in
                EditorModel.Column(stacked: c.stacked, slots: c.entries.map { e in
                    if let w = windows.first(where: { $0.id == e.window }) {
                        return .init(app: w.bundleId, name: w.appName, window: w.id)
                    }
                    let s = e.key.map { layout.columns[$0.column].slots[$0.slot] }
                    return .init(app: s?.app, name: s?.name)
                })
            }
            show(EditorModel(name: workspace, keep: true, columns: columns, isNew: false, existing: names, windows: windows))
            return
        }
        // AeroSpace does not tell the order of the windows, and it moves those of hidden workspaces
        // off the screen. So show the workspace and look where its windows are.
        loading = true
        model.queue.async { [self] in
            if !Aero.lines(["list-workspaces", "--monitor", "all", "--visible"]).contains(workspace) {
                Aero.run(["workspace", workspace])
                Thread.sleep(forTimeInterval: 0.5)
            }
            let windows = Aero.lines(["list-windows", "--all", "--format", WindowInfo.format])
                .compactMap(WindowInfo.init(line:)).filter { $0.bundleId != Bundle.main.bundleIdentifier }
            let root = Aero.lines(["list-workspaces", "--all", "--format", "%{workspace}|%{workspace-root-container-layout}"])
                .first { $0.hasPrefix(workspace + "|") } ?? ""
            let here = windows.filter { $0.workspace == workspace && $0.tiled }
            let read = ColumnReader.columns(here, frames: Self.frames(Set(here.map(\.id))))
            DispatchQueue.main.async {
                self.loading = false
                let columns = read.map { c in
                    EditorModel.Column(stacked: c.stacked, slots: c.windows.map { .init(app: $0.bundleId, name: $0.appName, window: $0.id) })
                }
                let vertical = root.hasSuffix("|v_tiles") && here.count > 1
                self.show(EditorModel(name: workspace, keep: false, columns: columns.isEmpty ? [.init()] : columns, isNew: false,
                                      note: vertical ? "This workspace is split into rows. Applying turns it into the columns shown here." : nil,
                                      existing: names, windows: windows))
            }
        }
    }

    private static func frames(_ ids: Set<Int>) -> [Int: CGRect] {
        var r: [Int: CGRect] = [:]
        for w in CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let id = w[kCGWindowNumber as String] as? Int, ids.contains(id),
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: b) else { continue }
            r[id] = rect
        }
        return r
    }

    private func focusOpenEditor() -> Bool {
        guard let window else { return false }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private func show(_ editor: EditorModel) {
        layouts.paused = true
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 520),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = editor.isNew ? "New Workspace" : "Edit Workspace \(editor.name)"
        w.isReleasedWhenClosed = false
        // Without full screen AeroSpace lets the window float instead of tiling it.
        w.collectionBehavior = [.fullScreenNone]
        w.delegate = self
        w.contentView = NSHostingView(rootView: EditorView(
            editor: editor, storeError: layouts.storeError,
            onApply: { [weak self] in self?.apply(editor) }, onCancel: { [weak w] in w?.close() }))
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        loadTitles(editor)
    }

    private func loadTitles(_ editor: EditorModel) {
        model.queue.async {
            var titles: [Int: String] = [:]
            for l in Aero.lines(["list-windows", "--all", "--format", "%{window-id}|%{window-title}"]) {
                let f = l.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if f.count == 2, let id = Int(f[0]) { titles[id] = String(f[1]) }
            }
            DispatchQueue.main.async { editor.titles = titles }
        }
    }

    private func apply(_ editor: EditorModel) {
        guard editor.problem == nil else { return }
        let (layout, chosen) = editor.result()
        let bring = editor.placed
        window?.close()
        layouts.apply(layout, chosen: chosen, bring: bring, keep: editor.keep)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        layouts.paused = false
    }
}
