import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let startHidden: Bool
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private let model = DashboardModel()
    private let nav = DashboardNav()
    private var hosting: NSHostingView<DashboardView>?
    private let source = StatusSource()
    private var status = LiveStatus()
    private var timer: Timer?
    private let updater = UpdateController()

    private static let showTempKey = "showTemperatureInMenuBar"
    private static let frameName = "FanControlMain"
    private static let loginAgent = "xyz.nows.fancontrol.agent.plist"

    init(startHidden: Bool) {
        self.startHidden = startHidden
        UserDefaults.standard.register(defaults: [Self.showTempKey: true])
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        installMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = FanGlyph.menuBarImage()
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.toolTip = "FanControl"
        rebuildMenu()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }

        if startHidden { NSApp.setActivationPolicy(.accessory) } else { openDashboard() }
        updater.isIdle = { [weak self] in self?.window?.isVisible != true }
        updater.onStateChange = { [weak self] in self?.rebuildMenu() }
        // Register the root daemon (first launch asks for approval in System Settings).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.registerHelper(userInitiated: false) }
    }

    // MARK: Background service

    @objc private func registerHelperFromMenu() { registerHelper(userInitiated: true) }

    private func registerHelper(userInitiated: Bool) {
        let before = HelperService.state
        if let msg = HelperService.ensureRegistered() {
            // Only nag once per launch unless asked; System Settings has already been opened.
            if userInitiated || before == .notRegistered { alert(tr("需要允许后台服务", "Allow the background service"), msg) }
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

    func showWindow(tab: DashboardTab? = nil) {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let host = NSHostingView(rootView: makeRoot())
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "FanControl"
            w.minSize = NSSize(width: 640, height: 460)
            w.contentView = host
            w.isReleasedWhenClosed = false
            w.delegate = self
            // Restore the last size/position; center only on first launch. Autosave keeps it updated.
            if !w.setFrameUsingName(Self.frameName) { w.center() }
            w.setFrameAutosaveName(Self.frameName)
            window = w
            hosting = host
        }
        if let tab { nav.tab = tab }
        model.start()   // polls only while the window is open
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeRoot() -> DashboardView {
        DashboardView(model: model, nav: nav, enableService: { [weak self] in
            if HelperService.state == .enabled { HelperService.restart() } else { self?.registerHelper(userInitiated: false) }
        })
    }

    func windowWillClose(_ notification: Notification) {
        window?.saveFrame(usingName: Self.frameName)
        model.stop()
        // Drop the Dock icon; the menu bar item stays.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menu bar

    private func refresh() {
        source.fetch { [weak self] s in
            guard let self else { return }
            self.status = s
            self.updateButton()
            self.rebuildMenu()
            self.updater.tick()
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
        // Tint the template glyph orange while a rule is driving the fan.
        button.contentTintColor = status.active.isEmpty ? nil : .systemOrange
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
        if status.daemonRunning {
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
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Library/Logs/FanControl.log"))
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let c = L10n.Choice(rawValue: raw) else { return }
        L10n.choice = c
        installMainMenu()
        rebuildMenu()
        hosting?.rootView = makeRoot()   // re-render in the new language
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

    // Standard app menu so ⌘W / ⌘Q / copy work while the window is open.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("关于 FanControl", "About FanControl"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("隐藏 FanControl", "Hide FanControl"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: tr("退出 FanControl", "Quit FanControl"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: tr("编辑", "Edit"))
        edit.addItem(withTitle: tr("拷贝", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: tr("窗口", "Window"))
        win.addItem(withTitle: tr("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: tr("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }
}
