import AppKit
import SwiftUI

/// The dashboard window runs in its own short-lived process (`FanControl --dashboard`), started by
/// the menu bar process. Closing the window ends the process, so the menu bar app stays small:
/// a window's graphics stack (Metal shader caches, SwiftUI, Charts) is never freed inside a process
/// once loaded, only when the process exits.
enum DashboardIPC {
    /// object: tab name ("chart" / "rules") or "" to just bring the window forward.
    static let show = Notification.Name("xyz.nows.fancontrol.dashboard.show")
    static let language = Notification.Name("xyz.nows.fancontrol.dashboard.language")
    static let quitAll = Notification.Name("xyz.nows.fancontrol.quit")
    /// The updater lives in the menu bar process.
    static let checkUpdates = Notification.Name("xyz.nows.fancontrol.checkUpdates")
}

/// Started and tracked by the menu bar process.
@MainActor
final class DashboardLauncher {
    private var process: Process?
    var onExit: (() -> Void)?

    var isRunning: Bool { process?.isRunning == true }

    func show(tab: DashboardTab?) {
        if isRunning {
            DistributedNotificationCenter.default().postNotificationName(DashboardIPC.show, object: tab?.rawValue ?? "", userInfo: nil, deliverImmediately: true)
            if let pid = process?.processIdentifier { NSRunningApplication(processIdentifier: pid)?.activate() }
            return
        }
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--dashboard", "--parent", String(getpid())] + (tab.map { ["--tab", $0.rawValue] } ?? [])
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.process = nil; self?.onExit?() }
        }
        do { try p.run(); process = p } catch { NSLog("dashboard launch failed: \(error)") }
    }

    /// System-provided menu items only pick up a language at launch, so restart an open window.
    func languageChanged() {
        guard let p = process, p.isRunning else { return }
        let restart = onExit
        onExit = { [weak self] in
            self?.onExit = restart
            restart?()
            self?.show(tab: nil)
        }
        p.terminate()
    }
}

@MainActor
final class DashboardAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let frameName = "FanControlMain"
    private let model = DashboardModel()
    private let nav = DashboardNav()
    private var window: NSWindow!
    private var hosting: NSHostingView<DashboardView>!
    private var parentWatch: DispatchSourceProcess?

    init(tab: String?, parent: pid_t?) {
        super.init()
        if let tab, let t = DashboardTab(rawValue: tab) { nav.tab = t }
        if let parent {
            // Go away with the menu bar process (quit, update).
            let src = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            parentWatch = src
            if kill(parent, 0) != 0 { exit(0) }
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        hosting = NSHostingView(rootView: makeRoot())
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "FanControl"
        window.minSize = NSSize(width: 640, height: 460)
        window.contentView = hosting
        window.delegate = self
        // Restore the last size/position; center only the first time. Autosave keeps it updated.
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        model.start()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: DashboardIPC.show, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                if let s = n.object as? String, let t = DashboardTab(rawValue: s) { self?.nav.tab = t }
                self?.window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        dnc.addObserver(forName: DashboardIPC.language, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                UserDefaults.standard.synchronize()
                guard let self else { return }
                self.hosting.rootView = self.makeRoot()
                self.installMainMenu()
            }
        }
    }

    private func makeRoot() -> DashboardView {
        DashboardView(model: model, nav: nav, enableService: {
            if HelperService.state == .enabled { HelperService.restart() } else { _ = HelperService.ensureRegistered() }
        })
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func windowWillClose(_ notification: Notification) {
        window.saveFrame(usingName: Self.frameName)
        model.stop()
        // The process exists only for this window.
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    @objc private func checkForUpdates() {
        DistributedNotificationCenter.default().postNotificationName(DashboardIPC.checkUpdates, object: nil, userInfo: nil, deliverImmediately: true)
    }

    @objc private func quitAll() {
        DistributedNotificationCenter.default().postNotificationName(DashboardIPC.quitAll, object: nil, userInfo: nil, deliverImmediately: true)
        NSApp.terminate(nil)
    }

    // Standard menus so ⌘W / ⌘Q / copy-paste / undo work in the window.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("关于 FanControl", "About FanControl"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let check = NSMenuItem(title: tr("检查更新…", "Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        appMenu.addItem(check)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("隐藏 FanControl", "Hide FanControl"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let quit = NSMenuItem(title: tr("退出 FanControl", "Quit FanControl"), action: #selector(quitAll), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: tr("编辑", "Edit"))
        edit.addItem(withTitle: tr("撤销", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: tr("重做", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("拷贝", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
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
