#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// MARK: - Helpers

func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encode failed"])
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

func makeBitmap(pixelWidth: Int, pixelHeight: Int, draw: (CGContext, CGFloat, CGFloat) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixelWidth, height: pixelHeight)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high

    draw(cg, CGFloat(pixelWidth), CGFloat(pixelHeight))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func continuousRoundedRectPath(_ rect: CGRect, radius r: CGFloat) -> CGPath {
    let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
    let cgPath = CGMutablePath()
    var points = [NSPoint](repeating: .zero, count: 3)
    for i in 0..<path.elementCount {
        let type = path.element(at: i, associatedPoints: &points)
        switch type {
        case .moveTo:
            cgPath.move(to: points[0])
        case .lineTo:
            cgPath.addLine(to: points[0])
        case .curveTo, .cubicCurveTo:
            cgPath.addCurve(to: points[2], control1: points[0], control2: points[1])
        case .quadraticCurveTo:
            cgPath.addQuadCurve(to: points[1], control: points[0])
        case .closePath:
            cgPath.closeSubpath()
        @unknown default:
            break
        }
    }
    return cgPath
}

func drawClippedLinearGradient(
    in cg: CGContext,
    rect: CGRect,
    topColor: NSColor,
    bottomColor: NSColor
) {
    cg.saveGState()
    cg.clip(to: rect)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let colors = [topColor.cgColor, bottomColor.cgColor] as CFArray
    if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    cg.restoreGState()
}

// MARK: - 1. Pasto Master App Icon (1024x1024 coordinate space, Apple HIG 824x824 squircle)

