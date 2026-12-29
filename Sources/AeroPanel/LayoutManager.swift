import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Arranges workspaces in columns and keeps the kept ones in shape: opens placeholders for missing apps
/// and moves apps to their place when they open.
final class LayoutManager: ObservableObject {
    @Published private(set) var layouts: [WorkspaceLayout] = []
    /// Set when layouts.json could not be read; it is then never written.
    @Published private(set) var storeError: String?
    @Published private(set) var windows: [WindowInfo] = []
    /// The editor pauses the upkeep, so windows do not move while a layout is being drawn.
    var paused = false { didSet { if oldValue && !paused { model.refresh() } } }
    var onEdit: ((String) -> Void)?

    private let model: Model
    private var placeholders: [SlotKey: PlaceholderWindow] = [:]
    private var dismissed: Set<SlotKey> = []
    /// The window on each place, so windows of one app do not trade places.
    private var assigned: [SlotKey: Int] = [:]
    /// What each kept workspace was last arranged for.
    private var arranged: [String: LayoutPlan.Signature] = [:]
    /// Windows seen before; nil until the first look. Only new windows are moved to a kept workspace.
    private var known: Set<Int>?
    private var pending: (signatures: [String: LayoutPlan.Signature], since: Date)?
    /// Arrangements that are not finished yet.
    private var running = 0

    private struct Job {
        var plan: LayoutPlan
        var workspace: String
        /// Windows to bring in from other workspaces, or to tile.
        var moves: [Int]
    }

