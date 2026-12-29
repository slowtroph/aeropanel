import AppKit
import ServiceManagement
import SwiftUI

final class EdgePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Keeps AeroSpace from managing the panel as a window while AeroPanel opens placeholders.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .unknown }
}

/// Panel background; reports when the pointer enters or leaves the panel.
final class TrackingView: NSVisualEffectView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

/// "Open at login", through the macOS login items.
enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns a message for the user when something needs attention.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            return error.localizedDescription
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            return "Allow AeroPanel in System Settings → General → Login Items."
        }
        return nil
    }
}

/// Docks the panel to a screen edge: a thin strip while collapsed. It slides open when the pointer rests on
/// the strip (or on `aeropanel://toggle`) and collapses when the pointer leaves, another app is clicked
/// or AeroSpace moves the focus.
final class PanelController: NSObject, ObservableObject {
    @Published private(set) var config: PanelConfig
    @Published private(set) var configError: String?
    /// While the settings are open the panel only collapses on a click elsewhere.
    @Published var settingsOpen = false {
        didSet { if oldValue && !settingsOpen { scheduleCollapse() } }
    }
    @Published private(set) var launchAtLogin = LoginItem.enabled
    @Published private(set) var loginItemMessage: String?
    var pinned: Bool { config.pinned }
    private(set) var expanded = true

    let panel: EdgePanel
    let updates: UpdateChecker
    let layouts: LayoutManager
    let editor: EditorController
    private let model: Model
    private let background = TrackingView()
    private var hosting: NSHostingView<ContentView>!
    private let grip = NSView()
    /// Screen the panel is on when `screen` is `mouse`.
    private var pointerScreen: String?
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?
    private var menuOpen = false
    /// Set once the pointer was over the open panel. A panel opened from the keyboard or menu bar
    /// does not time out before that.
    private var mouseWasInside = false
    private var observers: [Any] = []