func renderAppIcon(pixelSize: Int) -> NSBitmapImageRep {
    makeBitmap(pixelWidth: pixelSize, pixelHeight: pixelSize) { cg, w, _ in
        let scale = w / 1024.0
        cg.scaleBy(x: scale, y: scale)

        let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let iconRadius: CGFloat = 186
        let squircle = continuousRoundedRectPath(iconRect, radius: iconRadius)

        if pixelSize >= 64 {
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -12),
                blur: 28,
                color: NSColor(calibratedWhite: 0, alpha: 0.32).cgColor
            )
            cg.addPath(squircle)
            cg.setFillColor(srgb(15, 19, 30).cgColor)
            cg.fillPath()
            cg.restoreGState()
        }

        cg.saveGState()
        cg.addPath(squircle)
        cg.clip()

        // Deep Midnight Indigo-Slate Squircle Canvas
        drawClippedLinearGradient(
            in: cg,
            rect: iconRect,
            topColor: srgb(34, 42, 66),
            bottomColor: srgb(13, 16, 28)
        )

        // Ambient Electric Blue backlight behind hero card
        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        if let blueGlow = CGGradient(
            colorsSpace: srgbSpace,
            colors: [
                srgb(16, 140, 255, 0.30).cgColor,
                srgb(16, 140, 255, 0.0).cgColor
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            cg.drawRadialGradient(
                blueGlow,
                startCenter: CGPoint(x: 512, y: 540),
                startRadius: 20,
                endCenter: CGPoint(x: 512, y: 500),
                endRadius: 430,
                options: []
            )
        }

        func drawFannedCard(
            center: CGPoint,
            size: CGSize,
            angleDegrees: CGFloat,
            topColor: NSColor,
            bottomColor: NSColor
        ) {
            cg.saveGState()
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: angleDegrees * .pi / 180.0)

            let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            let path = continuousRoundedRectPath(rect, radius: 64)

            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -10),
                blur: 24,
                color: NSColor(calibratedWhite: 0, alpha: 0.38).cgColor
            )
            cg.addPath(path)
            cg.setFillColor(bottomColor.cgColor)
            cg.fillPath()
            cg.restoreGState()

            cg.saveGState()
            cg.addPath(path)
            cg.clip()
            drawClippedLinearGradient(in: cg, rect: rect, topColor: topColor, bottomColor: bottomColor)

            let headerRect = CGRect(x: rect.minX, y: rect.maxY - 86, width: rect.width, height: 86)
            cg.setFillColor(srgb(255, 255, 255, 0.16).cgColor)
            cg.fill(headerRect)

            let line1 = continuousRoundedRectPath(
                CGRect(x: rect.minX + 36, y: rect.maxY - 146, width: rect.width * 0.54, height: 18),
                radius: 9
            )
            let line2 = continuousRoundedRectPath(
                CGRect(x: rect.minX + 36, y: rect.maxY - 182, width: rect.width * 0.36, height: 18),
                radius: 9
            )
            cg.setFillColor(srgb(255, 255, 255, 0.30).cgColor)
            cg.addPath(line1)
            cg.fillPath()
            cg.setFillColor(srgb(255, 255, 255, 0.20).cgColor)
            cg.addPath(line2)
            cg.fillPath()
            cg.restoreGState()

            cg.addPath(path)
            cg.setStrokeColor(srgb(255, 255, 255, 0.26).cgColor)
            cg.setLineWidth(2.5)
            cg.strokePath()

            cg.restoreGState()
        }

        // Left Fanned Card — Coral Red Pinboard
        drawFannedCard(
            center: CGPoint(x: 350, y: 492),
            size: CGSize(width: 340, height: 424),
            angleDegrees: 15.0,
            topColor: srgb(255, 88, 76),
            bottomColor: srgb(222, 42, 35)
        )

        // Right Fanned Card — Sunburst Amber Pinboard
        drawFannedCard(
            center: CGPoint(x: 674, y: 492),
            size: CGSize(width: 340, height: 424),
            angleDegrees: -15.0,
            topColor: srgb(255, 198, 30),
            bottomColor: srgb(240, 134, 6)
        )

        // Center Hero Pasto Card (White card surface + Signature Electric Blue Paste Header)
        let heroRect = CGRect(x: 304, y: 248, width: 416, height: 508)
        let heroRadius: CGFloat = 78
        let heroPath = continuousRoundedRectPath(heroRect, radius: heroRadius)

        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -18),
            blur: 40,
            color: NSColor(calibratedWhite: 0, alpha: 0.50).cgColor
        )
        cg.addPath(heroPath)
        cg.setFillColor(srgb(255, 255, 255).cgColor)
        cg.fillPath()
        cg.restoreGState()

        cg.saveGState()
        cg.addPath(heroPath)
        cg.clip()

        // Crisp Porcelain-White Card Body
        drawClippedLinearGradient(
            in: cg,
            rect: heroRect,
            topColor: srgb(255, 255, 255),
            bottomColor: srgb(240, 244, 252)
        )

        // Signature Paste Electric Blue Top Header Band (clipped strictly to top 120px!)
        let headerHeight: CGFloat = 120
        let headerRect = CGRect(
            x: heroRect.minX,
            y: heroRect.maxY - headerHeight,
            width: heroRect.width,
            height: headerHeight
        )
        drawClippedLinearGradient(
            in: cg,
            rect: headerRect,
            topColor: srgb(38, 160, 255),
            bottomColor: srgb(8, 114, 240)
        )

        // Subtle shadow line directly below header band
        cg.setFillColor(srgb(10, 40, 90, 0.08).cgColor)
        cg.fill(CGRect(x: heroRect.minX, y: headerRect.minY - 2, width: heroRect.width, height: 2))

        // Header title capsule & app icon badge
        let pillPath = continuousRoundedRectPath(
            CGRect(x: heroRect.minX + 40, y: headerRect.midY - 11, width: 136, height: 22),
            radius: 11
        )
        cg.setFillColor(srgb(255, 255, 255, 0.94).cgColor)
        cg.addPath(pillPath)
        cg.fillPath()

        let badgeRect = CGRect(x: heroRect.maxX - 68, y: headerRect.midY - 15, width: 30, height: 30)
        cg.setFillColor(srgb(255, 255, 255, 0.94).cgColor)
        cg.fillEllipse(in: badgeRect)

        // Bold Geometric "P" Monogram centered in the porcelain-white body (y: 248..636)
        let stemLeft: CGFloat = 420
        let stemBottom: CGFloat = 330
        let stemTop: CGFloat = 556
        let stemWidth: CGFloat = 58
        let bowlRight: CGFloat = 610
        let bowlBottom: CGFloat = 420
        let bowlRadius: CGFloat = (stemTop - bowlBottom) / 2.0 // 68
        let bowlCenterY: CGFloat = bowlBottom + bowlRadius     // 488
        let bowlCenterX: CGFloat = bowlRight - bowlRadius      // 542
        let cornerR: CGFloat = 18

        let pPath = CGMutablePath()
        pPath.move(to: CGPoint(x: stemLeft, y: stemBottom + cornerR))
        pPath.addLine(to: CGPoint(x: stemLeft, y: stemTop - cornerR))
        pPath.addQuadCurve(to: CGPoint(x: stemLeft + cornerR, y: stemTop), control: CGPoint(x: stemLeft, y: stemTop))
        pPath.addLine(to: CGPoint(x: bowlCenterX, y: stemTop))
        pPath.addArc(
            center: CGPoint(x: bowlCenterX, y: bowlCenterY),
            radius: bowlRadius,
            startAngle: .pi / 2,
            endAngle: -.pi / 2,
            clockwise: true
        )
        pPath.addLine(to: CGPoint(x: stemLeft + stemWidth, y: bowlBottom))
        pPath.addLine(to: CGPoint(x: stemLeft + stemWidth, y: stemBottom + cornerR))
        pPath.addQuadCurve(
            to: CGPoint(x: stemLeft + stemWidth - cornerR, y: stemBottom),
            control: CGPoint(x: stemLeft + stemWidth, y: stemBottom)
        )
        pPath.addLine(to: CGPoint(x: stemLeft + cornerR, y: stemBottom))
        pPath.addQuadCurve(
            to: CGPoint(x: stemLeft, y: stemBottom + cornerR),
            control: CGPoint(x: stemLeft, y: stemBottom)
        )
        pPath.closeSubpath()

        let innerTop = stemTop - 48
        let innerBottom = bowlBottom + 48
        let innerRadius = (innerTop - innerBottom) / 2.0 // 20
        let innerCenterY = innerBottom + innerRadius
        let innerLeft = stemLeft + stemWidth
        let innerCenterX = bowlCenterX - 2

        pPath.move(to: CGPoint(x: innerLeft, y: innerBottom))
        pPath.addLine(to: CGPoint(x: innerLeft, y: innerTop))
        pPath.addLine(to: CGPoint(x: innerCenterX, y: innerTop))
        pPath.addArc(
            center: CGPoint(x: innerCenterX, y: innerCenterY),
            radius: innerRadius,
            startAngle: .pi / 2,
            endAngle: -.pi / 2,
            clockwise: true
        )
        pPath.closeSubpath()

        cg.saveGState()
        cg.addPath(pPath)
        cg.clip(using: .evenOdd)
        drawClippedLinearGradient(
            in: cg,
            rect: CGRect(x: stemLeft, y: stemBottom, width: 200, height: 235),
            topColor: srgb(28, 36, 58),
            bottomColor: srgb(15, 20, 34)
        )
        cg.restoreGState()

        // Signature Pinboard color dots along bottom-right of card footer
        if pixelSize >= 64 {
            let dotY: CGFloat = 290
            let dotR: CGFloat = 9.5
            let dotColors = [
                srgb(255, 69, 58),  // Coral
                srgb(255, 159, 10), // Amber
                srgb(48, 209, 88)   // Green
            ]
            for (idx, col) in dotColors.enumerated() {
                let cx = heroRect.maxX - 92 + CGFloat(idx) * 27
                cg.setFillColor(col.cgColor)
                cg.fillEllipse(in: CGRect(x: cx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
            }
        }

        cg.restoreGState() // end hero clip

        cg.addPath(heroPath)
        cg.setStrokeColor(srgb(255, 255, 255, 0.85).cgColor)
        cg.setLineWidth(2.0)
        cg.strokePath()

        cg.restoreGState() // end squircle clip

        // Outer squircle glass rim highlight
        cg.saveGState()
        let insetSquircle = continuousRoundedRectPath(iconRect.insetBy(dx: 1.5, dy: 1.5), radius: iconRadius - 1.5)
        cg.addPath(insetSquircle)
        cg.setStrokeColor(srgb(255, 255, 255, 0.22).cgColor)
        cg.setLineWidth(3.0)
        cg.strokePath()
        cg.restoreGState()
    }
}

