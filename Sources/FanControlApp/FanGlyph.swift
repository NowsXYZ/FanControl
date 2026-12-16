import AppKit

/// The FanControl mark: a four-blade swept fan. Used for the app icon and the menu bar icon.
enum FanGlyph {
    /// Blades of a fan centred in `rect` (blade tips touch the inscribed circle).
    static func blades(in rect: CGRect, count: Int = 4) -> NSBezierPath {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let R = min(rect.width, rect.height) / 2
        func p(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: c.x + r * R * cos(a), y: c.y + r * R * sin(a)) }

        let path = NSBezierPath()
        for i in 0..<count {
            let t = CGFloat(i) * 2 * .pi / CGFloat(count) + .pi / 4
            // Leading edge sweeps out from the hub, rounds over the tip, trailing edge curls back in.
            // Narrow root at the hub, tip swept well ahead of the root, concave leading edge.
            path.move(to: p(0.24, t))
            path.curve(to: p(0.96, t + 0.62), controlPoint1: p(0.62, t + 0.02), controlPoint2: p(0.90, t + 0.28))
            path.curve(to: p(0.70, t + 1.30), controlPoint1: p(1.02, t + 0.98), controlPoint2: p(0.88, t + 1.22))
            path.curve(to: p(0.24, t + 0.62), controlPoint1: p(0.52, t + 1.02), controlPoint2: p(0.34, t + 0.88))
            path.close()
        }
        return path
    }

    /// Draw the full mark (blades, gap ring, hub) in the current context.
    static func draw(in rect: CGRect, color: NSColor, gap: CGFloat = 0.30, hub: CGFloat = 0.22) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let R = min(rect.width, rect.height) / 2
        ctx.saveGState()
        // Clip out a ring around the hub so the blades read as separate from it.
        let clip = CGMutablePath()
        clip.addRect(rect.insetBy(dx: -R, dy: -R))
        clip.addEllipse(in: CGRect(x: c.x - gap * R, y: c.y - gap * R, width: 2 * gap * R, height: 2 * gap * R))
        ctx.addPath(clip)
        ctx.clip(using: .evenOdd)
        color.setFill()
        blades(in: rect).fill()
        ctx.restoreGState()
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: c.x - hub * R, y: c.y - hub * R, width: 2 * hub * R, height: 2 * hub * R)).fill()
    }

    /// Template image for the menu bar (adapts to light/dark and highlight automatically).
    /// Rendered into real bitmaps (1x and 2x): a drawing-handler image can lose its template flag in
    /// the menu bar and then shows black on a dark menu bar instead of following its appearance.
    /// With `color`, the glyph is drawn in that color and is not a template (used to flag an active rule:
    /// on macOS 26 a tinted status button drops out of the menu bar's light/dark styling and shows black).
    static func menuBarImage(size: CGFloat = 16, color: NSColor? = nil) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        for scale in [1, 2] {
            let px = Int(size) * scale
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            rep.size = img.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw(in: CGRect(origin: .zero, size: img.size).insetBy(dx: 0.5, dy: 0.5), color: color ?? .black)
            NSGraphicsContext.restoreGraphicsState()
            img.addRepresentation(rep)
        }
        img.isTemplate = color == nil
        return img
    }

    // MARK: App icon

    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    /// Draw the app icon into a square of side `s` (macOS icon grid: 824/1024 body, rounded square).
    static func drawAppIcon(side s: CGFloat) {
        let body = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
        let radius = body.width * 0.225
        let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

        // Drop shadow under the tile.
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.28)
        sh.shadowBlurRadius = s * 0.022
        sh.shadowOffset = NSSize(width: 0, height: -s * 0.010)
        sh.set()
        rgb(0x1b2a4a).setFill()
        squircle.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Hot (top-left) to cool (bottom-right): the app's job in one gradient.
        NSGraphicsContext.saveGraphicsState()
        squircle.addClip()
        NSGradient(colors: [rgb(0xff8a3d), rgb(0xe8445a), rgb(0x7048e8), rgb(0x1c7ed6)],
                   atLocations: [0, 0.32, 0.68, 1], colorSpace: .sRGB)!.draw(in: body, angle: -50)
        // Soft top sheen.
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
            .draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        let c = CGPoint(x: body.midX, y: body.midY)
        // Fan housing ring.
        let ringR = body.width * 0.395
        let ring = NSBezierPath(ovalIn: CGRect(x: c.x - ringR, y: c.y - ringR, width: 2 * ringR, height: 2 * ringR))
        ring.lineWidth = s * 0.018
        NSColor.white.withAlphaComponent(0.30).setStroke()
        ring.stroke()

        // The fan, with a subtle shadow for depth.
        NSGraphicsContext.saveGraphicsState()
        let fs = NSShadow()
        fs.shadowColor = NSColor.black.withAlphaComponent(0.25)
        fs.shadowBlurRadius = s * 0.015
        fs.shadowOffset = NSSize(width: 0, height: -s * 0.006)
        fs.set()
        let fanR = body.width * 0.335
        draw(in: CGRect(x: c.x - fanR, y: c.y - fanR, width: 2 * fanR, height: 2 * fanR), color: .white)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func png(side px: Int, draw: (CGFloat) -> Void) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: px, height: px)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Write an .iconset directory (feed to `iconutil -c icns`).
    static func writeIconset(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try png(side: base * scale, draw: drawAppIcon)!.write(to: dir.appendingPathComponent(name))
            }
        }
    }
}
