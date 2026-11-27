#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// MARK: - Color & Drawing Utilities

func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func makeCanvas(width: Int, height: Int, draw: (CGContext, CGFloat, CGFloat) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high
    draw(cg, CGFloat(width), CGFloat(height))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ReadmeComposer", code: 1)
    }
    try data.write(to: url)
}

func loadCGImage(_ path: String) -> CGImage {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let rep = NSBitmapImageRep(data: data),
          let cg = rep.cgImage else {
        fatalError("Failed to load image at \(path)")
    }
    return cg
}

func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let bezier = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let path = CGMutablePath()
    var pts = [NSPoint](repeating: .zero, count: 3)
    for i in 0..<bezier.elementCount {
        let t = bezier.element(at: i, associatedPoints: &pts)
        switch t {
        case .moveTo: path.move(to: pts[0])
        case .lineTo: path.addLine(to: pts[0])
        case .curveTo, .cubicCurveTo: path.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
        case .quadraticCurveTo: path.addQuadCurve(to: pts[1], control: pts[0])
        case .closePath: path.closeSubpath()
        @unknown default: break
        }
    }
    return path
}

func fillGradient(
    _ cg: CGContext,
    rect: CGRect,
    colors: [NSColor],
    locations: [CGFloat],
    start: CGPoint,
    end: CGPoint
) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let cgColors = colors.map(\.cgColor) as CFArray
    guard let grad = CGGradient(colorsSpace: space, colors: cgColors, locations: locations) else { return }
    cg.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func fillRadialGlow(_ cg: CGContext, center: CGPoint, radius: CGFloat, color: NSColor) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let cols = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
    guard let grad = CGGradient(colorsSpace: space, colors: cols, locations: [0, 1]) else { return }
    cg.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

/// Re-composes an ultra-wide drawer screenshot into a crisp 16-card-proportioned MacBook width
/// by keeping the left cards + Pinboard tabs and splicing the right-hand actions cap seamlessly.
func makeCompactWidthDrawerImage(_ source: CGImage, targetWidthPx: Int) -> CGImage {
    let srcW = source.width
    let srcH = source.height
    guard srcW > targetWidthPx else { return source }

    let rightCapW = 190
    let leftTakeW = targetWidthPx - rightCapW

    let leftCrop = source.cropping(to: CGRect(x: 0, y: 0, width: leftTakeW, height: srcH))!
    let rightCrop = source.cropping(to: CGRect(x: srcW - rightCapW, y: 0, width: rightCapW, height: srcH))!

    let rep = makeCanvas(width: targetWidthPx, height: srcH) { cg, _, h in
        cg.draw(leftCrop, in: CGRect(x: 0, y: 0, width: CGFloat(leftTakeW), height: h))
        cg.draw(rightCrop, in: CGRect(x: CGFloat(leftTakeW), y: 0, width: CGFloat(rightCapW), height: h))
    }
    return rep.cgImage!
}

func drawText(
    _ text: String,
    at point: CGPoint,
    font: NSFont,
    color: NSColor,
    tracking: CGFloat = 0
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .kern: tracking
    ]
    (text as NSString).draw(at: point, withAttributes: attrs)
}

func drawPillBadge(
    _ cg: CGContext,
    origin: CGPoint,
    text: String,
    dotColor: NSColor,
    bgColor: NSColor,
    textColor: NSColor
) {
    let font = NSFont.systemFont(ofSize: 20, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: 1.1]
    let textSize = (text as NSString).size(withAttributes: attrs)
    let pillW = textSize.width + 54
    let pillH: CGFloat = 40
    let rect = CGRect(x: origin.x, y: origin.y, width: pillW, height: pillH)

    cg.saveGState()
    cg.addPath(roundedPath(rect, radius: pillH / 2))
    cg.setFillColor(bgColor.cgColor)
    cg.fillPath()
    cg.setFillColor(dotColor.cgColor)
    cg.fillEllipse(in: CGRect(x: rect.minX + 16, y: rect.midY - 6, width: 12, height: 12))
    cg.restoreGState()

    let drawPt = CGPoint(x: rect.minX + 36, y: rect.midY - textSize.height / 2)
    (text as NSString).draw(at: drawPt, withAttributes: [
        .font: font,
        .foregroundColor: textColor,
        .kern: 1.1
    ])
}

