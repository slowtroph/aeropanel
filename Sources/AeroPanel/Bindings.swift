import Foundation

struct KeyBinding: Identifiable, Hashable {
    let mode: String
    let key: String
    /// The binding's commands, split for display. Running a binding goes through `trigger-binding`.
    let commands: [String]
    var id: String { mode + ":" + key }
    /// First command that is not the trailing `mode main` of service-mode bindings.
    var primary: String { commands.first { $0 != "mode main" } ?? commands.first ?? "" }
    var prettyKey: String { Keys.pretty(key) }
    var label: String {
        let cmds = commands.count > 1 ? commands.filter { $0 != "mode main" } : commands
        // Commands chained with &&, || or | are shown as written.
        return cmds.map { $0.contains("&&") || $0.contains("|") ? $0 : Keys.describe($0) }.joined(separator: " + ")
    }
}

/// Bindings come from AeroSpace itself (`aerospace config --get`), so every syntax it accepts works here.
enum Bindings {
    /// The bindings of all modes, and the modes whose bindings came back in a form AeroPanel cannot read.
    static func load() -> (bindings: [KeyBinding], unreadable: [String]) {
        var result: [KeyBinding] = []
        var unreadable: [String] = []
        for mode in Aero.lines(["config", "--get", "mode", "--keys"]) {
            let r = Aero.run(["config", "--get", "mode.\(mode).binding", "--json"])
            guard r.code == 0 else { continue }
            guard let data = r.out.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                unreadable.append(mode)
                continue
            }
            for (key, value) in obj {
                let cmds: [String]
                if let s = value as? String { cmds = split(s) }
                else if let a = value as? [String] { cmds = a.flatMap(split) }
                else { continue }
                if !cmds.isEmpty { result.append(KeyBinding(mode: mode, key: key, commands: cmds)) }
            }
        }
        return (result, unreadable)
    }

    /// Splits `a; b` into its commands. Quoted text stays whole, and `exec-*` takes the rest of the line.
    static func split(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character?
        var rest = false
        for c in s {
            if rest { cur.append(c); continue }
            if let q = quote {
                cur.append(c)
                if c == q { quote = nil }
            } else if c == "'" || c == "\"" {
                quote = c
                cur.append(c)
            } else if c == ";" {
                out.append(cur)
                cur = ""
            } else {
                cur.append(c)
                if c == " " && cur.trimmingCharacters(in: .whitespaces).hasPrefix("exec-and-") { rest = true }
            }
        }
        out.append(cur)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// AeroSpace reports bindings sorted by key. The config file is read only to show them in the order written there.
    static func fileOrder(_ url: URL) -> [String: Int] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var mode: String?
        var order: [String: Int] = [:]
        for raw in text.components(separatedBy: .newlines) {
            let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("[") {
                let parts = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ".")
                mode = (parts.count == 3 && parts[0] == "mode" && parts[2] == "binding") ? String(parts[1]) : nil
                continue
            }
            guard let mode, let eq = line.firstIndex(of: "=") else { continue }
            let id = mode + ":" + normalize(String(line[..<eq]))
            if order[id] == nil {
                let n = order.count
                order[id] = n
            }
        }
        return order
    }

    static func sorted(_ bindings: [KeyBinding], by order: [String: Int]) -> [KeyBinding] {
        bindings.sorted { a, b in
            let ia = order[a.mode + ":" + normalize(a.key)] ?? Int.max
            let ib = order[b.mode + ":" + normalize(b.key)] ?? Int.max
            return ia != ib ? ia < ib : a.id < b.id
        }
    }

    /// `shift-alt-h` and `alt-shift-h` are the same key.
    static func normalize(_ key: String) -> String {
        key.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).lowercased()
            .split(separator: "-").sorted().joined(separator: "-")
    }

    static func stripComment(_ s: String) -> String {
        var quote: Character?
        for (i, c) in zip(s.indices, s) {
            if let q = quote { if c == q { quote = nil } }
            else if c == "'" || c == "\"" { quote = c }
            else if c == "#" { return String(s[..<i]) }
        }
        return s
    }
}

enum Keys {
    static let mods = ["cmd": "⌘", "alt": "⌥", "ctrl": "⌃", "shift": "⇧"]
    static let names = [
        "slash": "/", "comma": ",", "period": ".", "minus": "−", "equal": "=", "semicolon": ";",
        "quote": "'", "backtick": "`", "backslash": "\\", "leftSquareBracket": "[", "rightSquareBracket": "]",
        "tab": "⇥", "esc": "⎋", "backspace": "⌫", "enter": "↩", "space": "␣", "forwardDelete": "⌦",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "pageUp": "⇞", "pageDown": "⇟",
        "home": "↖", "end": "↘", "sectionSign": "§",
    ]

    /// `ctrl-alt-h` → `⌃⌥H`
    static func pretty(_ key: String) -> String {
        key.split(separator: "-").map(String.init).map { mods[$0] ?? names[$0] ?? $0.uppercased() }.joined()
    }

    /// Short description of an AeroSpace command; unknown commands are shown as written.
    static func describe(_ cmd: String) -> String {
        let p = cmd.split(separator: " ").map(String.init)
        let last = p.last ?? ""
        switch p.first ?? "" {
        case "layout":
            if p.contains("floating") { return "Toggle floating / tiling" }
            if p.contains("tiles") { return "Layout: tiles (h ↔ v)" }
            if p.contains("accordion") { return "Layout: accordion (h ↔ v)" }
        case "resize": return "Resize \(last)"
        case "workspace-back-and-forth": return "Previous workspace"
        case "move-workspace-to-monitor": return "Move workspace to next monitor"
        case "mode": return "Mode: \(last)"
        case "reload-config": return "Reload config"
        case "flatten-workspace-tree": return "Reset layout"
        case "close-all-windows-but-current": return "Close all other windows"
        case "join-with": return "Join with \(last)"
        case "focus": return "Focus \(last)"
        case "move": return "Move \(last)"
        case "workspace": return "Workspace \(last)"
        case "move-node-to-workspace": return "Move window to \(last)"
        default: break
        }
        if cmd.contains("aeropanel://") { return "AeroPanel: \(cmd.components(separatedBy: "aeropanel://").last ?? "")" }
        return cmd
    }
}
