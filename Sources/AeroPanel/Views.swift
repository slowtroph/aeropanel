import AppKit
import SwiftUI

struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.12)))
            .foregroundStyle(.secondary)
    }
}

struct SectionTitle: View {
    let title: String
    var hint: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).kerning(0.8).foregroundStyle(.secondary)
            Spacer()
            if let hint { Text(hint).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1) }
        }
    }
}

struct WorkspaceTile: View {
    let ws: WorkspaceInfo
    let focused: Bool
    let visible: Bool
    let kept: Bool
    let goKey: String?
    let onGo: () -> Void
    let onMove: () -> Void
    let onEdit: () -> Void
    let onStopKeeping: () -> Void

    var body: some View {
        Button {
            NSEvent.modifierFlags.contains(.shift) ? onMove() : onGo()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(ws.name).font(.system(size: 15, weight: .bold, design: .rounded))
                    if kept {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                            .help("Kept: AeroPanel restores its layout")
                    }
                    Spacer(minLength: 2)
                    if let goKey { KeyCap(goKey) }
                }
                HStack(spacing: 2) {
                    ForEach(Array(ws.apps.prefix(4).enumerated()), id: \.offset) { _, app in
                        Image(nsImage: Icons.icon(app.bundleId)).resizable().frame(width: 14, height: 14).help(app.name)
                    }
                    if ws.apps.count > 4 {
                        Text("+\(ws.apps.count - 4)").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 14)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8).fill(
                    focused ? Color.accentColor.opacity(0.6)
                        : visible ? Color.accentColor.opacity(0.22)
                        : Color.white.opacity(ws.apps.isEmpty ? 0.04 : 0.1))
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: focused ? 1.5 : 0))
            .opacity(ws.apps.isEmpty && !focused ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ws.apps.map(\.name).joined(separator: ", "))
        .contextMenu {
            Button("Switch to workspace \(ws.name)", action: onGo)
            Button("Move focused window here", action: onMove)
            Divider()
            Button("Edit layout…", action: onEdit)
            if kept { Button("Stop keeping this workspace", action: onStopKeeping) }
        }
    }
}

struct DPad: View {
    let title: String
    let verb: String
    @ObservedObject var model: Model

    private let rows: [[String?]] = [[nil, "up", nil], ["left", nil, "right"], [nil, "down", nil]]
    private let arrows = ["up": "arrow.up", "down": "arrow.down", "left": "arrow.left", "right": "arrow.right"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: title)
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<3, id: \.self) { r in
                    GridRow {
                        ForEach(0..<3, id: \.self) { c in
                            if let dir = rows[r][c], let b = model.binding("\(verb) \(dir)") {
                                Button { model.run(b) } label: {
                                    VStack(spacing: 2) {
                                        Image(systemName: arrows[dir]!).font(.system(size: 13, weight: .semibold))
                                        KeyCap(b.prettyKey)
                                    }
                                    .frame(width: 52, height: 42)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(b.label)
                            } else {
                                Color.clear.frame(width: 52, height: 42)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct ActionRow: View {
    let binding: KeyBinding
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            HStack {
                Text(binding.label).font(.system(size: 12)).lineLimit(1)
                Spacer()
                KeyCap(binding.prettyKey)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hover ? 0.12 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(binding.commands.joined(separator: " ; "))
    }
}

/// Shown when a newer AeroPanel release is out. Says what to run, or that AeroSpace needs an update first.
struct UpdateBanner: View {
    @ObservedObject var model: Model
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        if let u = updates.newer, updates.dismissed != u.version {
            let running = AeroVersion(model.aeroVersion)
            let needsAeroUpdate = running.flatMap { r in AeroVersion(u.minimumAeroSpace).map { r < $0 } } ?? false
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                    Text("AeroPanel \(u.version) is available").font(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 4)
                    Button("What's new") { NSWorkspace.shared.open(u.url) }
                    Button("Later") { updates.dismissed = u.version }
                }
                if !u.checkedWith.isEmpty {
                    Text("Checked with AeroSpace \(u.checkedWith).").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if needsAeroUpdate {
                    Text("It needs AeroSpace \(u.minimumAeroSpace) or newer. Update AeroSpace first.")
                        .font(.system(size: 10)).foregroundStyle(.orange)
                } else {
                    HStack {
                        Text(BuildInfo.updateCommand).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(BuildInfo.updateCommand, forType: .string)
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.14)))
        }
    }
}

/// Shown when AeroSpace cannot be used right now.
struct StatusBanner: View {
    @ObservedObject var model: Model

    var body: some View {
        switch model.status {
        case .ok:
            EmptyView()
        case .notInstalled:
            banner("xmark.octagon.fill", .red, "AeroSpace not found",
                   "Install AeroSpace, or set \"aerospacePath\" in \(PanelConfig.displayPath).") {
                Button("Install guide") {
                    NSWorkspace.shared.open(URL(string: "https://nikitabobko.github.io/AeroSpace/guide#installation")!)
                }
            }
        case .notRunning:
            banner("pause.circle.fill", .orange, "AeroSpace is not running",
                   "The panel reconnects as soon as AeroSpace runs.") {
                Button("Start AeroSpace") { Aero.launchApp() }
            }
        case .tooOld(let v):
            banner("exclamationmark.triangle.fill", .orange, "AeroSpace \(v) is too old",
                   "AeroPanel needs AeroSpace \(minimumAeroSpace) or newer.") { EmptyView() }
        case .disabled:
            banner("power", .orange, "AeroSpace is disabled", "It ignores all commands until enabled.") {
                Button("Enable") { model.run(["enable on"]) }
            }
        }
    }

    private func banner<Action: View>(_ icon: String, _ color: Color, _ title: String, _ detail: String,
                                      @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            action().controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.15)))
    }
}