func drawImageWithShadow(
    _ cg: CGContext,
    image: CGImage,
    in rect: CGRect,
    cornerRadius: CGFloat,
    backingColor: NSColor = .white,
    backingInset: CGFloat = 0,
    shadowBlur: CGFloat = 42,
    shadowOffsetY: CGFloat = -16,
    shadowAlpha: CGFloat = 0.28
) {
    let shadowRect = rect.insetBy(dx: backingInset, dy: backingInset)
    let shadowPath = roundedPath(shadowRect, radius: max(4, cornerRadius - backingInset * 0.5))
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: shadowOffsetY),
        blur: shadowBlur,
        color: NSColor(calibratedWhite: 0, alpha: shadowAlpha).cgColor
    )
    cg.addPath(shadowPath)
    cg.setFillColor(backingColor.cgColor)
    cg.fillPath()
    cg.restoreGState()

    let clipPath = roundedPath(rect, radius: cornerRadius)
    cg.saveGState()
    cg.addPath(clipPath)
    cg.clip()
    cg.draw(image, in: rect)
    cg.restoreGState()
}

// MARK: - Load Raw Assets

let rawDir = "/tmp/pasto-readme-raw"
let outDir = FileManager.default.currentDirectoryPath + "/assets/readme"

let lightDrawerRaw = loadCGImage("\(rawDir)/light-drawer.png")
let darkDrawerRaw = loadCGImage("\(rawDir)/dark-drawer.png")
let lightQuickLook = loadCGImage("\(rawDir)/light-modals/light-quicklook.png")
let lightStack = loadCGImage("\(rawDir)/light-modals/light-pastestack.png")
let lightSettings = loadCGImage("\(rawDir)/light-modals/light-settings.png")
let menuBarIcon = loadCGImage("PestoClipboard/PestoClipboard/Assets.xcassets/MenuBarIcon.imageset/menubar_2x.png")
let appIcon = loadCGImage("PestoClipboard/PestoClipboard/Assets.xcassets/AppIcon.appiconset/icon_256x256.png")

// Crop ultra-wide drawer strips down to crisp 3180px Retina width (all 6 cards + tabs fit cleanly!)
let lightDrawer = makeCompactWidthDrawerImage(lightDrawerRaw, targetWidthPx: 3180)
let darkDrawer = makeCompactWidthDrawerImage(darkDrawerRaw, targetWidthPx: 3180)

// MARK: - 1. Hero Showcase (`hero-showcase.png` — 2000 x 1080)