// MARK: - 2. Pasto Menu Bar Template Icon (18x18pt -> 18px @1x, 36px @2x)

func renderMenuBarIcon(pixelSize: Int, paused: Bool) -> NSBitmapImageRep {
    makeBitmap(pixelWidth: pixelSize, pixelHeight: pixelSize) { cg, w, _ in
        let scale = w / 18.0
        cg.scaleBy(x: scale, y: scale)

        let black = NSColor(calibratedWhite: 0.0, alpha: 1.0).cgColor
        let secondaryBlack = NSColor(calibratedWhite: 0.0, alpha: 0.55).cgColor

        let frontRect = CGRect(x: 2.1, y: 2.3, width: 10.4, height: 12.4)
        let frontRadius: CGFloat = 2.5
        let frontPath = continuousRoundedRectPath(frontRect, radius: frontRadius)

        // Back tilted Paste card peeking top-right with crisp knockout gap
        cg.saveGState()
        let fullCanvas = CGMutablePath()
        fullCanvas.addRect(CGRect(x: 0, y: 0, width: 18, height: 18))
        let frontKnockout = continuousRoundedRectPath(
            frontRect.insetBy(dx: -1.15, dy: -1.15),
            radius: frontRadius + 0.9
        )
        fullCanvas.addPath(frontKnockout)
        cg.addPath(fullCanvas)
        cg.clip(using: .evenOdd)

        cg.translateBy(x: 11.2, y: 10.1)
        cg.rotate(by: -12.0 * .pi / 180.0)
        let backRect = CGRect(x: -5.0, y: -6.0, width: 10.0, height: 12.0)
        let backPath = continuousRoundedRectPath(backRect, radius: 2.4)
        cg.addPath(backPath)
        cg.setStrokeColor(secondaryBlack)
        cg.setLineWidth(1.5)
        cg.strokePath()
        cg.restoreGState()

        // Front Hero Pasto Card
        cg.saveGState()
        if paused {
            let maskPath = CGMutablePath()
            maskPath.addRect(CGRect(x: 0, y: 0, width: 18, height: 18))
            maskPath.addEllipse(in: CGRect(x: 9.4, y: 0.6, width: 7.8, height: 7.8))
            cg.addPath(maskPath)
            cg.clip(using: .evenOdd)
        }

        // Solid top header band
        cg.saveGState()
        cg.addPath(frontPath)
        cg.clip()
        cg.setFillColor(black)
        cg.fill(CGRect(x: frontRect.minX, y: frontRect.maxY - 3.3, width: frontRect.width, height: 3.5))
        cg.restoreGState()

        cg.addPath(frontPath)
        cg.setStrokeColor(black)
        cg.setLineWidth(1.5)
        cg.strokePath()

        // Crisp geometric "P" inside card body
        let pStemX: CGFloat = 5.1
        let pBottomY: CGFloat = 4.4
        let pTopY: CGFloat = 9.6
        let pBowlMidY: CGFloat = 6.8
        let pBowlRightX: CGFloat = 9.3
        let pBowlRadius: CGFloat = (pTopY - pBowlMidY) / 2.0

        let pStroke = CGMutablePath()
        pStroke.move(to: CGPoint(x: pStemX, y: pBottomY))
        pStroke.addLine(to: CGPoint(x: pStemX, y: pTopY))
        pStroke.addLine(to: CGPoint(x: pBowlRightX - pBowlRadius, y: pTopY))
        pStroke.addArc(
            center: CGPoint(x: pBowlRightX - pBowlRadius, y: pBowlMidY + pBowlRadius),
            radius: pBowlRadius,
            startAngle: .pi / 2,
            endAngle: -.pi / 2,
            clockwise: true
        )
        pStroke.addLine(to: CGPoint(x: pStemX, y: pBowlMidY))

        cg.addPath(pStroke)
        cg.setStrokeColor(black)
        cg.setLineWidth(1.55)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.strokePath()

        cg.restoreGState()

        if paused {
            cg.setFillColor(black)
            let bar1 = continuousRoundedRectPath(CGRect(x: 11.2, y: 2.0, width: 1.5, height: 4.8), radius: 0.75)
            let bar2 = continuousRoundedRectPath(CGRect(x: 13.8, y: 2.0, width: 1.5, height: 4.8), radius: 0.75)
            cg.addPath(bar1)
            cg.fillPath()
            cg.addPath(bar2)
            cg.fillPath()
        }
    }
}

