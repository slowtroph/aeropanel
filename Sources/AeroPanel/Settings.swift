import AppKit
import Foundation

enum BuildInfo {
    private static let info = Bundle.main.infoDictionary ?? [:]
    static let appVersion = info["CFBundleShortVersionString"] as? String ?? "dev"
    /// AeroSpace version that build.sh found on the build machine, if any.
    static let builtAgainst: String? = {
        guard let v = info["AeroSpaceBuildVersion"] as? String, !v.isEmpty else { return nil }
        return v
    }()
    static let date = info["AeroPanelBuildDate"] as? String ?? ""
    /// AeroSpace version this release was tested with.
    static let testedWith = "0.22.1-Beta"

    static var aeroSpaceLine: String {
        if let v = builtAgainst { return "built against AeroSpace \(v)" }
        return "tested with AeroSpace \(testedWith)"
    }

    /// The version the running AeroSpace is compared with.
    static var reference: String { builtAgainst ?? testedWith }
}

enum Edge: String, Codable, CaseIterable, Identifiable {
    case left, right, top, bottom
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var vertical: Bool { self == .left || self == .right }
}

/// Where along its edge a panel shorter than the edge sits.
enum EdgeAlignment: String, Codable, CaseIterable, Identifiable {
    case start, center, end
    var id: String { rawValue }
    func label(for edge: Edge) -> String {
        switch self {
        case .center: return "Center"
        case .start: return edge.vertical ? "Top" : "Left"
        case .end: return edge.vertical ? "Bottom" : "Right"
        }
    }
}

/// Panel settings, stored in `$XDG_CONFIG_HOME/aeropanel/config.json` (default `~/.config/aeropanel/config.json`).
struct PanelConfig: Codable, Equatable {
    /// Screen edge the panel docks to.
    var edge: Edge = .right
    /// Position along the edge when `length` is below 1.
    var alignment: EdgeAlignment = .center
    /// Panel width at the left or right edge, in points.
    var width: Double = 470
    /// Panel height at the top or bottom edge, in points.
    var height: Double = 420
    /// Share of the edge the panel covers, 0.1 to 1.
    var length: Double = 1.0
    /// `main` (the screen with the menu bar), `mouse` (the screen with the pointer when the panel opens)
    /// or a screen name as shown in the settings.
    var screen: String = "main"
    /// Width of the strip that stays visible while collapsed, in points.
    var collapsedSize: Double = 6
    /// Seconds the pointer must rest on the strip before the panel opens.
    var expandDelay: Double = 0.15
    /// Seconds the pointer may be outside the panel before it collapses.
    var collapseDelay: Double = 0.4
    var animationDuration: Double = 0.18
    /// A pinned panel stays open.
    var pinned = false
    /// Path to the `aerospace` CLI. Empty: look in the usual places.
    var aerospacePath: String = ""

    static var url: URL {
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        let base = xdg.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("aeropanel/config.json")
    }

    /// The path with `~` for display.
    static var displayPath: String { (url.path as NSString).abbreviatingWithTildeInPath }

    init() {}

    /// Missing or invalid keys fall back to the defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PanelConfig()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        edge = value(.edge, d.edge)
        alignment = value(.alignment, d.alignment)
        width = value(.width, d.width)
        height = value(.height, d.height)
        length = value(.length, d.length)
        screen = value(.screen, d.screen)
        collapsedSize = value(.collapsedSize, d.collapsedSize)
        expandDelay = value(.expandDelay, d.expandDelay)
        collapseDelay = value(.collapseDelay, d.collapseDelay)
        animationDuration = value(.animationDuration, d.animationDuration)
        pinned = value(.pinned, d.pinned)
        aerospacePath = value(.aerospacePath, d.aerospacePath)
        clamp()
    }

    /// Keeps values in a usable range.
    mutating func clamp() {
        width = min(max(width, 200), 3000).rounded()
        height = min(max(height, 120), 3000).rounded()
        length = (min(max(length, 0.1), 1) * 100).rounded() / 100
        collapsedSize = min(max(collapsedSize, 2), 60)
        expandDelay = min(max(expandDelay, 0), 5)
        collapseDelay = min(max(collapseDelay, 0), 10)
        animationDuration = min(max(animationDuration, 0), 2)
    }

    /// Reads the settings and writes the defaults if there is no file yet. A file that cannot be read is left alone.
    static func load() -> (config: PanelConfig, error: String?) {
        guard let data = try? Data(contentsOf: url) else {
            let d = PanelConfig()
            d.save()
            return (d, nil)
        }
        do { return (try JSONDecoder().decode(PanelConfig.self, from: data), nil) }
        catch { return (PanelConfig(), "\(displayPath) is not valid JSON; using defaults") }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// Names for the connected screens; identical monitors get a number: `DELL U5226KW (2)`.
enum Screens {
    static func named() -> [(id: String, screen: NSScreen)] {
        var seen: [String: Int] = [:]
        return NSScreen.screens.map { s in
            let n = (seen[s.localizedName] ?? 0) + 1
            seen[s.localizedName] = n
            return (n == 1 ? s.localizedName : "\(s.localizedName) (\(n))", s)
        }
    }

    static func id(of screen: NSScreen) -> String? {
        named().first { $0.screen == screen }?.id
    }

    static func withPointer() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
    }
}