let heroRep = makeCanvas(width: 2000, height: 1080) { cg, w, h in
    let frameRect = CGRect(x: 0, y: 0, width: w, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(frameRect, radius: 36))
    cg.clip()

    // Vibrant sunlit Paste-meets-macOS-Sequoia gradient wallpaper
    fillGradient(
        cg,
        rect: frameRect,
        colors: [
            srgb(255, 241, 229),
            srgb(245, 236, 255),
            srgb(222, 239, 255)
        ],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 0, y: h),
        end: CGPoint(x: w, y: 0)
    )

    // Lush color aurora blobs
    fillRadialGlow(cg, center: CGPoint(x: 320, y: 880), radius: 680, color: srgb(255, 118, 88, 0.42))
    fillRadialGlow(cg, center: CGPoint(x: 1680, y: 860), radius: 720, color: srgb(10, 132, 255, 0.36))
    fillRadialGlow(cg, center: CGPoint(x: 1040, y: 380), radius: 640, color: srgb(255, 190, 40, 0.28))

    // Simulated macOS Top Menu Bar
    let menuBarRect = CGRect(x: 0, y: h - 54, width: w, height: 54)
    cg.setFillColor(srgb(255, 255, 255, 0.58).cgColor)
    cg.fill(menuBarRect)
    cg.setFillColor(srgb(0, 0, 0, 0.06).cgColor)
    cg.fill(CGRect(x: 0, y: h - 55, width: w, height: 1))

    drawText("", at: CGPoint(x: 34, y: h - 41), font: .systemFont(ofSize: 22, weight: .semibold), color: srgb(22, 26, 36))
    drawText("Pasto", at: CGPoint(x: 74, y: h - 40), font: .systemFont(ofSize: 20, weight: .bold), color: srgb(22, 26, 36))
    drawText("File   Edit   View   Pinboards   Window", at: CGPoint(x: 156, y: h - 40), font: .systemFont(ofSize: 19, weight: .medium), color: srgb(22, 26, 36, 0.68))

    // Pasto custom menu bar icon on the right side of the macOS menu bar
    let mbIconRect = CGRect(x: w - 270, y: h - 43, width: 32, height: 32)
    cg.saveGState()
    cg.clip(to: mbIconRect, mask: menuBarIcon)
    cg.setFillColor(srgb(20, 24, 34).cgColor)
    cg.fill(mbIconRect)
    cg.restoreGState()
    drawText("⇧⌘V", at: CGPoint(x: w - 226, y: h - 39), font: .systemFont(ofSize: 17, weight: .semibold), color: srgb(10, 114, 238))
    drawText("Fri 09:41", at: CGPoint(x: w - 140, y: h - 39), font: .systemFont(ofSize: 19, weight: .medium), color: srgb(22, 26, 36, 0.80))

    // Subtle floating background editor card on the desktop so the bottom drawer pops in context
    let bgWinRect = CGRect(x: 250, y: 470, width: 1500, height: 485)
    let bgWinPath = roundedPath(bgWinRect, radius: 24)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: srgb(20, 30, 60, 0.12).cgColor)
    cg.addPath(bgWinPath)
    cg.setFillColor(srgb(255, 255, 255, 0.78).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Window traffic lights
    let dotColors = [srgb(255, 95, 86), srgb(255, 189, 46), srgb(39, 201, 63)]
    for (i, c) in dotColors.enumerated() {
        cg.setFillColor(c.cgColor)
        cg.fillEllipse(in: CGRect(x: bgWinRect.minX + 28 + CGFloat(i) * 26, y: bgWinRect.maxY - 38, width: 15, height: 15))
    }

    // Hero headline inside the desktop workspace window
    cg.draw(appIcon, in: CGRect(x: bgWinRect.minX + 64, y: bgWinRect.maxY - 196, width: 108, height: 108))
    drawText(
        "Your visual clipboard, reimagined.",
        at: CGPoint(x: bgWinRect.minX + 194, y: bgWinRect.maxY - 134),
        font: .systemFont(ofSize: 44, weight: .bold),
        color: srgb(18, 22, 34),
        tracking: -0.8
    )
    drawText(
        "Press ⇧⌘V anywhere — color-coded cards, Pinboards, Vision OCR, Paste Stack & Unix-socket CLI.",
        at: CGPoint(x: bgWinRect.minX + 196, y: bgWinRect.maxY - 178),
        font: .systemFont(ofSize: 23, weight: .medium),
        color: srgb(68, 76, 96)
    )

    // Feature pills inside workspace card
    drawPillBadge(cg, origin: CGPoint(x: bgWinRect.minX + 68, y: bgWinRect.maxY - 266), text: "LIQUID GLASS SHELF", dotColor: srgb(10, 132, 255), bgColor: srgb(10, 132, 255, 0.10), textColor: srgb(8, 102, 220))
    drawPillBadge(cg, origin: CGPoint(x: bgWinRect.minX + 362, y: bgWinRect.maxY - 266), text: "COLORED PINBOARDS", dotColor: srgb(255, 69, 58), bgColor: srgb(255, 69, 58, 0.10), textColor: srgb(212, 42, 32))
    drawPillBadge(cg, origin: CGPoint(x: bgWinRect.minX + 680, y: bgWinRect.maxY - 266), text: "ON-DEVICE VISION OCR", dotColor: srgb(255, 159, 10), bgColor: srgb(255, 159, 10, 0.12), textColor: srgb(196, 110, 0))
    drawPillBadge(cg, origin: CGPoint(x: bgWinRect.minX + 1016, y: bgWinRect.maxY - 266), text: "PASTO CLI INCLUDED", dotColor: srgb(48, 209, 88), bgColor: srgb(48, 209, 88, 0.12), textColor: srgb(22, 148, 56))

    // Hero Bottom Paste Drawer (full crisp width across bottom!)
    let drawerW: CGFloat = 1916
    let drawerAspect = CGFloat(lightDrawer.height) / CGFloat(lightDrawer.width)
    let drawerH = drawerW * drawerAspect // ~402 px
    let drawerRect = CGRect(x: (w - drawerW) / 2, y: 38, width: drawerW, height: drawerH)
    drawImageWithShadow(cg, image: lightDrawer, in: drawerRect, cornerRadius: 30, shadowBlur: 54, shadowOffsetY: -18, shadowAlpha: 0.26)

    cg.restoreGState()
}
try savePNG(heroRep, to: "\(outDir)/hero-showcase.png")

