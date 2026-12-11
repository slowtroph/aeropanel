import AppKit
import Foundation

/// Oldest AeroSpace with every command AeroPanel uses (`subscribe` arrived in 0.21.0); set in compat.json.
let minimumAeroSpace = AeroVersion(BuildInfo.minimumAeroSpace) ?? AeroVersion("0.21.0")!

/// A version such as `0.22.1-Beta`, compared by its numeric parts.
struct AeroVersion: Comparable, CustomStringConvertible {
    let parts: [Int]
    let text: String

    init?(_ text: String) {
        let core = text.split(separator: "-").first ?? ""
        let numbers = core.split(separator: ".").compactMap { Int($0) }
        guard !numbers.isEmpty else { return nil }
        parts = numbers
        self.text = text
    }

    var description: String { text }

    static func < (a: AeroVersion, b: AeroVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static func == (a: AeroVersion, b: AeroVersion) -> Bool { !(a < b) && !(b < a) }
}

/// What the panel can tell about AeroSpace.
enum AeroStatus: Equatable {
    case ok
    case notInstalled
    case notRunning
    case tooOld(String)
    case disabled
}

/// Talks to AeroSpace through its `aerospace` command line tool.
enum Aero {
    static let bundleId = "bobko.aerospace"

    /// Path of the `aerospace` CLI; empty when none was found.
    static var bin = resolve(nil)

    static var installed: Bool { !bin.isEmpty }

    /// The configured path first, then the usual install locations (Homebrew, Nix).
    static func resolve(_ configured: String?) -> String {
        var candidates: [String] = []
        if let configured, !configured.isEmpty {
            candidates.append((configured as NSString).expandingTildeInPath)
        }
        candidates += [
            "/opt/homebrew/bin/aerospace",
            "/usr/local/bin/aerospace",
            "/run/current-system/sw/bin/aerospace",
            NSHomeDirectory() + "/.nix-profile/bin/aerospace",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
    }

    /// An `aerospace <args>` process. There is no shell in between, so arguments need no quoting.
    static func process(_ args: [String]) -> Process {
        let p = Process()
        if installed {
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = ["aerospace"] + args
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        return p
    }

    @discardableResult
    static func run(_ args: [String]) -> (out: String, err: String, code: Int32) {
        let p = process(args)
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return ("", error.localizedDescription, -1) }
        let o = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return (o, e, p.terminationStatus)
    }

    static func lines(_ args: [String]) -> [String] {
        run(args).out.split(separator: "\n").map(String.init)
    }

    /// Versions from `aerospace --version`. `server` is nil while AeroSpace is not running.
    static func versions() -> (cli: String?, server: String?) {
        let r = run(["--version"])
        let text = r.out + "\n" + r.err
        func pick(_ marker: String) -> String? {
            guard let line = text.components(separatedBy: "\n").first(where: { $0.contains(marker) }) else { return nil }
            // A stopped AeroSpace reports "server version: Unknown. The server is not responding".
            guard let v = line.components(separatedBy: marker).last?.split(separator: " ").first.map(String.init),
                  v.first?.isNumber == true else { return nil }
            return v
        }
        return (pick("client version:"), pick("server version:"))
    }

    /// Runs a binding exactly as if its key was pressed. Returns an error message on failure.
    static func trigger(_ b: KeyBinding) -> String? {
        let r = run(["trigger-binding", "--mode", b.mode, "--", b.key])
        return r.code == 0 ? nil : "\(b.prettyKey): \((r.err + r.out).trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// Runs one plain command such as `workspace 3`. Returns an error message on failure.
    static func exec(_ command: String) -> String? {
        let r = run(command.split(separator: " ").map(String.init))
        return r.code == 0 ? nil : "\(command): \((r.err + r.out).trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// Starts AeroSpace.app.
    static func launchApp() {
        let ws = NSWorkspace.shared
        guard let url = ws.urlForApplication(withBundleIdentifier: bundleId) else { return }
        ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Keeps one `aerospace subscribe --all` process running and reports its events (one JSON object per line).
/// When AeroSpace quits or is not running yet, it keeps trying to reconnect.
final class EventStream {
    var onEvent: (([String: Any]) -> Void)?
    /// Called with the first event after every (re)connect, for example after AeroSpace restarted.
    var onConnect: (() -> Void)?
    private var process: Process?
    private var buffer = Data()
    private var fresh = true
    private var running = false
    /// Bumped on every start and stop, so a process that ended earlier cannot restart the stream.
    private var generation = 0

    func start() {
        running = true
        generation += 1
        let gen = generation
        fresh = true
        buffer.removeAll()
        let p = Aero.process(["subscribe", "--all"])
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.consume(data)
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.restart(gen) }
        }
        do {
            try p.run()
            process = p
        } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.restart(gen) }
        }
    }

    func stop() {
        running = false
        generation += 1
        process?.terminate()
        process = nil
    }

    private func restart(_ gen: Int) {
        if running && gen == generation { start() }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if fresh { fresh = false; onConnect?() }
            onEvent?(obj)
        }
    }
}
