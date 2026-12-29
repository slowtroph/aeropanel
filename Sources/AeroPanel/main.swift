import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var model: Model!
    var controller: PanelController!
    var layouts: LayoutManager!
    var editor: EditorController!
    let updates = UpdateChecker()
    private var edgeItems: [NSMenuItem] = []
    private var pinItem: NSMenuItem!
    private var loginItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loaded = PanelConfig.load()
        Aero.bin = Aero.resolve(loaded.config.aerospacePath)
        model = Model()
        layouts = LayoutManager(model: model)
        editor = EditorController(model: model, layouts: layouts)
        controller = PanelController(model: model, layouts: layouts, editor: editor, updates: updates, config: loaded.config, error: loaded.error)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.grid.3x3.square", accessibilityDescription: "AeroPanel")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(item("Show / Hide Panel", #selector(togglePanel), "p"))
        pinItem = item("Pinned", #selector(togglePin), "")
        menu.addItem(pinItem)
        menu.addItem(item("New Workspace…", #selector(newWorkspace), "n"))
        menu.addItem(item("Edit Current Workspace…", #selector(editWorkspace), "e"))
        let edgeMenu = NSMenu()
        for e in Edge.allCases {
            let i = item(e.label, #selector(chooseEdge(_:)), "")
            i.representedObject = e.rawValue
            edgeItems.append(i)
            edgeMenu.addItem(i)
        }
        let edgeItem = NSMenuItem(title: "Screen Edge", action: nil, keyEquivalent: "")
        edgeItem.submenu = edgeMenu
        menu.addItem(edgeItem)
        menu.addItem(item("Settings…", #selector(openSettings), ","))
        loginItem = item("Open at Login", #selector(toggleLogin), "")
        menu.addItem(loginItem)
        menu.addItem(item("Check for Updates", #selector(checkUpdates), ""))
        menu.addItem(.separator())
        menu.addItem(item("Reload AeroSpace Bindings", #selector(reload), "r"))
        menu.addItem(item("Open AeroSpace Config", #selector(openConfig), "o"))
        menu.addItem(item("Open Panel Config File", #selector(openPanelConfig), ""))
        menu.addItem(item("Reload Panel Config File", #selector(reloadPanelConfig), ""))
        menu.addItem(.separator())
        let info = NSMenuItem(title: "AeroPanel \(BuildInfo.appVersion) · \(BuildInfo.aeroSpaceLine)", action: nil, keyEquivalent: "")
        info.toolTip = BuildInfo.date.isEmpty ? nil : "Built \(BuildInfo.date)"
        menu.addItem(info)
        menu.addItem(item("Quit AeroPanel", #selector(quit), "q"))
        statusItem.menu = menu
    }

    /// `aeropanel://toggle`, `show`, `hide`, `pin`, `unpin`, `settings`, `new` or `edit`, for example from an AeroSpace binding:
    /// `exec-and-forget open -g aeropanel://toggle`
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "aeropanel" {
            let command = (url.host ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            switch command {
            case "toggle": controller.toggle()
            case "show", "open": controller.expand()
            case "hide", "close": controller.collapse(force: true)
            case "pin": controller.setPinned(true)
            case "unpin": controller.setPinned(false)
            case "settings": controller.openSettings()
            case "new": newWorkspace()
            case "edit": editWorkspace()
            default: NSLog("AeroPanel: unknown URL command %@", url.absoluteString)
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for i in edgeItems {
            i.state = (i.representedObject as? String) == controller.config.edge.rawValue ? .on : .off
        }
        pinItem.state = controller.pinned ? .on : .off
        loginItem.state = LoginItem.enabled ? .on : .off
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc func togglePanel() { controller.toggle() }
    @objc func newWorkspace() { editor.create() }
    @objc func editWorkspace() { if !model.focused.isEmpty { editor.edit(model.focused) } }
    @objc func togglePin() { controller.setPinned(!controller.pinned) }
    @objc func chooseEdge(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let edge = Edge(rawValue: raw) { controller.setEdge(edge) }
    }
    @objc func openSettings() { controller.openSettings() }
    @objc func toggleLogin() { controller.setLaunchAtLogin(!LoginItem.enabled) }
    @objc func checkUpdates() {
        updates.dismissed = nil
        updates.check()
        controller.openSettings()
    }
    @objc func reload() { model.loadConfig(); model.refresh() }
    @objc func openConfig() { NSWorkspace.shared.open(model.configURL) }
    @objc func openPanelConfig() { NSWorkspace.shared.open(PanelConfig.url) }
    @objc func reloadPanelConfig() { controller.reloadConfig() }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.saveNow()
        model?.stop()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