    init(model: Model, layouts: LayoutManager, editor: EditorController, updates: UpdateChecker, config: PanelConfig, error: String?) {
        self.model = model
        self.layouts = layouts
        self.editor = editor
        self.updates = updates
        self.config = config
        configError = error
        panel = EdgePanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        // Non-activating: clicking the panel does not take the focus from the window AeroSpace acts on.
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.appearance = NSAppearance(named: .vibrantDark)
        panel.title = "AeroPanel"

        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.masksToBounds = true
        background.onEnter = { [weak self] in self?.pointerEntered() }
        background.onExit = { [weak self] in self?.pointerExited() }

        let host = NSHostingView(rootView: ContentView(model: model, panel: self, updates: updates, layouts: layouts))
        host.sizingOptions = []
        background.addSubview(host)
        hosting = host

        grip.wantsLayer = true
        grip.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        grip.layer?.cornerRadius = 1.5
        background.addSubview(grip)

        panel.contentView = background
        layout()
        panel.orderFrontRegardless()
        updates.enabled = config.checkForUpdates

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = true
        })
        observers.append(nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.menuOpen = false
            if self.mouseWasInside { self.scheduleCollapse() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.layout()
        })
        // A click into another app counts as leaving the panel.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            self?.collapseIfOutside(clicked: true)
        }) { observers.append(m) }

        // Shown open for a moment at start, then docked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.model.onFocusEvent = { [weak self] in self?.collapseIfOutside() }
            self.collapseIfOutside()
        }
    }

    // MARK: Settings

    /// A SwiftUI binding to one setting; changes are applied at once and saved shortly after.
    func binding<T: Equatable>(_ keyPath: WritableKeyPath<PanelConfig, T>) -> Binding<T> {
        Binding(get: { [unowned self] in self.config[keyPath: keyPath] },
                set: { [unowned self] value in self.update { $0[keyPath: keyPath] = value } })
    }

    func update(_ change: (inout PanelConfig) -> Void) {
        var c = config
        change(&c)
        c.clamp()
        guard c != config else { return }
        let old = config
        config = c
        scheduleSave()
        if c.aerospacePath != old.aerospacePath {
            Aero.bin = Aero.resolve(c.aerospacePath)
            model.restart()
        }
        updates.enabled = c.checkForUpdates
        // Lay out again only when the geometry changed.
        var geometry = old
        geometry.pinned = c.pinned
        geometry.expandDelay = c.expandDelay
        geometry.collapseDelay = c.collapseDelay
        geometry.aerospacePath = c.aerospacePath
        geometry.checkForUpdates = c.checkForUpdates
        if geometry != c { layout() }
    }

    func setPinned(_ on: Bool) {
        update { $0.pinned = on }
        if on { expand() } else { scheduleCollapse() }
    }

    func setEdge(_ edge: Edge) { update { $0.edge = edge } }

    func setLaunchAtLogin(_ on: Bool) {
        loginItemMessage = LoginItem.set(on)
        launchAtLogin = LoginItem.enabled
    }

    func openSettings() {
        expand()
        settingsOpen = true
    }

    /// Reads the settings file again, for changes made in an editor.
    func reloadConfig() {
        saveWork?.cancel()
        let loaded = PanelConfig.load()
        let old = config
        config = loaded.config
        configError = loaded.error
        if old.aerospacePath != config.aerospacePath {
            Aero.bin = Aero.resolve(config.aerospacePath)
            model.restart()
        }
        updates.enabled = config.checkForUpdates
        layout()
        if config.pinned { expand() }
    }

    /// Writes a pending change now (on quit).
    func saveNow() {
        guard let work = saveWork, !work.isCancelled else { return }
        work.perform()
        work.cancel()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.config.save()
            self.configError = nil
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: Open and close

    func expand() {
        expandWork?.cancel()
        collapseWork?.cancel()
        var moved = false
        if config.screen == "mouse", let s = Screens.withPointer(), let id = Screens.id(of: s), id != pointerScreen {
            pointerScreen = id
            moved = true
        }
        if expanded {
            if moved { layout() }
            return
        }
        if moved { layout() }  // move the strip to the pointer's screen first
        expanded = true
        place(animated: true)
        model.refresh()
    }

    /// `force` also collapses a pinned panel or one with open settings.
    func collapse(force: Bool = false) {
        expandWork?.cancel()
        collapseWork?.cancel()
        guard expanded, force || (!pinned && !menuOpen && !settingsOpen) else { return }
        expanded = false
        mouseWasInside = false
        if settingsOpen { settingsOpen = false }
        place(animated: true)
    }

    func toggle() {
        if expanded { collapse(force: true) } else { expand() }
    }

    private func pointerEntered() {
        collapseWork?.cancel()
        if expanded { mouseWasInside = true; return }
        expandWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panel.frame.contains(NSEvent.mouseLocation) else { return }
            self.mouseWasInside = true
            self.expand()
        }
        expandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + config.expandDelay, execute: work)
    }

    private func pointerExited() {
        expandWork?.cancel()
        scheduleCollapse()
    }

    func scheduleCollapse() {
        collapseWork?.cancel()
        guard expanded, !pinned else { return }
        let work = DispatchWorkItem { [weak self] in self?.collapseIfOutside() }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + config.collapseDelay, execute: work)
    }

    /// `clicked`: the user clicked into another app, which also closes open settings.
    private func collapseIfOutside(clicked: Bool = false) {
        guard expanded, !pinned, !menuOpen, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        // Not while a slider is being dragged or the settings are open.
        if !clicked && (settingsOpen || NSEvent.pressedMouseButtons != 0) { return }
        collapse(force: clicked)
    }

    // MARK: Geometry

    /// Sizes the panel for the current settings. The SwiftUI content stays, with its state.
    func layout() {
        let full = targetFrame(expanded: true)
        panel.setFrame(full, display: false)
        hosting.frame = background.bounds
        // The content keeps its size and stays on the side facing the screen center,
        // so collapsing slides it out of view toward the edge.
        switch config.edge {
        case .right: hosting.autoresizingMask = [.height, .maxXMargin]
        case .left: hosting.autoresizingMask = [.height, .minXMargin]
        case .top: hosting.autoresizingMask = [.width, .maxYMargin]
        case .bottom: hosting.autoresizingMask = [.width, .minYMargin]
        }
        let g = config.edge.vertical ? NSSize(width: 3, height: 44) : NSSize(width: 44, height: 3)
        grip.frame = NSRect(x: (full.width - g.width) / 2, y: (full.height - g.height) / 2, width: g.width, height: g.height)
        grip.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        place(animated: false)
    }

    private func place(animated: Bool) {
        let frame = targetFrame(expanded: expanded)
        let open = expanded
        let radius: CGFloat = open ? 10 : CGFloat(config.collapsedSize) / 2
        if open { background.layer?.cornerRadius = radius }
        let finish = { [weak self] in
            guard let self, self.expanded == open else { return }
            self.background.layer?.cornerRadius = radius
        }
        guard animated, config.animationDuration > 0 else {
            panel.setFrame(frame, display: true)
            hosting.alphaValue = open ? 1 : 0
            grip.alphaValue = open ? 0 : 1
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = config.animationDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
            hosting.animator().alphaValue = open ? 1 : 0
            grip.animator().alphaValue = open ? 0 : 1
        }, completionHandler: finish)
    }

    private func targetScreen() -> NSScreen? {
        switch config.screen {
        case "main", "":
            return NSScreen.screens.first
        case "mouse":
            return Screens.named().first { $0.id == pointerScreen }?.screen ?? Screens.withPointer() ?? NSScreen.screens.first
        default:
            return Screens.named().first { $0.id == config.screen }?.screen ?? NSScreen.screens.first
        }
    }

    private func targetFrame(expanded: Bool) -> NSRect {
        guard let vf = targetScreen()?.visibleFrame else { return .zero }
        let c = CGFloat(config.collapsedSize)
        let a = config.alignment
        switch config.edge {
        case .left, .right:
            let w = expanded ? min(CGFloat(config.width), vf.width) : c
            let h = vf.height * CGFloat(config.length)
            let x = config.edge == .right ? vf.maxX - w : vf.minX
            let y = a == .start ? vf.maxY - h : a == .end ? vf.minY : vf.midY - h / 2
            return NSRect(x: x, y: y, width: w, height: h)
        case .top, .bottom:
            let h = expanded ? min(CGFloat(config.height), vf.height) : c
            let w = vf.width * CGFloat(config.length)
            let y = config.edge == .top ? vf.maxY - h : vf.minY
            let x = a == .start ? vf.minX : a == .end ? vf.maxX - w : vf.midX - w / 2
            return NSRect(x: x, y: y, width: w, height: h)
        }
    }
}
