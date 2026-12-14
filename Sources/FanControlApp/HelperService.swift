import AppKit
import ServiceManagement

/// The root fan-control daemon, registered with SMAppService. Its binary lives inside the app
/// bundle (Contents/MacOS/fanctl), so app updates update it too; the daemon restarts itself
/// when it notices its binary changed. The user approves it once in System Settings.
enum HelperService {
    static let plist = "xyz.nows.fancontrol.privileged.plist"
    static var service: SMAppService { SMAppService.daemon(plistName: plist) }

    enum State { case enabled, requiresApproval, notRegistered }

    static var state: State {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .notRegistered
        }
    }

    /// Register (or re-check) the daemon. Returns nil when it is enabled, otherwise a message for the user.
    static func ensureRegistered() -> String? {
        switch service.status {
        case .enabled:
            return nil
        case .notRegistered, .notFound:
            do { try service.register() } catch {
                if service.status != .requiresApproval { return error.localizedDescription }
            }
            if service.status == .enabled { return nil }
            fallthrough
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            return tr("请在 系统设置 › 通用 › 登录项与扩展 中允许 FanControl 的后台项目，规则才会生效。", "Allow FanControl in System Settings › General › Login Items & Extensions so your rules can take effect.")
        @unknown default:
            return tr("后台服务状态未知，请检查 系统设置 › 通用 › 登录项与扩展。", "The background service is in an unknown state. Check System Settings › General › Login Items & Extensions.")
        }
    }

    /// Re-register an enabled daemon that is not answering (launchd restarts it).
    static func restart() {
        guard service.status == .enabled else { return }
        try? service.unregister()
        try? service.register()
    }

    static func unregister() -> String? {
        do { try service.unregister(); return nil } catch { return error.localizedDescription }
    }
}