/// Panel settings, opened with the gear button. Changes apply at once and are saved to the config file.
struct SettingsView: View {
    @ObservedObject var panel: PanelController
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        let c = panel.config
        let screens = Screens.named().map(\.id)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Settings", hint: PanelConfig.displayPath)
            row("Edge") {
                Picker("Edge", selection: panel.binding(\.edge)) {
                    ForEach(Edge.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            row(c.edge.vertical ? "Height" : "Width") {
                Slider(value: panel.binding(\.length), in: 0.1...1, step: 0.05)
                value("\(Int((c.length * 100).rounded())) %")
            }
            row("Position") {
                Picker("Position", selection: panel.binding(\.alignment)) {
                    ForEach(EdgeAlignment.allCases) { Text($0.label(for: c.edge)).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .disabled(c.length >= 1)
            }
            if c.edge.vertical {
                row("Width") {
                    Slider(value: panel.binding(\.width), in: 250...1200, step: 10)
                    value("\(Int(c.width)) pt")
                }
            } else {
                row("Depth") {
                    Slider(value: panel.binding(\.height), in: 150...1000, step: 10)
                    value("\(Int(c.height)) pt")
                }
            }
            row("Screen") {
                Picker("Screen", selection: panel.binding(\.screen)) {
                    Text("Main screen (menu bar)").tag("main")
                    Text("Screen with the pointer").tag("mouse")
                    ForEach(screens, id: \.self) { Text($0).tag($0) }
                    if !["main", "mouse"].contains(c.screen) && !screens.contains(c.screen) {
                        Text("\(c.screen) (not connected)").tag(c.screen)
                    }
                }
                .labelsHidden()
            }
            Toggle("Open at login", isOn: Binding(get: { panel.launchAtLogin }, set: { panel.setLaunchAtLogin($0) }))
                .font(.system(size: 11))
            if let msg = panel.loginItemMessage {
                Text(msg).font(.system(size: 10)).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Toggle("Check for updates daily", isOn: panel.binding(\.checkForUpdates)).font(.system(size: 11))
                Spacer()
                Button("Check now") { updates.check() }.controlSize(.small).disabled(updates.checking)
            }
            Text(updates.summary).font(.system(size: 10)).foregroundStyle(.secondary)
            Text("Keyboard: bind `exec-and-forget open -g aeropanel://toggle` to a key in your AeroSpace config.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Edit config file") { NSWorkspace.shared.open(PanelConfig.url) }
                Spacer()
                Button("Done") { panel.settingsOpen = false }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).frame(width: 58, alignment: .leading)
            content()
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
    }
}

struct ContentView: View {
    @ObservedObject var model: Model
    @ObservedObject var panel: PanelController
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var layouts: LayoutManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                titleRow
                if panel.settingsOpen { SettingsView(panel: panel, updates: updates) }
                UpdateBanner(model: model, updates: updates)
                StatusBanner(model: model)
                if model.status == .ok, let problem = model.outputProblem {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "questionmark.diamond.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Unexpected answer from AeroSpace \(model.aeroVersion)").font(.system(size: 11, weight: .semibold))
                            Text("\(problem) An AeroPanel update may fix this.").font(.system(size: 10)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button("Check for updates") { updates.check() }.controlSize(.small)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
                }
                header

                if model.mode != "main" && model.status == .ok {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text("Mode “\(model.mode)” is active – keys use its bindings")
                            .font(.system(size: 11))
                        Spacer()
                        Button("Back to main") { model.run(["mode main"]) }.controlSize(.small)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.15)))
                }

                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: "Workspaces", hint: "Click: switch · ⇧-click: move window here")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) {
                        ForEach(model.workspaces) { ws in
                            let go = model.binding("workspace \(ws.name)")
                            let move = model.binding("move-node-to-workspace \(ws.name)")
                            WorkspaceTile(
                                ws: ws,
                                focused: ws.name == model.focused,
                                visible: model.visible.contains(ws.name),
                                kept: layouts.layout(for: ws.name) != nil,
                                goKey: go?.prettyKey,
                                onGo: { go.map(model.run) ?? model.run(["workspace \(ws.name)"]) },
                                onMove: { move.map(model.run) ?? model.run(["move-node-to-workspace \(ws.name)"]) },
                                onEdit: { panel.editor.edit(ws.name) },
                                onStopKeeping: { layouts.stopKeeping(ws.name) }
                            )
                        }
                        Button { panel.editor.create() } label: {
                            Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("New workspace with a layout")
                        .accessibilityLabel("New workspace")
                    }
                    if let problem = layouts.storeError {
                        Text(problem).font(.system(size: 10)).foregroundStyle(.orange)
                    }
                }

                HStack(alignment: .top, spacing: 24) {
                    DPad(title: "Focus", verb: "focus", model: model)
                    DPad(title: "Move window", verb: "move", model: model)
                    Spacer(minLength: 0)
                }

                actionSection(title: "Actions", bindings: model.otherMainBindings)

                ForEach(model.modes.filter { $0 != "main" }, id: \.self) { mode in
                    actionSection(
                        title: "Mode: \(mode)" + (model.mode == mode ? " (active)" : ""),
                        bindings: model.bindings.filter { $0.mode == mode })
                }
            }
            .padding(14)
        }
    }

    /// App version and the AeroSpace version it was built for; warns when the running one differs.
    private var titleRow: some View {
        HStack(spacing: 6) {
            Text("AeroPanel \(BuildInfo.appVersion)").font(.system(size: 11, weight: .semibold))
            Text("· \(BuildInfo.aeroSpaceLine)")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .help(BuildInfo.details)
            if let running = AeroVersion(model.aeroVersion), let checked = AeroVersion(BuildInfo.checkedWith), checked < running {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("AeroSpace \(running.text) is newer than the version this AeroPanel was checked with (\(checked.text)). It usually works; look for an AeroPanel update if something does not.")
            }
            if let err = panel.configError {
                Image(systemName: "doc.badge.gearshape").foregroundStyle(.red).help(err)
            }
            Spacer(minLength: 4)
            Button { panel.settingsOpen.toggle() } label: {
                Image(systemName: panel.settingsOpen ? "gearshape.fill" : "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            Button { panel.setPinned(!panel.pinned) } label: {
                Image(systemName: panel.pinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.borderless)
            .help(panel.pinned ? "Pinned: stays open" : "Pin open")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(model.focused.isEmpty ? "–" : model.focused)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .frame(minWidth: 34, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.6)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Active workspace").font(.system(size: 12, weight: .semibold))
                Text("Mode: \(model.mode) · \(model.bindings.count) bindings")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            if let err = model.error {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).help(err)
            }
            Button {
                model.loadConfig()
                model.refresh()
            } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Reload bindings from AeroSpace")
        }
    }

    @ViewBuilder
    private func actionSection(title: String, bindings: [KeyBinding]) -> some View {
        if !bindings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: title)
                ForEach(bindings) { b in ActionRow(binding: b) { model.run(b) } }
            }
        }
    }
}

extension Model {
    var modes: [String] {
        var seen: [String] = []
        for b in bindings where !seen.contains(b.mode) { seen.append(b.mode) }
        return seen.sorted { $0 == "main" ? true : $1 == "main" ? false : $0 < $1 }
    }

    func binding(_ command: String, mode: String = "main") -> KeyBinding? {
        bindings.first { $0.mode == mode && $0.primary == command }
    }

    /// Main-mode bindings not already shown in the workspace grid or the direction pads.
    var otherMainBindings: [KeyBinding] {
        let dpad = Set(["focus", "move"].flatMap { v in ["left", "right", "up", "down"].map { "\(v) \($0)" } })
        return bindings.filter { b in
            b.mode == "main"
                && !b.primary.hasPrefix("workspace ")
                && !b.primary.hasPrefix("move-node-to-workspace ")
                && !dpad.contains(b.primary)
        }
    }
}
