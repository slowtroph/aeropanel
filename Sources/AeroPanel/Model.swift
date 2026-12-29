import AppKit
import Foundation

struct AppRef: Hashable { let name: String; let bundleId: String }

struct WorkspaceInfo: Identifiable, Equatable {
    let name: String
    var apps: [AppRef]
    var id: String { name }
}

/// AeroSpace state shown in the panel. Updates on AeroSpace events, with a slow poll as a safety net.
final class Model: ObservableObject {
    @Published var bindings: [KeyBinding] = []
    @Published var workspaces: [WorkspaceInfo] = []
    @Published var focused = ""
    @Published var visible: Set<String> = []
    @Published var mode = "main"
    @Published var error: String?
    @Published var status: AeroStatus = .ok
    /// Version of the running AeroSpace server; empty while unknown.
    @Published var aeroVersion = ""
    /// AeroSpace answered in a form AeroPanel does not understand (it may have changed its output).
    @Published var bindingsProblem: String?
    @Published var listProblem: String?
    @Published var eventProblem: String?
    var outputProblem: String? { bindingsProblem ?? listProblem ?? eventProblem }
    /// Every window except AeroPanel's own.
    private(set) var windows: [WindowInfo] = []
    /// Called after every refresh that AeroSpace answered.
    var onWindows: (([WindowInfo]) -> Void)?
    /// Called when AeroSpace starts answering, for example after a restart.
    var onReconnect: (() -> Void)?
    /// Called when AeroSpace moves the focus; the panel uses it to collapse.
    var onFocusEvent: (() -> Void)?