    init(model: Model) {
        self.model = model
        let loaded = LayoutStore.load()
        layouts = loaded.layouts
        storeError = loaded.error
        model.onWindows = { [weak self] in self?.windowsChanged($0) }
        model.onReconnect = { [weak self] in
            // AeroSpace forgets its layout when it restarts.
            self?.arranged = [:]
            self?.known = nil
        }
        // AeroSpace sends no event when an app in the background quits.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.model.refresh() }
        }
    }

    func layout(for workspace: String) -> WorkspaceLayout? { layouts.first { $0.workspace == workspace } }

    func plan(for layout: WorkspaceLayout) -> LayoutPlan {
        LayoutPlan(layout, windows: windows, preferred: assigned)
    }

    // MARK: Changes by the user

    /// Arranges a workspace and shows it. `chosen` names the window for a place. `keep` also stores the layout.
    func apply(_ layout: WorkspaceLayout, chosen: [SlotKey: Int], bring: Set<Int>, keep: Bool) {
        forget(layout.workspace)
        var all = layouts.filter { $0.workspace != layout.workspace }
        if keep { all.append(layout) }
        store(all)
        assigned.merge(chosen) { $1 }

        var after = windows
        var moves: [Int] = []
        for i in after.indices where bring.contains(after[i].id) {
            if after[i].workspace != layout.workspace || after[i].floating { moves.append(after[i].id) }
            after[i].workspace = layout.workspace
            if after[i].floating { after[i].layout = "h_tiles" }
        }
        let plan = LayoutPlan(layout, windows: after, preferred: assigned, placeholders: keep)
        if keep { remember(plan, layout.workspace) } else { assigned = assigned.filter { $0.key.workspace != layout.workspace } }
        run([Job(plan: plan, workspace: layout.workspace, moves: moves)], tiled: Set(after.filter(\.tiled).map(\.id)),
            show: layout.workspace)
    }

    /// Stops keeping a workspace. Its windows stay where they are.
    func stopKeeping(_ workspace: String) {
        store(layouts.filter { $0.workspace != workspace })
        forget(workspace)
        close(placeholders.keys.filter { $0.workspace == workspace })
        model.refresh()
    }

    /// Puts a window on the place of a placeholder and remembers its app there.
    func put(_ window: WindowInfo, on key: SlotKey) {
        guard var layout = layout(for: key.workspace) else { return }
        layout.columns[key.column].slots[key.slot] = LayoutSlot(app: window.bundleId, name: window.appName)
        var chosen = assigned.filter { $0.key.workspace == key.workspace }
        chosen[key] = window.id
        apply(layout, chosen: chosen, bring: [window.id], keep: true)
    }

    /// Opens an app for a place; it is moved there when its window appears.
    func open(_ url: URL, on key: SlotKey) {
        guard var layout = layout(for: key.workspace), let id = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        layout.columns[key.column].slots[key.slot] = LayoutSlot(app: id, name: name)
        store(layouts.map { $0.workspace == key.workspace ? layout : $0 })
        placeholders[key]?.update(slot(key))
        launch(url)
    }

    func open(app bundleId: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            model.error = "\(bundleId) is not installed"
            return
        }
        launch(url)
    }

    private func launch(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { self.model.error = error.localizedDescription }
        }
    }

    fileprivate func dismiss(_ key: SlotKey) {
        placeholders[key] = nil
        dismissed.insert(key)
        arranged[key.workspace]?.placeholders.remove(key)
    }

    private func forget(_ workspace: String) {
        assigned = assigned.filter { $0.key.workspace != workspace }
        dismissed = dismissed.filter { $0.workspace != workspace }
        arranged[workspace] = nil
        pending = nil
    }

    private func store(_ new: [WorkspaceLayout]) {
        guard new != layouts else { return }
        layouts = new
        guard storeError == nil else { return }
        if let e = LayoutStore.save(new) { model.error = e }
    }

    // MARK: Upkeep

    private func remember(_ plan: LayoutPlan, _ workspace: String) {
        assigned = assigned.filter { $0.key.workspace != workspace }
        assigned.merge(plan.assigned) { $1 }
        dismissed.subtract(plan.assigned.keys)
        arranged[workspace] = plan.signature
    }

    private func windowsChanged(_ list: [WindowInfo]) {
        if windows != list { windows = list }
        guard running == 0, !paused else { return }
        guard !layouts.isEmpty else { known = Set(list.map(\.id)); return }

        let ids = Set(list.map(\.id))
        let new = known.map { ids.subtracting($0) } ?? ids
        let pulls = LayoutPlan.pulls(new: new, windows: list, layouts: layouts, preferred: assigned)
        var after = list
        for i in after.indices { if let ws = pulls[after[i].id] { after[i].workspace = ws } }

        let plans = layouts.map { l in
            (l.workspace, LayoutPlan(l, windows: after, preferred: assigned, dismissed: dismissed))
        }
        let dirty = plans.filter { $0.1.signature != arranged[$0.0] }
        guard !dirty.isEmpty else {
            known = ids
            pending = nil
            return
        }
        // Apps open several windows in a row, above all after a login. Wait until nothing changes any more.
        let signatures = Dictionary(uniqueKeysWithValues: dirty.map { ($0.0, $0.1.signature) })
        guard let p = pending, p.signatures == signatures else {
            pending = (signatures, Date())
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.model.refresh() }
            return
        }
        guard Date().timeIntervalSince(p.since) >= 0.7 else { return }
        pending = nil
        let starting = known == nil
        known = ids
        for (ws, plan) in dirty { remember(plan, ws) }
        run(dirty.map { ws, plan in Job(plan: plan, workspace: ws, moves: pulls.filter { $0.value == ws }.map(\.key).sorted()) },
            tiled: Set(after.filter(\.tiled).map(\.id)), followFocused: !starting)
    }

    // MARK: Carrying it out

    /// - show: switch to this workspace at the end.
    /// - followFocused: when the focused window is moved, go with it.
    private func run(_ jobs: [Job], tiled: Set<Int>, show: String? = nil, followFocused: Bool = false) {
        running += 1
        let workspaces = Set(jobs.map(\.workspace))
        let needed = Set(jobs.flatMap(\.plan.signature.placeholders))
        close(placeholders.keys.filter { workspaces.contains($0.workspace) && !needed.contains($0) })
        for key in needed { placeholders[key]?.update(slot(key)) }

        model.queue.async { [self] in
            // Commands print hints such as "already in the requested mode"; only failures matter.
            var failure: String?
            func aero(_ args: String...) {
                let r = Aero.run(args)
                if r.code != 0 && failure == nil {
                    failure = "\(args.joined(separator: " ")): \((r.err + r.out).trimmingCharacters(in: .whitespacesAndNewlines))"
                }
            }
            let before = Self.focus()
            var follow = show
            let fresh = DispatchQueue.main.sync { self.openPlaceholders(needed) }
            if !fresh.isEmpty {
                let ready = Self.waitForWindows(Set(fresh.map(\.number)))
                for p in fresh where ready.contains(p.number) {
                    aero("move-node-to-workspace", "--window-id", "\(p.number)", p.key.workspace)
                }
                DispatchQueue.main.sync {
                    self.close(fresh.filter { !ready.contains($0.number) }.map(\.key))
                    self.placeholders.values.forEach { $0.alphaValue = 1 }
                    // Only an app with a Dock icon gets new windows tiled. Tiled ones stay so without it.
                    NSApp.setActivationPolicy(.accessory)
                }
                if ready.count < fresh.count { failure = "AeroSpace did not pick up the placeholder windows." }
            }
            let numbers = DispatchQueue.main.sync { self.placeholders.mapValues(\.windowNumber) }

            for job in jobs {
                for id in job.moves {
                    aero("move-node-to-workspace", "--window-id", "\(id)", job.workspace)
                    aero("layout", "--window-id", "\(id)", "tiling")
                    if followFocused && before.window == id { follow = job.workspace }
                }
                Self.arrange(job.workspace, job.plan.arrangement(tiled: tiled) { numbers[$0] }, aero: aero)
            }

            if let follow {
                // Closing windows makes macOS activate another app, which can take AeroSpace elsewhere.
                for _ in 0..<3 {
                    if Self.focus().workspace != follow { aero("workspace", follow) }
                    Thread.sleep(forTimeInterval: 0.25)
                }
            } else {
                Thread.sleep(forTimeInterval: 0.25)
                let after = Self.focus()
                let onPlaceholder = after.window.map { Set(numbers.values).contains($0) } ?? true
                if onPlaceholder && after != before && !before.workspace.isEmpty {
                    if let w = before.window, Aero.run(["focus", "--window-id", "\(w)"]).code == 0 {} else {
                        aero("workspace", before.workspace)
                    }
                }
            }
            DispatchQueue.main.async {
                self.running -= 1
                if let failure { self.model.error = failure }
            }
            self.model.refresh()
        }
    }

    /// Rebuilds the window tree of a workspace: flat, sorted from left to right, then joined into columns.
    private static func arrange(_ workspace: String, _ columns: [(stacked: Bool, windows: [Int])],
                                aero: (String...) -> Void) {
        let order = columns.flatMap(\.windows)
        guard let first = order.first else { return }
        aero("flatten-workspace-tree", "--workspace", workspace)
        aero("layout", "--window-id", "\(first)", "--root", "h_tiles")
        // Push to the left edge in reverse, so the first window ends up leftmost.
        for w in order.reversed() {
            for _ in 1..<max(order.count, 2) {
                aero("move", "--window-id", "\(w)", "--boundaries", "workspace", "--boundaries-action", "stop", "left")
            }
        }
        if columns.count == 1 {
            aero("layout", "--window-id", "\(first)", "--root", columns[0].stacked ? "h_accordion" : "v_tiles")
        } else {
            for column in columns where column.windows.count > 1 {
                for w in column.windows.dropFirst() { aero("join-with", "--window-id", "\(w)", "left") }
                aero("layout", "--window-id", "\(column.windows[0])", column.stacked ? "v_accordion" : "v_tiles")
            }
        }
        aero("balance-sizes", "--workspace", workspace)
    }

    private struct Focus: Equatable { var workspace: String; var window: Int? }

    private static func focus() -> Focus {
        Focus(workspace: Aero.lines(["list-workspaces", "--focused"]).first ?? "",
              window: Aero.lines(["list-windows", "--focused", "--format", "%{window-id}"]).first.flatMap { Int($0) })
    }

    /// The ones of `ids` that AeroSpace tiles, after at most 4 seconds.
    private static func waitForWindows(_ ids: Set<Int>) -> Set<Int> {
        let end = Date().addingTimeInterval(4)
        var found: Set<Int> = []
        while Date() < end {
            let all = Aero.lines(["list-windows", "--all", "--format", WindowInfo.format]).compactMap(WindowInfo.init(line:))
            found = Set(all.filter(\.tiled).map(\.id)).intersection(ids)
            if found == ids { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return found
    }

    // MARK: Placeholders (main thread)

    private func slot(_ key: SlotKey) -> LayoutSlot {
        guard let l = layout(for: key.workspace), l.columns.indices.contains(key.column),
              l.columns[key.column].slots.indices.contains(key.slot) else { return LayoutSlot() }
        return l.columns[key.column].slots[key.slot]
    }

    private func openPlaceholders(_ keys: Set<SlotKey>) -> [(key: SlotKey, number: Int)] {
        let missing = keys.filter { placeholders[$0] == nil }
        guard !missing.isEmpty else { return [] }
        NSApp.setActivationPolicy(.regular)
        return missing.map { key in
            let w = PlaceholderWindow(key: key, slot: slot(key), manager: self)
            placeholders[key] = w
            w.alphaValue = 0  // until it is on its workspace
            w.orderFrontRegardless()
            return (key, w.windowNumber)
        }
    }

    private func close(_ keys: [SlotKey]) {
        for k in keys { placeholders.removeValue(forKey: k)?.orderOut(nil) }
    }

}

/// A plain window on an empty place. AeroSpace tiles it like any other window.
final class PlaceholderWindow: NSWindow, NSWindowDelegate {
    private let key: SlotKey
    private weak var manager: LayoutManager?

    init(key: SlotKey, slot: LayoutSlot, manager: LayoutManager) {
        self.key = key
        self.manager = manager
        // AeroSpace tiles windows with a close button and a working full screen button.
        super.init(contentRect: NSRect(x: 200, y: 200, width: 400, height: 300),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenPrimary]
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(white: 0.13, alpha: 1)
        animationBehavior = .none
        minSize = NSSize(width: 80, height: 60)
        delegate = self
        update(slot)
    }

    func update(_ slot: LayoutSlot) {
        guard let manager else { return }
        title = slot.name.map { "Place for \($0)" } ?? "Empty place"
        let host = NSHostingView(rootView: PlaceholderView(key: key, slot: slot, manager: manager))
        host.sizingOptions = []
        contentView = host
    }

    func windowWillClose(_ notification: Notification) { manager?.dismiss(key) }
}

struct PlaceholderView: View {
    let key: SlotKey
    let slot: LayoutSlot
    @ObservedObject var manager: LayoutManager

    var body: some View {
        // Windows of the app that are open somewhere else can be brought here.
        let elsewhere = manager.windows.first { $0.bundleId == slot.app && $0.workspace != key.workspace }
        VStack(spacing: 10) {
            if let app = slot.app {
                Image(nsImage: Icons.icon(app)).resizable().frame(width: 56, height: 56).opacity(0.75)
                Text(slot.name ?? app).font(.system(size: 15, weight: .semibold))
                if let elsewhere {
                    Button("Bring here from workspace \(elsewhere.workspace)") { manager.put(elsewhere, on: key) }
                } else {
                    Button("Open") { manager.open(app: app) }
                }
            } else {
                Image(systemName: "rectangle.dashed").font(.system(size: 40)).foregroundStyle(.tertiary)
                Text("Empty place").font(.system(size: 15, weight: .semibold))
                Text("The next window on this workspace goes here.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Menu("Choose…") {
                ForEach(manager.windows.filter { $0.workspace != key.workspace }) { w in
                    Button("\(w.appName) (workspace \(w.workspace))") { manager.put(w, on: key) }
                }
                Divider()
                Button("Open another app…", action: chooseApp)
            }
            .fixedSize()
            Button("Edit workspace \(key.workspace)…") { manager.onEdit?(key.workspace) }
                .buttonStyle(.link).font(.system(size: 11))
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func chooseApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let url = p.url { manager.open(url, on: key) }
    }
}