// MARK: - 2. Dark Mode & Power Search Showcase (`dark-search-showcase.png` — 2000 x 760)

let darkRep = makeCanvas(width: 2000, height: 760) { cg, w, h in
    let frameRect = CGRect(x: 0, y: 0, width: w, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(frameRect, radius: 36))
    cg.clip()

    fillGradient(
        cg,
        rect: frameRect,
        colors: [srgb(17, 20, 34), srgb(10, 12, 22)],
        locations: [0.0, 1.0],
        start: CGPoint(x: 0, y: h),
        end: CGPoint(x: w, y: 0)
    )
    fillRadialGlow(cg, center: CGPoint(x: 460, y: 640), radius: 640, color: srgb(88, 86, 214, 0.36))
    fillRadialGlow(cg, center: CGPoint(x: 1580, y: 580), radius: 640, color: srgb(10, 132, 255, 0.30))

    drawPillBadge(
        cg,
        origin: CGPoint(x: 68, y: h - 102),
        text: "⌘F · INSTANT POWER SEARCH & PINBOARDS",
        dotColor: srgb(56, 189, 248),
        bgColor: srgb(56, 189, 248, 0.15),
        textColor: srgb(140, 218, 255)
    )
    drawText(
        "Find anything in milliseconds — even text inside screenshots.",
        at: CGPoint(x: 68, y: h - 172),
        font: .systemFont(ofSize: 42, weight: .bold),
        color: .white,
        tracking: -0.6
    )
    drawText(
        "Filter by Link, Code, Image, Color, File, Source App, or Date — and switch Pinboards with a single keystroke.",
        at: CGPoint(x: 68, y: h - 216),
        font: .systemFont(ofSize: 23, weight: .regular),
        color: srgb(186, 196, 220)
    )

    let drawerW: CGFloat = 1904
    let drawerH = drawerW * (CGFloat(darkDrawer.height) / CGFloat(darkDrawer.width))
    let drawerRect = CGRect(x: (w - drawerW) / 2, y: 44, width: drawerW, height: drawerH)
    drawImageWithShadow(cg, image: darkDrawer, in: drawerRect, cornerRadius: 30, backingColor: srgb(20, 22, 28), shadowBlur: 56, shadowOffsetY: -20, shadowAlpha: 0.55)

    // Subtle outer border for dark GitHub themes
    cg.addPath(roundedPath(frameRect.insetBy(dx: 1.5, dy: 1.5), radius: 34.5))
    cg.setStrokeColor(srgb(255, 255, 255, 0.12).cgColor)
    cg.setLineWidth(3)
    cg.strokePath()
    cg.restoreGState()
}
try savePNG(darkRep, to: "\(outDir)/dark-search-showcase.png")

