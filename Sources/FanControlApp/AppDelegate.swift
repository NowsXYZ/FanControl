import FanControlCore
import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startHidden: Bool
    private var statusItem: NSStatusItem!
    private let dashboard = DashboardLauncher()
    private let source = StatusSource()
    private var status = LiveStatus()
    private var timer: Timer?
    private let updater = UpdateController()
    private var showingActiveGlyph = false
    private static let idleGlyph = FanGlyph.menuBarImage()
    private static let activeGlyph = FanGlyph.menuBarImage(color: .systemOrange)

    private static let showTempKey = "showTemperatureInMenuBar"
    private static let loginAgent = "xyz.nows.fancontrol.agent.plist"

    init(startHidden: Bool) {
        self.startHidden = startHidden
        UserDefaults.standard.register(defaults: [Self.showTempKey: true])
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // The menu bar process never has a Dock icon or windows (LSUIElement keeps it out of the Dock
        // from launch); the dashboard is its own process and turns itself into a regular app.
        NSApp.setActivationPolicy(.accessory)
        DistributedNotificationCenter.default().addObserver(forName: DashboardIPC.quitAll, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        DistributedNotificationCenter.default().addObserver(forName: DashboardIPC.checkUpdates, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updater.checkForUpdates() }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.idleGlyph
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.toolTip = "FanControl"
        rebuildMenu()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }

        if !startHidden { openDashboard() }
        updater.isIdle = { [weak self] in self?.dashboard.isRunning != true }
        dashboard.onExit = { [weak self] in self?.updater.tick() }
        updater.onStateChange = { [weak self] in self?.rebuildMenu() }
        // Register the root daemon (first launch asks for approval in System Settings).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.registerHelper(userInitiated: false) }
    }

    // MARK: Background service

    @objc private func registerHelperFromMenu() { registerHelper(userInitiated: true) }

    private func registerHelper(userInitiated: Bool) {
        // A bare binary (development build) has no bundled daemon to register.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        // Automatic registration never shows an alert: the window explains what to do.
        if let msg = HelperService.ensureRegistered(), userInitiated {
            alert(tr("需要允许后台服务", "Allow the background service"), msg)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refresh() }
        rebuildMenu()
    }

    @objc private func uninstallHelper() {
        let a = NSAlert()
        a.messageText = tr("停用风扇控制服务？", "Turn off the fan control service?")
        a.informativeText = tr("风扇会交还给 macOS 自动控制，规则不再生效。配置文件会保留。", "Fans go back to macOS control and rules stop applying. Your configuration is kept.")
        a.addButton(withTitle: tr("停用", "Turn Off"))
        a.addButton(withTitle: tr("取消", "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if let msg = HelperService.unregister() { alert(tr("停用失败", "Couldn't turn off the service"), msg) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refresh() }
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }
    @objc private func installUpdate() { updater.installNow() }
    @objc private func toggleAutoUpdate() { updater.autoUpdate.toggle(); rebuildMenu() }

    // Closing the window must not quit: we live on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Clicking the Dock icon (while it is visible) reopens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openDashboard() }
        return true
    }

    // MARK: Window / Dock

    @objc func openDashboard() { showWindow() }

    func showWindow(tab: DashboardTab? = nil) { dashboard.show(tab: tab) }

    // MARK: Menu bar

    private func refresh() {
        Task {
            status = await source.fetch()
            updateButton()
            rebuildMenu()
            updater.tick()
        }
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        if UserDefaults.standard.bool(forKey: Self.showTempKey), let cpu = status.temps["cpu"] {
            button.attributedTitle = NSAttributedString(string: String(format: " %.0f°", cpu), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular),
                .baselineOffset: 0.5,
            ])
        } else {
            button.title = ""
        }
        // Orange glyph while a rule is driving the fan, else the template glyph that follows the menu bar.
        // Swap images rather than set contentTintColor: a tinted status button leaves the menu bar's
        // automatic light/dark styling on macOS 26 and renders black on a dark menu bar.
        let active = !status.active.isEmpty
        if active != showingActiveGlyph {
            showingActiveGlyph = active
            button.image = active ? Self.activeGlyph : Self.idleGlyph
        }
    }

    private func item(_ title: String, _ action: Selector? = nil, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        if action == nil { i.isEnabled = false }
        return i
    }

    private func rebuildMenu() {
        let m = NSMenu()
        let names = [("cpu", "CPU"), ("gpu", "GPU"), ("ssd", "SSD"), ("battery", tr("电池", "Battery"))]
        let temps = names.compactMap { k, label in status.temps[k].map { String(format: "%@  %.1f°C", label, $0) } }
        if temps.isEmpty { m.addItem(item(tr("正在读取温度…", "Reading temperatures…"))) }
        for t in temps { m.addItem(item(t)) }
        for f in status.fans {
            m.addItem(item(tr("风扇", "Fan") + " \(f.index)  \(Int(f.actual)) rpm · " + (f.mode == 1 ? tr("手动", "manual") : tr("自动", "auto"))))
        }
        if status.fans.isEmpty && !temps.isEmpty { m.addItem(item(tr("本机没有风扇", "This Mac has no fans"))) }

        m.addItem(.separator())
        if status.serviceRunning {
            let active = status.active
            m.addItem(item(active.isEmpty ? tr("规则：未触发（macOS 自动控制）", "Rules: none active (macOS controls the fan)") : tr("生效规则：", "Active rules: ") + active.joined(separator: tr("、", ", "))))
            if status.dryRun { m.addItem(item(tr("只读模式 (dry-run)", "Monitor only (dry-run)"))) }
        }
        if let p = status.problem {
            let i = item("⚠︎ \(p)")
            m.addItem(i)
        }

        m.addItem(.separator())
        m.addItem(item(tr("打开面板", "Open Dashboard"), #selector(openDashboard), key: "o"))
        m.addItem(item(tr("编辑规则…", "Edit Rules…"), #selector(editRules), key: ","))
        m.addItem(item(tr("查看日志", "Show Log"), #selector(openLog)))
        switch HelperService.state {
        case .notRegistered: m.addItem(item(tr("启用后台服务…", "Enable Background Service…"), #selector(registerHelperFromMenu)))
        case .requiresApproval: m.addItem(item(tr("在系统设置中允许后台服务…", "Allow Background Service in System Settings…"), #selector(registerHelperFromMenu)))
        case .enabled: m.addItem(item(tr("停用后台服务…", "Turn Off Background Service…"), #selector(uninstallHelper)))
        }

        m.addItem(.separator())
        let showTemp = item(tr("菜单栏显示 CPU 温度", "Show CPU Temperature in Menu Bar"), #selector(toggleShowTemp))
        showTemp.state = UserDefaults.standard.bool(forKey: Self.showTempKey) ? .on : .off
        m.addItem(showTemp)
        let auto = item(tr("自动更新", "Automatic Updates"), #selector(toggleAutoUpdate))
        auto.state = updater.autoUpdate ? .on : .off
        m.addItem(auto)
        if let v = updater.stagedVersion {
            m.addItem(item(tr("安装更新 \(v) 并重启", "Install Update \(v) and Relaunch"), #selector(installUpdate)))
        } else {
            m.addItem(item(updater.isChecking ? tr("正在检查更新…", "Checking for Updates…") : tr("检查更新…", "Check for Updates…"), updater.isChecking ? nil : #selector(checkForUpdates)))
        }
        let langItem = NSMenuItem(title: "Language / 语言", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for (title, choice) in [(tr("跟随系统", "System Default"), L10n.Choice.system), ("中文", .zh), ("English", .en)] {
            let i = item(title, #selector(setLanguage(_:)))
            i.representedObject = choice.rawValue
            i.state = L10n.choice == choice ? .on : .off
            langMenu.addItem(i)
        }
        langItem.submenu = langMenu
        m.addItem(langItem)
        let login = item(tr("登录时启动", "Launch at Login"), #selector(toggleLogin))
        login.state = SMAppService.agent(plistName: Self.loginAgent).status == .enabled ? .on : .off
        m.addItem(login)

        m.addItem(.separator())
        m.addItem(item(tr("退出 FanControl", "Quit FanControl"), #selector(quit), key: "q"))
        statusItem.menu = m
    }

    @objc private func editRules() { showWindow(tab: .rules) }

    @objc private func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log))
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let c = L10n.Choice(rawValue: raw) else { return }
        L10n.choice = c
        rebuildMenu()
        dashboard.languageChanged()   // re-render in the new language
    }

    @objc private func toggleShowTemp() {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: Self.showTempKey), forKey: Self.showTempKey)
        updateButton()
        rebuildMenu()
    }

    @objc private func toggleLogin() {
        let svc = SMAppService.agent(plistName: Self.loginAgent)
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            alert(tr("无法更改登录项", "Couldn't change the login item"), error.localizedDescription + tr("\n\n可在 系统设置 › 通用 › 登录项 中手动添加 FanControl。", "\n\nYou can add FanControl manually in System Settings › General › Login Items."))
        }
        rebuildMenu()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
