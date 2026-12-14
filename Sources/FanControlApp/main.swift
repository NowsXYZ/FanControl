import AppKit

// `FanControl --render-iconset <dir>` writes the app icon PNGs (used by the build script).
let argv = CommandLine.arguments
if let i = argv.firstIndex(of: "--render-iconset"), i + 1 < argv.count {
    do {
        try FanGlyph.writeIconset(to: URL(fileURLWithPath: argv[i + 1]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
        exit(1)
    }
}

// `FanControl --render-preview <png>`: icon + menu bar glyph on light/dark bars, for design review.
if let i = argv.firstIndex(of: "--render-preview"), i + 1 < argv.count {
    let data = FanGlyph.png(side: 600) { s in
        NSColor(white: 0.93, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: s, height: s).fill()
        NSGraphicsContext.saveGraphicsState()
        let xf = NSAffineTransform(); xf.translateX(by: 150, yBy: 250); xf.concat()
        FanGlyph.drawAppIcon(side: 300)
        NSGraphicsContext.restoreGraphicsState()
        for (row, (bg, fg)) in [(NSColor(white: 0.96, alpha: 1), NSColor.black), (NSColor(white: 0.16, alpha: 1), NSColor.white)].enumerated() {
            let y = CGFloat(130 - row * 90)
            bg.setFill(); NSRect(x: 0, y: y, width: s, height: 60).fill()
            FanGlyph.draw(in: CGRect(x: 40, y: y + 21, width: 18, height: 18), color: fg)
            FanGlyph.draw(in: CGRect(x: 100, y: y + 12, width: 36, height: 36), color: fg)
            ("62°" as NSString).draw(at: NSPoint(x: 61, y: y + 21), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: fg])
            FanGlyph.draw(in: CGRect(x: 170, y: y + 21, width: 18, height: 18), color: .systemOrange)
        }
    }
    try! data!.write(to: URL(fileURLWithPath: argv[i + 1]))
    exit(0)
}

L10n.applyToSystemMenus()

func argValue(_ flag: String) -> String? {
    guard let i = argv.firstIndex(of: flag), i + 1 < argv.count else { return nil }
    return argv[i + 1]
}

// `FanControl --dashboard`: the window process, started by the menu bar process.
if argv.contains("--dashboard") {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = DashboardAppDelegate(tab: argValue("--tab"), parent: argValue("--parent").flatMap { pid_t($0) })
        app.delegate = delegate
        app.run()
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate(startHidden: argv.contains("--hidden"))
    app.delegate = delegate
    app.run()
}