// MARK: - 3. Two-Up Bento: Quick Look + Paste Stack (`bento-quicklook-stack.png` — 2000 x 980)

let bento1Rep = makeCanvas(width: 2000, height: 980) { cg, w, h in
    let gap: CGFloat = 36
    let cardW = (w - gap) / 2

    // Left Card: Quick Look
    let leftRect = CGRect(x: 0, y: 0, width: cardW, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(leftRect, radius: 34))
    cg.clip()
    fillGradient(
        cg,
        rect: leftRect,
        colors: [srgb(232, 250, 240), srgb(214, 240, 255)],
        locations: [0, 1],
        start: CGPoint(x: 0, y: h),
        end: CGPoint(x: cardW, y: 0)
    )
    fillRadialGlow(cg, center: CGPoint(x: 200, y: 820), radius: 520, color: srgb(48, 209, 88, 0.25))

    drawPillBadge(cg, origin: CGPoint(x: 54, y: h - 94), text: "SPACE · QUICK LOOK", dotColor: srgb(32, 186, 76), bgColor: srgb(32, 186, 76, 0.14), textColor: srgb(18, 128, 52))
    drawText("Inspect & extract before pasting.", at: CGPoint(x: 54, y: h - 158), font: .systemFont(ofSize: 38, weight: .bold), color: srgb(18, 24, 36), tracking: -0.5)
    drawText("Preview full links, syntax-highlighted code, HEX/RGB/HSL", at: CGPoint(x: 54, y: h - 200), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(68, 82, 98))
    drawText("swatches, and 1-click Vision OCR text from images.", at: CGPoint(x: 54, y: h - 228), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(68, 82, 98))

    let qlW: CGFloat = cardW - 92
    let qlH = qlW * (CGFloat(lightQuickLook.height) / CGFloat(lightQuickLook.width))
    let qlRect = CGRect(x: 46, y: 54, width: qlW, height: qlH)
    drawImageWithShadow(cg, image: lightQuickLook, in: qlRect, cornerRadius: 24, backingColor: .white, backingInset: 18, shadowBlur: 34, shadowOffsetY: -12, shadowAlpha: 0.16)
    cg.restoreGState()

    // Right Card: Paste Stack
    let rightRect = CGRect(x: cardW + gap, y: 0, width: cardW, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(rightRect, radius: 34))
    cg.clip()
    fillGradient(
        cg,
        rect: rightRect,
        colors: [srgb(238, 236, 255), srgb(255, 234, 244)],
        locations: [0, 1],
        start: CGPoint(x: rightRect.minX, y: h),
        end: CGPoint(x: rightRect.maxX, y: 0)
    )
    fillRadialGlow(cg, center: CGPoint(x: rightRect.midX + 180, y: 820), radius: 520, color: srgb(88, 86, 214, 0.24))

    drawPillBadge(cg, origin: CGPoint(x: rightRect.minX + 54, y: h - 94), text: "⇧⌘C · PASTE STACK", dotColor: srgb(88, 86, 214), bgColor: srgb(88, 86, 214, 0.14), textColor: srgb(66, 62, 184))
    drawText("Copy 1–2–3. Paste in sequence.", at: CGPoint(x: rightRect.minX + 54, y: h - 158), font: .systemFont(ofSize: 38, weight: .bold), color: srgb(18, 24, 36), tracking: -0.5)
    drawText("Queue multiple items into a floating sequential stack,", at: CGPoint(x: rightRect.minX + 54, y: h - 200), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(74, 72, 102))
    drawText("drag to reorder, reverse, or paste all at once.", at: CGPoint(x: rightRect.minX + 54, y: h - 228), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(74, 72, 102))

    let stH: CGFloat = 640
    let stW = stH * (CGFloat(lightStack.width) / CGFloat(lightStack.height))
    let stRect = CGRect(x: rightRect.midX - stW / 2, y: 38, width: stW, height: stH)
    drawImageWithShadow(cg, image: lightStack, in: stRect, cornerRadius: 24, backingColor: .white, backingInset: 22, shadowBlur: 34, shadowOffsetY: -12, shadowAlpha: 0.16)
    cg.restoreGState()
}
try savePNG(bento1Rep, to: "\(outDir)/bento-quicklook-stack.png")

