import AppKit
import FanControlCore
import Foundation
import Security

/// Keeps the app current from GitHub Releases, tagged `main-vX.Y.Z` (same scheme as OpenConnectGUI).
/// A newer release's dmg is downloaded in the background and the app inside is only accepted if it
/// is this app, at that version, signed with Developer ID by the same team as the running copy.
/// The verified app then replaces this one and relaunches once the dashboard window is closed,
/// or when the app quits. The root daemon notices its binary changed and restarts itself.
@MainActor
final class UpdateController {
    static let repo = "NowsXYZ/FanControl"
    private static let checkInterval: TimeInterval = 6 * 3600
    private static let lastCheckKey = "lastUpdateCheck"
    static let autoUpdateKey = "autoUpdate"

    private(set) var isChecking = false
    private var staged: (version: String, app: URL, work: URL)?
    private var installing = false
    /// Set by the app: relaunching while the window is open would be disruptive.
    var isIdle: () -> Bool = { true }
    var onStateChange: () -> Void = {}

    var stagedVersion: String? { staged?.version }

    var autoUpdate: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoUpdateKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoUpdateKey) }
    }

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.installStaged(relaunch: false) }
        }
    }

    static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Called periodically (every refresh of the menu bar).
    func tick() {
        guard autoUpdate, Self.currentVersion != nil else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        if !isChecking, Date().timeIntervalSince(last) >= Self.checkInterval {
            Task { await check(userInitiated: false) }
        }
        if isIdle() { installStaged(relaunch: true) }
    }

    func checkForUpdates() {
        Task { await check(userInitiated: true) }
    }

    func installNow() { installStaged(relaunch: true) }

    private func check(userInitiated: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false; onStateChange() }
        do {
            let release = try await Self.fetchLatest()
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
            let current = Self.currentVersion ?? "0"
            guard Self.isNewer(release.version, than: current) else {
                if userInitiated { alert(tr("已是最新版本", "You're up to date"), tr("FanControl \(current) 是最新版本。", "FanControl \(current) is the latest version.")) }
                return
            }
            guard Self.canReplaceRunningApp else { throw UpdateError.notInstallable }
            if staged?.version != release.version { try await stage(release) }
            guard userInitiated else { return }
            let prompt = NSAlert()
            prompt.messageText = tr("FanControl \(release.version) 已准备好安装", "FanControl \(release.version) is ready to install")
            prompt.informativeText = tr("当前版本 \(current)。也可以稍后：关闭主窗口或退出 App 时会自动安装。", "You have version \(current). It also installs automatically when the window is closed or the app quits.")
            prompt.addButton(withTitle: tr("安装并重启", "Install and Relaunch"))
            prompt.addButton(withTitle: tr("稍后", "Later"))
            NSApp.activate(ignoringOtherApps: true)
            if prompt.runModal() == .alertFirstButtonReturn { installStaged(relaunch: true) }
        } catch UpdateError.notInstallable {
            guard userInitiated else { return }
            alert(tr("无法安装更新", "Couldn't install the update"), UpdateError.notInstallable.localizedDescription)
            NSWorkspace.shared.open(URL(string: "https://github.com/\(Self.repo)/releases/latest")!)
        } catch {
            if userInitiated { alert(tr("检查更新失败", "Couldn't check for updates"), error.localizedDescription) }
        }
    }

    // MARK: - GitHub

    struct Release: Decodable {
        let tagName: String
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL
            enum CodingKeys: String, CodingKey { case name, browserDownloadURL = "browser_download_url" }
        }

        enum CodingKeys: String, CodingKey { case tagName = "tag_name", assets }

        var version: String {
            tagName.replacingOccurrences(of: "main-v", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "v"))
        }

        var dmg: Asset? { assets.first { $0.name.hasSuffix(".dmg") } }
    }

    private static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!,
                                 timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FanControl/\(currentVersion ?? "dev")", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "FanControl", code: 5, userInfo: [NSLocalizedDescriptionKey: tr("GitHub 返回 HTTP \(code)。", "GitHub returned HTTP \(code).")])
        }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private func alert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }

    // MARK: - Download and verify

    enum UpdateError: LocalizedError {
        case noPackage, download, extract, invalidBundle, signature, notInstallable

        var errorDescription: String? {
            switch self {
            case .noPackage: return tr("该版本没有可安装的 dmg。", "This release has no dmg to install.")
            case .download: return tr("下载失败。", "The download failed.")
            case .extract: return tr("无法打开下载的 dmg。", "The downloaded dmg couldn't be opened.")
            case .invalidBundle: return tr("下载的 App 与当前 App 的标识或版本不一致。", "The downloaded app doesn't match this app's identity or version.")
            case .signature: return tr("下载的 App 不是同一开发者签名的，已拒绝安装。", "The downloaded app isn't signed by the same developer, so it was not installed.")
            case .notInstallable: return tr("FanControl 无法在当前位置替换自身。请从 GitHub 下载新版本并拖入“应用程序”。", "FanControl can't replace itself in its current location. Download the new version from GitHub and move it to Applications.")
            }
        }
    }

    private func stage(_ release: Release) async throws {
        guard let asset = release.dmg else { throw UpdateError.noPackage }
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("FanControl-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let (download, response) = try await URLSession.shared.download(from: asset.browserDownloadURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
            let dmg = work.appendingPathComponent("update.dmg")
            try FileManager.default.moveItem(at: download, to: dmg)
            let version = release.version
            let app = try await Task.detached { try Self.extractAndVerify(dmg, in: work, version: version) }.value
            if let previous = staged { try? FileManager.default.removeItem(at: previous.work) }
            staged = (version, app, work)
            log("update \(version) downloaded and verified")
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    /// Copy the app out of the dmg and make sure it is this app, at the expected version,
    /// signed with Developer ID by the same team as the running copy.
    private nonisolated static func extractAndVerify(_ dmg: URL, in work: URL, version: String) throws -> URL {
        let mount = work.appendingPathComponent("mount", isDirectory: true)
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                       "-mountpoint", mount.path]) else { throw UpdateError.extract }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        guard let source = try? FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else { throw UpdateError.extract }
        let app = work.appendingPathComponent(source.lastPathComponent)
        guard run("/usr/bin/ditto", [source.path, app.path]) else { throw UpdateError.extract }

        guard let bundle = Bundle(url: app), let identifier = Bundle.main.bundleIdentifier,
              bundle.bundleIdentifier == identifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
        else { throw UpdateError.invalidBundle }

        // Builds without a team (ad-hoc) can't vouch for an update.
        guard let team = teamIdentifier(of: Bundle.main.bundleURL) else { throw UpdateError.signature }
        let requirementText = "identifier \"\(identifier)\" and anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { throw UpdateError.signature }
        return app
    }

    private nonisolated static func teamIdentifier(of url: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private nonisolated static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Install

    /// Translocated (quarantined, run in place) or read-only locations can't be updated in place.
    private static var canReplaceRunningApp: Bool {
        let current = Bundle.main.bundleURL
        let fm = FileManager.default
        return !current.path.contains("/AppTranslocation/") &&
            fm.isWritableFile(atPath: current.deletingLastPathComponent().path) &&
            fm.isWritableFile(atPath: current.path)
    }

    /// A detached script waits for this process to exit, swaps the bundles (rolling back on
    /// failure) and, when relaunching, opens the result in the background (menu bar only).
    private func installStaged(relaunch: Bool) {
        guard !installing, let staged, Self.canReplaceRunningApp else { return }
        let current = Bundle.main.bundleURL
        let destination = current.deletingLastPathComponent().appendingPathComponent(staged.app.lastPathComponent)
        let script = staged.work.appendingPathComponent("install.sh")
        do {
            try """
            #!/bin/sh
            PID="$1"; OLD="$2"; NEW="$3"; DEST="$4"; WORK="$5"; RELAUNCH="$6"
            while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
            STAGE="$DEST.update-new"; BACKUP="$OLD.update-old"
            rm -rf "$STAGE" "$BACKUP"
            if ! ditto "$NEW" "$STAGE"; then rm -rf "$STAGE"; [ "$RELAUNCH" = 1 ] && open "$OLD" --args --hidden; exit 1; fi
            if ! mv "$OLD" "$BACKUP"; then rm -rf "$STAGE"; [ "$RELAUNCH" = 1 ] && open "$OLD" --args --hidden; exit 1; fi
            [ "$DEST" != "$OLD" ] && rm -rf "$DEST"
            if mv "$STAGE" "$DEST"; then
              rm -rf "$BACKUP"
            else
              rm -rf "$STAGE"; mv "$BACKUP" "$OLD"; DEST="$OLD"
            fi
            [ "$RELAUNCH" = 1 ] && open "$DEST" --args --hidden
            rm -rf "$WORK"
            """.write(to: script, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), current.path,
                                 staged.app.path, destination.path, staged.work.path, relaunch ? "1" : "0"]
            try process.run()
        } catch { return }
        installing = true
        log("installing update \(staged.version)")
        if relaunch { NSApp.terminate(nil) }
    }
}
