import AppKit
import ServiceManagement
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate {
    private let startHidden: Bool
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var webView: WKWebView?
    private let source = StatusSource()
    private var status = LiveStatus()
    private var timer: Timer?

    private static let showTempKey = "showTemperatureInMenuBar"
    private static let zoomKey = "dashboardZoom"
    private static let frameName = "FanControlMain"
    private static let loginAgent = "xyz.nows.fancontrol.agent.plist"

    init(startHidden: Bool) {
        self.startHidden = startHidden
        UserDefaults.standard.register(defaults: [Self.showTempKey: true, Self.zoomKey: 1.0])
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

        if startHidden { NSApp.setActivationPolicy(.accessory) } else { showWindow() }
    }

    // Closing the window must not quit: we live on in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Clicking the Dock icon (while it is visible) reopens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    // MARK: Window / Dock

    @objc func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: .zero, configuration: cfg)
            web.navigationDelegate = self
            web.setValue(false, forKey: "drawsBackground")
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 860),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "FanControl"
            w.minSize = NSSize(width: 640, height: 480)
            w.contentView = web
            w.isReleasedWhenClosed = false
            w.delegate = self
            // Restore the last size/position; center only on first launch. Autosave keeps it updated.
            if !w.setFrameUsingName(Self.frameName) { w.center() }
            w.setFrameAutosaveName(Self.frameName)
            window = w
            webView = web
            web.pageZoom = CGFloat(UserDefaults.standard.double(forKey: Self.zoomKey))
        }
        webView?.load(URLRequest(url: source.dashboardURL))
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Content zoom (⌘+ / ⌘- / ⌘0), remembered across launches

    @objc func zoomIn() { setZoom((webView?.pageZoom ?? 1) + 0.1) }
    @objc func zoomOut() { setZoom((webView?.pageZoom ?? 1) - 0.1) }
    @objc func zoomReset() { setZoom(1) }

    private func setZoom(_ z: CGFloat) {
        let v = min(max((z * 10).rounded() / 10, 0.5), 2.0)
        webView?.pageZoom = v
        UserDefaults.standard.set(Double(v), forKey: Self.zoomKey)
    }

    func windowWillClose(_ notification: Notification) {
        window?.saveFrame(usingName: Self.frameName)
        webView?.loadHTMLString("", baseURL: nil) // stop the page's polling
        // Drop the Dock icon; the menu bar item stays.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let url = source.dashboardURL.absoluteString
        webView.loadHTMLString("""
        <html><body style="font:15px -apple-system,sans-serif;color:#555;display:flex;align-items:center;justify-content:center;height:90vh;text-align:center">
        <div><h2 style="color:#222">后台服务未运行</h2>
        <p>无法连接 \(url)</p>
        <p>请运行安装包 FanControl.pkg，或在终端执行：<br><code>sudo launchctl kickstart -k system/xyz.nows.fancontrol.privileged</code></p>
        <p>日志：/Library/Logs/FanControl.log</p></div></body></html>
        """, baseURL: nil)
    }

    // MARK: Menu bar

    private func refresh() {
        source.fetch { [weak self] s in
            guard let self else { return }
            self.status = s
            self.updateButton()
            self.rebuildMenu()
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
        let names = [("cpu", "CPU"), ("gpu", "GPU"), ("ssd", "SSD"), ("battery", "电池")]
        let temps = names.compactMap { k, label in status.temps[k].map { String(format: "%@  %.1f°C", label, $0) } }
        if temps.isEmpty { m.addItem(item("正在读取温度…")) }
        for t in temps { m.addItem(item(t)) }
        for f in status.fans {
            m.addItem(item("风扇 \(f.index)  \(Int(f.actual)) rpm · \(f.mode == 1 ? "手动" : "自动")"))
        }
        if status.fans.isEmpty && !temps.isEmpty { m.addItem(item("本机没有风扇")) }

        m.addItem(.separator())
        if status.daemonRunning {
            let active = status.active
            m.addItem(item(active.isEmpty ? "规则：未触发（macOS 自动控制）" : "生效规则：\(active.joined(separator: "、"))"))
            if status.dryRun { m.addItem(item("只读模式 (dry-run)")) }
        }
        if let p = status.problem {
            let i = item("⚠︎ \(p)")
            m.addItem(i)
        }

        m.addItem(.separator())
        m.addItem(item("打开面板", #selector(showWindow), key: "o"))
        m.addItem(item("编辑规则…", #selector(editConfig), key: ","))
        m.addItem(item("查看日志", #selector(openLog)))

        m.addItem(.separator())
        let showTemp = item("菜单栏显示 CPU 温度", #selector(toggleShowTemp))
        showTemp.state = UserDefaults.standard.bool(forKey: Self.showTempKey) ? .on : .off
        m.addItem(showTemp)
        let login = item("登录时启动", #selector(toggleLogin))
        login.state = SMAppService.agent(plistName: Self.loginAgent).status == .enabled ? .on : .off
        m.addItem(login)

        m.addItem(.separator())
        m.addItem(item("退出 FanControl", #selector(quit), key: "q"))
        statusItem.menu = m
    }

    @objc private func editConfig() {
        let url = URL(fileURLWithPath: StatusSource.configPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            alert("找不到配置文件", "\(url.path) 不存在，请先运行安装包。")
            return
        }
        if !FileManager.default.isWritableFile(atPath: url.path) {
            alert("配置文件只读", "当前用户无法写入 \(url.path)。\n可在终端执行：sudo chmod 664 \"\(url.path)\"")
        }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Library/Logs/FanControl.log"))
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
            alert("无法更改登录项", "\(error.localizedDescription)\n\n可在 系统设置 › 通用 › 登录项 中手动添加 FanControl。")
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
        appMenu.addItem(withTitle: "关于 FanControl", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 FanControl", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 FanControl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "显示")
        for (title, sel, key) in [("放大", #selector(zoomIn), "+"), ("缩小", #selector(zoomOut), "-"), ("实际大小", #selector(zoomReset), "0")] {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.target = self
            view.addItem(i)
        }
        let eq = NSMenuItem(title: "放大", action: #selector(zoomIn), keyEquivalent: "=") // ⌘= without shift
        eq.target = self
        eq.isHidden = true
        eq.allowsKeyEquivalentWhenHidden = true
        view.addItem(eq)
        viewItem.submenu = view
        main.addItem(viewItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "窗口")
        win.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }
}
