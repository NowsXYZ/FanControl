import Foundation

/// One-time environment setup done by the root daemon, so installing is just
/// "drag the app to Applications and approve the background item".
public enum DaemonSetup {
    /// Path of the running executable, symlinks resolved.
    public static var executableURL: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    }

    /// config.example.json shipped in the app bundle next to this binary (Contents/Resources).
    static var bundledExample: URL? {
        let u = executableURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/config.example.json")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Create the config (from the bundled example) if missing, make it editable by admins,
    /// and point /usr/local/bin/fanctl at this binary. Only acts when running as root.
    public static func prepare(configPath: String) {
        guard geteuid() == 0 else { return }
        let fm = FileManager.default
        let dir = (configPath as NSString).deletingLastPathComponent
        let adminGID: gid_t = 80
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            chown(dir, 0, adminGID); chmod(dir, 0o775)
            if let example = bundledExample {
                let exampleCopy = (dir as NSString).appendingPathComponent("config.example.json")
                try? fm.removeItem(atPath: exampleCopy)
                try fm.copyItem(atPath: example.path, toPath: exampleCopy)
                chown(exampleCopy, 0, adminGID); chmod(exampleCopy, 0o644)
                if !fm.fileExists(atPath: configPath) {
                    try fm.copyItem(atPath: example.path, toPath: configPath)
                    log("created \(configPath) from the bundled example")
                }
            } else if !fm.fileExists(atPath: configPath) {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try enc.encode(Config()).write(to: URL(fileURLWithPath: configPath))
                log("created empty \(configPath)")
            }
            chown(configPath, 0, adminGID); chmod(configPath, 0o664)
        } catch {
            log("setup: \(error)")
        }

        // CLI convenience link; only replace our own link, never a foreign file.
        let link = "/usr/local/bin/fanctl"
        let target = executableURL.path
        if let dest = try? fm.destinationOfSymbolicLink(atPath: link) {
            guard dest != target else { return }
            try? fm.removeItem(atPath: link)
        } else if fm.fileExists(atPath: link) {
            return
        }
        try? fm.createDirectory(atPath: "/usr/local/bin", withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: target)
    }

    /// Identity of a file on disk (inode + mtime) to notice when an app update replaces our binary.
    public static func fileStamp(_ url: URL) -> String? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return "\(st.st_ino)-\(st.st_mtimespec.tv_sec)"
    }
}