// MARK: - 3. Clean Vector SVG Export for Repository Brand Assets

let pastoIconSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#222A42"/>
      <stop offset="100%" stop-color="#0D101C"/>
    </linearGradient>
    <linearGradient id="coral" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#FF584C"/>
      <stop offset="100%" stop-color="#DE2A23"/>
    </linearGradient>
    <linearGradient id="amber" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#FFC61E"/>
      <stop offset="100%" stop-color="#F08606"/>
    </linearGradient>
    <linearGradient id="cardSurface" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#FFFFFF"/>
      <stop offset="100%" stop-color="#F0F4FC"/>
    </linearGradient>
    <linearGradient id="blueHeader" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#26A0FF"/>
      <stop offset="100%" stop-color="#0872F0"/>
    </linearGradient>
    <clipPath id="heroClip">
      <rect x="304" y="268" width="416" height="508" rx="78"/>
    </clipPath>
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="186" fill="url(#bg)" stroke="#FFFFFF" stroke-opacity="0.2" stroke-width="3"/>
  <g transform="translate(350 532) rotate(-15)">
    <rect x="-170" y="-212" width="340" height="424" rx="64" fill="url(#coral)" stroke="#FFFFFF" stroke-opacity="0.26" stroke-width="2.5"/>
  </g>
  <g transform="translate(674 532) rotate(15)">
    <rect x="-170" y="-212" width="340" height="424" rx="64" fill="url(#amber)" stroke="#FFFFFF" stroke-opacity="0.26" stroke-width="2.5"/>
  </g>
  <g clip-path="url(#heroClip)">
    <rect x="304" y="268" width="416" height="508" rx="78" fill="url(#cardSurface)"/>
    <rect x="304" y="268" width="416" height="120" fill="url(#blueHeader)"/>
    <rect x="344" y="317" width="136" height="22" rx="11" fill="#FFFFFF" fill-opacity="0.94"/>
    <circle cx="667" cy="328" r="15" fill="#FFFFFF" fill-opacity="0.94"/>
    <path d="M420 676 V486 Q420 468 438 468 H542 A68 68 0 0 1 542 604 H478 V676 Q478 694 460 694 H438 Q420 694 420 676 Z M478 516 V556 H540 A20 20 0 0 0 540 516 Z" fill="#161E31" fill-rule="evenodd"/>
    <circle cx="628" cy="734" r="9.5" fill="#FF453A"/>
    <circle cx="655" cy="734" r="9.5" fill="#FF9F0A"/>
    <circle cx="682" cy="734" r="9.5" fill="#30D158"/>
  </g>
  <rect x="304" y="268" width="416" height="508" rx="78" fill="none" stroke="#FFFFFF" stroke-opacity="0.85" stroke-width="2"/>
