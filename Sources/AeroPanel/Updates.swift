import AppKit
import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    /// Newest AeroSpace that release was checked with.
    let checkedWith: String
    /// Oldest AeroSpace that release works with.
    let minimumAeroSpace: String
    let url: URL
}

/// Looks for a newer AeroPanel release on GitHub: shortly after start and then once a day.
/// Two requests: the latest release, then its `compat.json`. Can be turned off with `checkForUpdates`.
final class UpdateChecker: ObservableObject {
    static let repo = "slowtroph/aeropanel"

    @Published private(set) var latest: ReleaseInfo?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var checking = false
    /// Version the user chose to hear about later.
    @Published var dismissed = UserDefaults.standard.string(forKey: "dismissedUpdate") {
        didSet { UserDefaults.standard.set(dismissed, forKey: "dismissedUpdate") }
    }

    private var timer: Timer?
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "AeroPanel/\(BuildInfo.appVersion)"]
        return URLSession(configuration: c)
    }()

    var enabled = false {
        didSet { if enabled != oldValue { schedule() } }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.enabled else { return }
            self.check()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in self?.check() }
    }

    func check() {
        guard !checking else { return }
        checking = true
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, _, error in
            guard let self else { return }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String,
                  let page = (obj["html_url"] as? String).flatMap(URL.init(string:)) else {
                self.finish(nil, error?.localizedDescription ?? "GitHub sent no release information")
                return
            }
            let compat = URL(string: "https://raw.githubusercontent.com/\(Self.repo)/\(tag)/compat.json")!
            self.session.dataTask(with: compat) { data, _, _ in
                let c = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let info = ReleaseInfo(
                    version: (c?["aeropanel"] as? String) ?? String(tag.drop { !$0.isNumber }),
                    checkedWith: c?["checkedWith"] as? String ?? "",
                    minimumAeroSpace: c?["minimumAeroSpace"] as? String ?? "",
                    url: page)
                self.finish(info, nil)
            }.resume()
        }.resume()
    }

    private func finish(_ info: ReleaseInfo?, _ error: String?) {
        DispatchQueue.main.async {
            self.checking = false
            self.lastCheck = Date()
            if let info { self.latest = info }
            self.lastError = error
        }
    }

    /// The latest release if it is newer than this copy. Development builds ("dev") never see one.
    var newer: ReleaseInfo? {
        guard let l = latest, let new = AeroVersion(l.version), let own = AeroVersion(BuildInfo.appVersion), own < new
        else { return nil }
        return l
    }

    /// One line for the settings.
    var summary: String {
        if checking { return "Checking…" }
        guard let lastCheck else { return "Not checked yet" }
        let time = lastCheck.formatted(date: .omitted, time: .shortened)
        if let lastError { return "Check at \(time) failed: \(lastError)" }
        if let n = newer { return "AeroPanel \(n.version) is available (checked \(time))" }
        return "Up to date (checked \(time))"
    }
}