// MARK: - 4. Two-Up Bento: Pasto CLI Terminal + Native Settings (`bento-cli-settings.png` — 2000 x 980)

let bento2Rep = makeCanvas(width: 2000, height: 980) { cg, w, h in
    let gap: CGFloat = 36
    let cardW = (w - gap) / 2

    // Left Card: Pasto CLI Terminal
    let leftRect = CGRect(x: 0, y: 0, width: cardW, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(leftRect, radius: 34))
    cg.clip()
    fillGradient(
        cg,
        rect: leftRect,
        colors: [srgb(20, 25, 42), srgb(12, 15, 26)],
        locations: [0, 1],
        start: CGPoint(x: 0, y: h),
        end: CGPoint(x: cardW, y: 0)
    )
    fillRadialGlow(cg, center: CGPoint(x: 240, y: 760), radius: 520, color: srgb(10, 132, 255, 0.32))

    drawPillBadge(cg, origin: CGPoint(x: 54, y: h - 94), text: "UNIX SOCKET IPC · PASTO CLI", dotColor: srgb(48, 209, 88), bgColor: srgb(48, 209, 88, 0.16), textColor: srgb(112, 238, 144))
    drawText("Built for shells & AI agents.", at: CGPoint(x: 54, y: h - 158), font: .systemFont(ofSize: 38, weight: .bold), color: .white, tracking: -0.5)
    drawText("Pipe, search, organize Pinboards, and trigger live", at: CGPoint(x: 54, y: h - 200), font: .systemFont(ofSize: 21, weight: .regular), color: srgb(184, 196, 220))
    drawText("macOS pastes in <1 ms via pasto.sock + SQLite fallback.", at: CGPoint(x: 54, y: h - 228), font: .systemFont(ofSize: 21, weight: .regular), color: srgb(184, 196, 220))

    // Render sleek Ghostty-style macOS Terminal Window
    let termRect = CGRect(x: 54, y: 56, width: cardW - 108, height: 618)
    let termPath = roundedPath(termRect, radius: 22)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: srgb(0, 0, 0, 0.55).cgColor)
    cg.addPath(termPath)
    cg.setFillColor(srgb(15, 18, 28).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(termPath)
    cg.clip()
    cg.setFillColor(srgb(26, 31, 46).cgColor)
    cg.fill(CGRect(x: termRect.minX, y: termRect.maxY - 52, width: termRect.width, height: 52))
    let tDots = [srgb(255, 95, 86), srgb(255, 189, 46), srgb(39, 201, 63)]
    for (i, c) in tDots.enumerated() {
        cg.setFillColor(c.cgColor)
        cg.fillEllipse(in: CGRect(x: termRect.minX + 22 + CGFloat(i) * 24, y: termRect.maxY - 33, width: 14, height: 14))
    }
    drawText("ghostty — pasto", at: CGPoint(x: termRect.midX - 72, y: termRect.maxY - 36), font: .monospacedSystemFont(ofSize: 16, weight: .semibold), color: srgb(156, 168, 194))

    let monoBold = NSFont.monospacedSystemFont(ofSize: 18, weight: .semibold)
    let monoReg = NSFont.monospacedSystemFont(ofSize: 17.5, weight: .regular)
    let promptCol = srgb(56, 189, 248)
    let cmdCol = srgb(244, 247, 255)
    let dimCol = srgb(138, 152, 182)
    let greenCol = srgb(74, 222, 128)
    let amberCol = srgb(251, 191, 36)

    var ty = termRect.maxY - 98
    func line(_ prompt: String?, _ text: String, color: NSColor, bold: Bool = false) {
        var x = termRect.minX + 28
        if let p = prompt {
            drawText(p, at: CGPoint(x: x, y: ty), font: monoBold, color: promptCol)
            x += 28
        }
        drawText(text, at: CGPoint(x: x, y: ty), font: bold ? monoBold : monoReg, color: color)
        ty -= 32
    }

    line("$", "cat deploy.sh | pasto add -t \"Prod Deploy\" -p \"Snippets\"", color: cmdCol, bold: true)
    line(nil, "Added text item (148 chars) [46f20692]", color: greenCol)
    ty -= 12
    line("$", "pasto search \"Deploy\" --kind code", color: cmdCol, bold: true)
    line(nil, "#   ID        KIND   PINBOARDS   PREVIEW", color: dimCol)
    line(nil, "1   46f20692  code   Snippets    Prod Deploy", color: amberCol)
    ty -= 12
    line("$", "pasto paste 1 --plain --app Ghostty", color: cmdCol, bold: true)
    line(nil, "Pasted item 46f20692 [46f20692]", color: greenCol)
    ty -= 12
    line("$", "pasto status", color: cmdCol, bold: true)
    line(nil, "Backend:   ipc (Pasto.app running)", color: srgb(196, 208, 232))
    line(nil, "Items:     42 (9 pinned across 4 pinboards)", color: srgb(196, 208, 232))
    line(nil, "Socket:    ~/Library/Application Support/Pasto/pasto.sock", color: dimCol)
    cg.restoreGState()

    cg.addPath(termPath)
    cg.setStrokeColor(srgb(255, 255, 255, 0.14).cgColor)
    cg.setLineWidth(2)
    cg.strokePath()

    cg.addPath(roundedPath(leftRect.insetBy(dx: 1.5, dy: 1.5), radius: 32.5))
    cg.setStrokeColor(srgb(255, 255, 255, 0.12).cgColor)
    cg.setLineWidth(3)
    cg.strokePath()
    cg.restoreGState()

    // Right Card: Native macOS Settings
    let rightRect = CGRect(x: cardW + gap, y: 0, width: cardW, height: h)
    cg.saveGState()
    cg.addPath(roundedPath(rightRect, radius: 34))
    cg.clip()
    fillGradient(
        cg,
        rect: rightRect,
        colors: [srgb(255, 242, 230), srgb(255, 230, 238)],
        locations: [0, 1],
        start: CGPoint(x: rightRect.minX, y: h),
        end: CGPoint(x: rightRect.maxX, y: 0)
    )
    fillRadialGlow(cg, center: CGPoint(x: rightRect.midX + 140, y: 820), radius: 520, color: srgb(255, 149, 0, 0.22))

    drawPillBadge(cg, origin: CGPoint(x: rightRect.minX + 54, y: h - 94), text: "⌘, · NATIVE PREFERENCES & PRIVACY", dotColor: srgb(255, 122, 24), bgColor: srgb(255, 122, 24, 0.14), textColor: srgb(196, 78, 6))
    drawText("Crafted like a first-party Mac app.", at: CGPoint(x: rightRect.minX + 54, y: h - 158), font: .systemFont(ofSize: 38, weight: .bold), color: srgb(18, 24, 36), tracking: -0.5)
    drawText("Password-manager filtering, screen-sharing privacy,", at: CGPoint(x: rightRect.minX + 54, y: h - 200), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(92, 74, 72))
    drawText("custom shortcuts, and 1-click CLI installation.", at: CGPoint(x: rightRect.minX + 54, y: h - 228), font: .systemFont(ofSize: 21, weight: .medium), color: srgb(92, 74, 72))

    let setW: CGFloat = cardW - 96
    let setH = setW * (CGFloat(lightSettings.height) / CGFloat(lightSettings.width))
    let setRect = CGRect(x: rightRect.minX + 48, y: 48, width: setW, height: setH)
    drawImageWithShadow(cg, image: lightSettings, in: setRect, cornerRadius: 22, shadowBlur: 38, shadowOffsetY: -14, shadowAlpha: 0.18)
    cg.restoreGState()
}
try savePNG(bento2Rep, to: "\(outDir)/bento-cli-settings.png")

print("✅ Composed all 4 Pasto product showcase graphics in assets/readme/")