    /// Path of the config AeroSpace actually loaded.
    private(set) var configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".aerospace.toml")
    private var timer: Timer?
    private var pendingRefresh: DispatchWorkItem?
    private let events = EventStream()
    /// Runs every AeroSpace command, one after the other.
    let queue = DispatchQueue(label: "aeropanel.aerospace")
    /// Only used on `queue`.
    private var serverVersion = ""

    init() {
        loadVersion()
        loadConfig()
        refresh()
        events.onConnect = { [weak self] in
            self?.loadVersion()
            self?.loadConfig()
            self?.onReconnect?()
        }
        events.onEvent = { [weak self] e in self?.handle(e) }
        events.start()
        // Safety net: closing or moving a window sends no event of its own,
        // and this notices AeroSpace starting or stopping.
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stop() { events.stop() }

    /// Starts over, for example after the path to `aerospace` changed.
    func restart() {
        events.stop()
        loadVersion()
        loadConfig()
        refresh()
        events.start()
    }

    private func handle(_ e: [String: Any]) {
        let event = e["_event"] as? String
        if event == nil && eventProblem == nil { eventProblem = "aerospace subscribe sent events without a name." }
        switch event {
        case "mode-changed":
            if let m = e["mode"] as? String, mode != m { mode = m }
        case "focused-workspace-changed":
            if let w = e["workspace"] as? String, focused != w { focused = w }
        case "binding-triggered":
            // Loaded bindings only change on reload-config.
            if let key = e["binding"] as? String, let m = e["mode"] as? String,
               bindings.contains(where: { $0.mode == m && $0.key == key && $0.commands.contains("reload-config") }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.loadConfig() }
            }
        default: break
        }
        if event == "focus-changed" || event == "focused-workspace-changed" { onFocusEvent?() }
        scheduleRefresh()
    }

    /// Events arrive in bursts; one refresh shortly after the last one is enough.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func loadVersion() {
        queue.async {
            let v = Aero.versions().server ?? ""
            self.serverVersion = v
            DispatchQueue.main.async { if self.aeroVersion != v { self.aeroVersion = v } }
        }
    }

    func loadConfig() {
        let fallback = configURL
        queue.async {
            let url = Aero.lines(["config", "--config-path"]).first.map { URL(fileURLWithPath: $0) } ?? fallback
            let result = Bindings.load()
            let loaded = Bindings.sorted(result.bindings, by: Bindings.fileOrder(url))
            let problem = result.unreadable.isEmpty ? nil
                : "Could not read the bindings of mode \(result.unreadable.joined(separator: ", "))."
            DispatchQueue.main.async {
                self.configURL = url
                if self.bindingsProblem != problem { self.bindingsProblem = problem }
                // Keep the last known bindings while AeroSpace is not answering.
                if !loaded.isEmpty && self.bindings != loaded { self.bindings = loaded }
            }
        }
    }

    func refresh() {
        queue.async {
            let probe = Aero.run(["list-modes", "--current"])
            var status = AeroStatus.ok
            if probe.code != 0 {
                if !Aero.installed { status = .notInstalled }
                else if (probe.err + probe.out).contains("disabled") { status = .disabled }
                else { status = .notRunning }
                // Read the version again when AeroSpace comes back; it may have been updated.
                if status == .notRunning && !self.serverVersion.isEmpty {
                    self.serverVersion = ""
                    DispatchQueue.main.async { self.aeroVersion = "" }
                }
            } else if self.serverVersion.isEmpty {
                // AeroSpace answers but its version is not known yet (it was started after AeroPanel).
                self.serverVersion = Aero.versions().server ?? ""
                let v = self.serverVersion
                DispatchQueue.main.async { if self.aeroVersion != v { self.aeroVersion = v } }
            }
            if status == .ok, let v = AeroVersion(self.serverVersion), v < minimumAeroSpace {
                status = .tooOld(v.text)
            }
            DispatchQueue.main.async {
                if self.status != status { self.status = status }
                if status == .ok && self.bindings.isEmpty { self.loadConfig() }
            }
            guard probe.code == 0 else { return }

            let mode = probe.out.split(separator: "\n").first.map(String.init) ?? "main"
            var apps: [String: [AppRef]] = [:]
            var badLines = 0
            var windows: [WindowInfo] = []
            let list = Aero.run(["list-windows", "--all", "--format", WindowInfo.format])
            for l in list.out.split(separator: "\n").map(String.init) {
                guard let w = WindowInfo(line: l) else { badLines += 1; continue }
                if w.bundleId == Bundle.main.bundleIdentifier { continue }
                windows.append(w)
                apps[w.workspace, default: []].append(AppRef(name: w.appName, bundleId: w.bundleId))
            }
            var ws: [WorkspaceInfo] = []
            var focused = ""
            var visible: Set<String> = []
            for l in Aero.lines(["list-workspaces", "--all", "--format",
                                 "%{workspace}|%{workspace-is-focused}|%{workspace-is-visible}"]) {
                let f = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 3 else { badLines += 1; continue }
                let name = f.dropLast(2).joined(separator: "|")
                ws.append(WorkspaceInfo(name: name, apps: apps[name] ?? []))
                if f[f.count - 2] == "true" { focused = name }
                if f[f.count - 1] == "true" { visible.insert(name) }
            }
            DispatchQueue.main.async {
                if self.workspaces != ws { self.workspaces = ws }
                if self.focused != focused { self.focused = focused }
                if self.visible != visible { self.visible = visible }
                if self.mode != mode { self.mode = mode }
                let problem = badLines == 0 ? nil : "AeroSpace listed workspaces or windows in an unexpected format."
                if self.listProblem != problem { self.listProblem = problem }
                if list.code == 0 && badLines == 0 {
                    self.windows = windows
                    self.onWindows?(windows)
                }
            }
        }
    }

    func run(_ b: KeyBinding) {
        queue.async {
            let err = Aero.trigger(b)
            DispatchQueue.main.async { self.error = err }
            self.refresh()
        }
    }

    /// Plain commands that have no binding, such as `enable on` or `workspace 3`.
    func run(_ commands: [String]) {
        queue.async {
            var err: String?
            for c in commands {
                if let e = Aero.exec(c) { err = e; break }
            }
            DispatchQueue.main.async { self.error = err }
            self.refresh()
        }
    }
}

enum Icons {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ bundleId: String) -> NSImage {
        if let i = cache[bundleId] { return i }
        let img: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            img = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            img = NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        }
        cache[bundleId] = img
        return img
    }
}
