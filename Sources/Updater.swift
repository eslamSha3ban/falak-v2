import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Looks for a newer build of this app in the project's GitHub releases and installs it.
/// Every push to main publishes a release, so the newest build is always one tap away.
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case downloading
        case failed(String)
    }

    @Published var state: State = .idle

    /// Change these if the project moves to another account or name.
    private let owner = "eslams7aaban"
    private let repo = "falak-v2"

    private var pending: (version: String, url: URL)?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    var canInstall: Bool {
        if case .available = state { return true }
        return false
    }

    var message: String {
        switch state {
        case .idle: return L.t("لسه مجرّبش", "Not checked yet")
        case .checking: return L.t("بيدوّر على تحديث…", "Checking for an update…")
        case .upToDate: return L.t("إنت على آخر نسخة", "You are on the latest build")
        case .available(let version): return L.t("فيه نسخة أحدث: \(version)", "A newer build is ready: \(version)")
        case .downloading: return L.t("بينزّل…", "Downloading…")
        case .failed(let text): return text
        }
    }

    @MainActor
    func check() async {
        guard state != .checking, state != .downloading else { return }
        state = .checking
        guard let api = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else {
            state = .failed(L.t("عنوان التحديث غلط", "The update address is wrong"))
            return
        }
        var request = URLRequest(url: api)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tag = root["tag_name"] as? String else {
                state = .upToDate
                return
            }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let assets = (root["assets"] as? [[String: Any]]) ?? []
            let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
            guard let link = zip?["browser_download_url"] as? String, let url = URL(string: link) else {
                state = .upToDate
                return
            }
            if Updater.isNewer(version, than: currentVersion) {
                pending = (version, url)
                state = .available(version)
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let left = i < a.count ? a[i] : 0
            let right = i < b.count ? b[i] : 0
            if left != right { return left > right }
        }
        return false
    }

    @MainActor
    func install() async {
        guard let pending = pending else { return }
        state = .downloading
        #if os(macOS)
        do {
            let (tmp, _) = try await URLSession.shared.download(from: pending.url)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("FalakUpdate", isDirectory: true)
            try? FileManager.default.removeItem(at: work)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("update.zip")
            try FileManager.default.moveItem(at: tmp, to: zip)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", zip.path, work.path]
            try unzip.run()
            unzip.waitUntilExit()
            let newApp = work.appendingPathComponent("Falak.app")
            guard FileManager.default.fileExists(atPath: newApp.path) else {
                state = .failed(L.t("الملف اللي نزل مش فيه التطبيق", "The download does not contain the app"))
                return
            }
            try replace(with: newApp)
        } catch {
            state = .failed(error.localizedDescription)
        }
        #else
        state = .failed(L.t("التحديث ده للماك بس", "Updates are for the Mac app only"))
        #endif
    }

    #if os(macOS)
    /// Hands the swap to a small script, because a running app cannot replace itself.
    @MainActor
    private func replace(with newApp: URL) throws {
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            state = .failed(L.t("مش قادر أكتب مكان التطبيق، انقله لمجلد التطبيقات",
                                "I cannot write where the app lives, move it to Applications"))
            return
        }
        let script = """
        #!/bin/sh
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done
        rm -rf "\(target.path)"
        cp -R "\(newApp.path)" "\(target.path)"
        open "\(target.path)"
        """
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("falak-update.sh")
        try script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/sh")
        runner.arguments = [path.path]
        try runner.run()
        NSApp.terminate(nil)
    }
    #endif
}