</svg>
"""

// MARK: - 4. Verification Sheet

func renderVerificationPreview(to url: URL) throws {
    let preview = makeBitmap(pixelWidth: 960, pixelHeight: 420) { cg, w, h in
        drawClippedLinearGradient(
            in: cg,
            rect: CGRect(x: 0, y: 0, width: w, height: h),
            topColor: srgb(24, 26, 34),
            bottomColor: srgb(16, 18, 24)
        )

        if let cgImg = renderAppIcon(pixelSize: 512).cgImage {
            cg.draw(cgImg, in: CGRect(x: 40, y: 50, width: 320, height: 320))
        }
        if let cg64 = renderAppIcon(pixelSize: 128).cgImage {
            cg.draw(cg64, in: CGRect(x: 390, y: 270, width: 80, height: 80))
        }
        if let cg32 = renderAppIcon(pixelSize: 64).cgImage {
            cg.draw(cg32, in: CGRect(x: 495, y: 294, width: 44, height: 44))
        }
        if let cg16 = renderAppIcon(pixelSize: 32).cgImage {
            cg.draw(cg16, in: CGRect(x: 565, y: 304, width: 24, height: 24))
        }

        let darkBar = CGRect(x: 390, y: 150, width: 520, height: 64)
        cg.saveGState()
        cg.addPath(continuousRoundedRectPath(darkBar, radius: 14))
        cg.setFillColor(srgb(30, 34, 46).cgColor)
        cg.fillPath()
        cg.restoreGState()

        for (idx, paused) in [false, true].enumerated() {
            if let mask36 = renderMenuBarIcon(pixelSize: 36, paused: paused).cgImage {
                let r36 = CGRect(x: 430 + CGFloat(idx) * 80, y: 164, width: 36, height: 36)
                cg.saveGState()
                cg.clip(to: r36, mask: mask36)
                cg.setFillColor(NSColor(calibratedWhite: 1.0, alpha: paused ? 0.65 : 1.0).cgColor)
                cg.fill(r36)
                cg.restoreGState()
            }
            if let mask144 = renderMenuBarIcon(pixelSize: 144, paused: paused).cgImage {
                let rZoom = CGRect(x: 650 + CGFloat(idx) * 110, y: 146, width: 72, height: 72)
                cg.saveGState()
                cg.clip(to: rZoom, mask: mask144)
                cg.setFillColor(NSColor.white.cgColor)
                cg.fill(rZoom)
                cg.restoreGState()
            }
        }

        let lightBar = CGRect(x: 390, y: 55, width: 520, height: 64)
        cg.saveGState()
        cg.addPath(continuousRoundedRectPath(lightBar, radius: 14))
        cg.setFillColor(srgb(236, 239, 246).cgColor)
        cg.fillPath()
        cg.restoreGState()

        for (idx, paused) in [false, true].enumerated() {
            if let mask36 = renderMenuBarIcon(pixelSize: 36, paused: paused).cgImage {
                let r36 = CGRect(x: 430 + CGFloat(idx) * 80, y: 69, width: 36, height: 36)
                cg.saveGState()
                cg.clip(to: r36, mask: mask36)
                cg.setFillColor(NSColor(calibratedWhite: 0.08, alpha: paused ? 0.55 : 0.92).cgColor)
                cg.fill(r36)
                cg.restoreGState()
            }
            if let mask144 = renderMenuBarIcon(pixelSize: 144, paused: paused).cgImage {
                let rZoom = CGRect(x: 650 + CGFloat(idx) * 110, y: 51, width: 72, height: 72)
                cg.saveGState()
                cg.clip(to: rZoom, mask: mask144)
                cg.setFillColor(srgb(20, 24, 32).cgColor)
                cg.fill(rZoom)
                cg.restoreGState()
            }
        }
    }
    try savePNG(preview, to: url)
}

// MARK: - Main

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let xcassets = root.appendingPathComponent("PestoClipboard/PestoClipboard/Assets.xcassets")
let appIconDir = xcassets.appendingPathComponent("AppIcon.appiconset")

for size in [16, 32, 64, 128, 256, 512, 1024] {
    try savePNG(renderAppIcon(pixelSize: size), to: appIconDir.appendingPathComponent("icon_\(size)x\(size).png"))
}

try savePNG(renderAppIcon(pixelSize: 512), to: root.appendingPathComponent("assets/app-icon.png"))
try savePNG(renderAppIcon(pixelSize: 1024), to: root.appendingPathComponent("assets/PastoIcon.png"))
try pastoIconSVG.write(to: root.appendingPathComponent("assets/PastoIcon.svg"), atomically: true, encoding: .utf8)

for (setName, paused) in [("MenuBarIcon", false), ("MenuBarIconPaused", true)] {
    let setDir = xcassets.appendingPathComponent("\(setName).imageset")
    try savePNG(renderMenuBarIcon(pixelSize: 18, paused: paused), to: setDir.appendingPathComponent("menubar_1x.png"))
    try savePNG(renderMenuBarIcon(pixelSize: 36, paused: paused), to: setDir.appendingPathComponent("menubar_2x.png"))

    let contentsJSON = """
    {
      "images" : [
        {
          "filename" : "menubar_1x.png",
          "idiom" : "mac",
          "scale" : "1x"
        },
        {
          "filename" : "menubar_2x.png",
          "idiom" : "mac",
          "scale" : "2x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      },
      "properties" : {
        "template-rendering-intent" : "template"
      }
    }
    """
    try contentsJSON.write(to: setDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

if CommandLine.arguments.count > 1 {
    try renderVerificationPreview(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}

print("✅ Generated Pasto AppIcon (16..1024), PastoIcon.svg, and MenuBarIcon (1x/2x template)")
