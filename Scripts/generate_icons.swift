#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO

// MARK: - BiliMac Pink Adaptive Bilibili-Style App Icon Generator (1024x1024)
// Generates Light & Dark macOS HIG squircle app icons inspired by Bilibili's iconic
// pink "小电视" (Little TV) emblem:
//   - Light Mode: Vibrant Bilibili Sakura Pink (#FB7299) gradient squircle + pure white 小电视
//   - Dark Mode:  Deep obsidian dark-glass squircle + luminous sakura pink gradient 小电视

enum IconAppearance {
    case light
    case dark
}

/// Creates a crisp macOS HIG rounded-square squircle path matching Safari/Music/Finder proportions.
func makeSquirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
}

/// Draws the iconic Bilibili "小电视" (Little TV) emblem centered in the squircle.
func drawBilibiliTVGlyph(in ctx: CGContext, sqRect: CGRect, appearance: IconAppearance) {
    let w = sqRect.width
    let cx = sqRect.midX
    let cy = sqRect.midY

    // TV proportions calibrated to the official Bilibili 小电视 silhouette
    let tvW = w * 0.615
    let tvH = w * 0.455
    let strokeW = w * 0.068
    let tvX = cx - tvW * 0.5
    let tvY = cy - tvH * 0.56
    let tvRect = CGRect(x: tvX, y: tvY, width: tvW, height: tvH)
    let tvCorner = w * 0.118

    // Symmetrical angled antennas
    let antStroke = w * 0.058
    let antBaseY = tvRect.maxY + strokeW * 0.14
    let antTopY = tvRect.maxY + w * 0.148
    let antBaseOffsetX = tvW * 0.135
    let antTopOffsetX = tvW * 0.325

    // Two tiny cute stubby feet at bottom-left and bottom-right of TV
    let footW = w * 0.068
    let footH = w * 0.054
    let footY = tvRect.minY - strokeW * 0.48 - footH * 0.42
    let footOffsetX = tvW * 0.255

    // Soft tactile drop shadow / glow behind the entire TV glyph
    ctx.saveGState()
    switch appearance {
    case .light:
        ctx.setShadow(
            offset: CGSize(width: 0, height: -w * 0.016),
            blur: w * 0.036,
            color: NSColor(srgbRed: 0.68, green: 0.14, blue: 0.34, alpha: 0.28).cgColor
        )
    case .dark:
        ctx.setShadow(
            offset: CGSize(width: 0, height: -w * 0.010),
            blur: w * 0.048,
            color: NSColor(srgbRed: 0.99, green: 0.44, blue: 0.60, alpha: 0.38).cgColor
        )
    }

    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    // 1. Paint solid white alpha mask for all TV components
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // 1a. Rounded TV frame
    let framePath = CGPath(roundedRect: tvRect, cornerWidth: tvCorner, cornerHeight: tvCorner, transform: nil)
    ctx.setLineWidth(strokeW)
    ctx.addPath(framePath)
    ctx.strokePath()

    // 1b. Two cute angled antennas
    ctx.setLineWidth(antStroke)
    ctx.move(to: CGPoint(x: cx - antTopOffsetX, y: antTopY))
    ctx.addLine(to: CGPoint(x: cx - antBaseOffsetX, y: antBaseY))
    ctx.strokePath()

    ctx.move(to: CGPoint(x: cx + antTopOffsetX, y: antTopY))
    ctx.addLine(to: CGPoint(x: cx + antBaseOffsetX, y: antBaseY))
    ctx.strokePath()

    // 1c. Two tiny rounded feet
    let leftFoot = CGRect(x: cx - footOffsetX - footW * 0.5, y: footY, width: footW, height: footH)
    let rightFoot = CGRect(x: cx + footOffsetX - footW * 0.5, y: footY, width: footW, height: footH)
    ctx.addPath(CGPath(roundedRect: leftFoot, cornerWidth: footW * 0.45, cornerHeight: footH * 0.45, transform: nil))
    ctx.addPath(CGPath(roundedRect: rightFoot, cornerWidth: footW * 0.45, cornerHeight: footH * 0.45, transform: nil))
    ctx.fillPath()

    // 1d. Classic Bilibili slanted cute eyes inside the screen (/ and \)
    let eyeCenterY = tvRect.midY + tvH * 0.055
    let eyeOffsetX = tvW * 0.205
    let eyeLen = tvW * 0.135
    let eyeThickness = w * 0.054
    let eyeAngle: CGFloat = 0.24 // ~14° playful tilt

    // Left eye (angled slightly up-right / classic Bilibili look)
    ctx.saveGState()
    ctx.translateBy(x: cx - eyeOffsetX, y: eyeCenterY)
    ctx.rotate(by: eyeAngle)
    let eyeRectL = CGRect(x: -eyeLen * 0.5, y: -eyeThickness * 0.5, width: eyeLen, height: eyeThickness)
    ctx.addPath(CGPath(roundedRect: eyeRectL, cornerWidth: eyeThickness * 0.5, cornerHeight: eyeThickness * 0.5, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Right eye (mirrored tilt)
    ctx.saveGState()
    ctx.translateBy(x: cx + eyeOffsetX, y: eyeCenterY)
    ctx.rotate(by: -eyeAngle)
    let eyeRectR = CGRect(x: -eyeLen * 0.5, y: -eyeThickness * 0.5, width: eyeLen, height: eyeThickness)
    ctx.addPath(CGPath(roundedRect: eyeRectR, cornerWidth: eyeThickness * 0.5, cornerHeight: eyeThickness * 0.5, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // 1e. Cute Bilibili cat-mouth smile (ω) centered below the eyes
    let mouthY = tvRect.midY - tvH * 0.145
    let mouthHalfW = tvW * 0.092
    let mouthDip = tvH * 0.088
    let mouthStroke = w * 0.032

    let mouthPath = CGMutablePath()
    mouthPath.move(to: CGPoint(x: cx - mouthHalfW, y: mouthY + mouthDip * 0.28))
    mouthPath.addQuadCurve(
        to: CGPoint(x: cx, y: mouthY + mouthDip * 0.35),
        control: CGPoint(x: cx - mouthHalfW * 0.50, y: mouthY - mouthDip * 0.72)
    )
    mouthPath.addQuadCurve(
        to: CGPoint(x: cx + mouthHalfW, y: mouthY + mouthDip * 0.28),
        control: CGPoint(x: cx + mouthHalfW * 0.50, y: mouthY - mouthDip * 0.72)
    )

    ctx.setLineWidth(mouthStroke)
    ctx.addPath(mouthPath)
    ctx.strokePath()

    // 2. Fill the entire TV glyph mask with its appearance-specific gradient
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    ctx.saveGState()
    ctx.setBlendMode(.sourceIn)

    let glyphColors: [CGColor]
    switch appearance {
    case .light:
        glyphColors = [
            NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0).cgColor,
            NSColor(srgbRed: 1.00, green: 0.97, blue: 0.985, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.99, green: 0.93, blue: 0.96, alpha: 1.0).cgColor,
        ]
    case .dark:
        glyphColors = [
            NSColor(srgbRed: 1.00, green: 0.60, blue: 0.73, alpha: 1.0).cgColor, // #FF99BA
            NSColor(srgbRed: 0.984, green: 0.447, blue: 0.600, alpha: 1.0).cgColor, // #FB7299
            NSColor(srgbRed: 0.910, green: 0.305, blue: 0.495, alpha: 1.0).cgColor, // #E84E7E
        ]
    }

    if let grad = CGGradient(colorsSpace: colorSpace, colors: glyphColors as CFArray, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cx, y: antTopY + antStroke * 0.5),
            end: CGPoint(x: cx, y: footY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func renderIcon(appearance: IconAppearance, size: Int = 1024) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let s = CGFloat(size)
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Apple macOS HIG Icon Grid: 824x824 squircle centered in 1024x1024 (margin ~9.76%)
    let margin = s * 0.09765625
    let sqSize = s - margin * 2
    let sqRect = CGRect(x: margin, y: margin, width: sqSize, height: sqSize)
    let cornerRadius = sqSize * 0.2237
    let squircle = makeSquirclePath(in: sqRect, cornerRadius: cornerRadius)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // 1. Subtle macOS Dock drop shadow beneath the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.038,
        color: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: appearance == .light ? 0.26 : 0.42).cgColor
    )
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped squircle background fill + specular glass sheen + inner border
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors: [CGColor]
    switch appearance {
    case .light:
        bgColors = [
            NSColor(srgbRed: 1.000, green: 0.545, blue: 0.686, alpha: 1.0).cgColor, // #FF8BAF (top)
            NSColor(srgbRed: 0.984, green: 0.447, blue: 0.600, alpha: 1.0).cgColor, // #FB7299 (Bilibili Pink)
            NSColor(srgbRed: 0.898, green: 0.322, blue: 0.502, alpha: 1.0).cgColor, // #E55280 (bottom)
        ]
    case .dark:
        bgColors = [
            NSColor(srgbRed: 0.180, green: 0.168, blue: 0.196, alpha: 1.0).cgColor, // #2E2B32 (top)
            NSColor(srgbRed: 0.118, green: 0.110, blue: 0.130, alpha: 1.0).cgColor, // #1E1C21 (mid)
            NSColor(srgbRed: 0.082, green: 0.078, blue: 0.094, alpha: 1.0).cgColor, // #151418 (bottom)
        ]
    }

    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: sqRect.midX, y: sqRect.maxY),
            end: CGPoint(x: sqRect.midX, y: sqRect.minY),
            options: []
        )
    }

    // Subtle radial bloom behind the emblem for richness
    let bloomColors: [CGColor]
    switch appearance {
    case .light:
        bloomColors = [
            NSColor(srgbRed: 1.0, green: 0.80, blue: 0.87, alpha: 0.30).cgColor,
            NSColor(srgbRed: 1.0, green: 0.55, blue: 0.70, alpha: 0.0).cgColor,
        ]
    case .dark:
        bloomColors = [
            NSColor(srgbRed: 0.984, green: 0.447, blue: 0.600, alpha: 0.22).cgColor,
            NSColor(srgbRed: 0.984, green: 0.447, blue: 0.600, alpha: 0.0).cgColor,
        ]
    }
    if let bloom = CGGradient(colorsSpace: colorSpace, colors: bloomColors as CFArray, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            bloom,
            startCenter: CGPoint(x: sqRect.midX, y: sqRect.midY + sqSize * 0.04),
            startRadius: 0,
            endCenter: CGPoint(x: sqRect.midX, y: sqRect.midY),
            endRadius: sqSize * 0.58,
            options: [.drawsAfterEndLocation]
        )
    }

    // Delicate top Liquid Glass sheen
    let sheenColors = [
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: appearance == .light ? 0.22 : 0.08).cgColor,
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0).cgColor,
    ] as CFArray
    if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            sheen,
            start: CGPoint(x: sqRect.midX, y: sqRect.maxY),
            end: CGPoint(x: sqRect.midX, y: sqRect.midY + sqSize * 0.12),
            options: []
        )
    }

    // 3. Draw the Bilibili 小电视 emblem
    drawBilibiliTVGlyph(in: ctx, sqRect: sqRect, appearance: appearance)

    // 4. Crisp inner glass rim border
    ctx.addPath(squircle)
    ctx.setLineWidth(max(1.5, s * 0.005))
    ctx.setStrokeColor(
        NSColor(
            srgbRed: 1,
            green: 1,
            blue: 1,
            alpha: appearance == .light ? 0.26 : 0.14
        ).cgColor
    )
    ctx.strokePath()

    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

/// Renders a clean side-by-side preview sheet showing Light & Dark icons on matching backgrounds.
func renderPreviewSheet(lightPNG: Data, darkPNG: Data) -> Data? {
    let width = 1440
    let height = 820
    guard let lightImg = NSImage(data: lightPNG),
          let darkImg = NSImage(data: darkPNG),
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
          ) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let w = CGFloat(width)
    let h = CGFloat(height)
    let halfW = w * 0.5
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // Left half: Light macOS desktop backdrop
    if let lightBg = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(srgbRed: 0.965, green: 0.968, blue: 0.978, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.915, green: 0.922, blue: 0.942, alpha: 1.0).cgColor,
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: halfW, height: h))
        ctx.drawLinearGradient(lightBg, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        ctx.restoreGState()
    }

    // Right half: Dark macOS desktop backdrop
    if let darkBg = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(srgbRed: 0.135, green: 0.138, blue: 0.155, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.085, green: 0.088, blue: 0.102, alpha: 1.0).cgColor,
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: halfW, y: 0, width: halfW, height: h))
        ctx.drawLinearGradient(darkBg, start: CGPoint(x: halfW, y: h), end: CGPoint(x: halfW, y: 0), options: [])
        ctx.restoreGState()
    }

    // Center divider
    ctx.setFillColor(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.55, alpha: 0.25).cgColor)
    ctx.fill(CGRect(x: halfW - 1, y: 0, width: 2, height: h))

    // Large icons (440x440)
    let largeSize: CGFloat = 440
    let largeY: CGFloat = 250
    lightImg.draw(in: CGRect(x: halfW * 0.5 - largeSize * 0.5, y: largeY, width: largeSize, height: largeSize))
    darkImg.draw(in: CGRect(x: halfW + halfW * 0.5 - largeSize * 0.5, y: largeY, width: largeSize, height: largeSize))

    // Small Dock-size icons (96x96) below for real-scale legibility check
    let dockSize: CGFloat = 96
    let dockY: CGFloat = 110
    lightImg.draw(in: CGRect(x: halfW * 0.5 - dockSize * 0.5, y: dockY, width: dockSize, height: dockSize))
    darkImg.draw(in: CGRect(x: halfW + halfW * 0.5 - dockSize * 0.5, y: dockY, width: dockSize, height: dockSize))

    // Labels
    let titleFont = NSFont.systemFont(ofSize: 28, weight: .semibold)
    let subFont = NSFont.systemFont(ofSize: 16, weight: .regular)
    let para = NSMutableParagraphStyle()
    para.alignment = .center

    let lightTitleAttr: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: NSColor(srgbRed: 0.15, green: 0.16, blue: 0.20, alpha: 1.0),
        .paragraphStyle: para,
    ]
    let lightSubAttr: [NSAttributedString.Key: Any] = [
        .font: subFont,
        .foregroundColor: NSColor(srgbRed: 0.40, green: 0.42, blue: 0.48, alpha: 1.0),
        .paragraphStyle: para,
    ]
    let darkTitleAttr: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1.0),
        .paragraphStyle: para,
    ]
    let darkSubAttr: [NSAttributedString.Key: Any] = [
        .font: subFont,
        .foregroundColor: NSColor(srgbRed: 0.65, green: 0.67, blue: 0.72, alpha: 1.0),
        .paragraphStyle: para,
    ]

    NSString(string: "浅色模式 · Light").draw(in: CGRect(x: 0, y: 725, width: halfW, height: 42), withAttributes: lightTitleAttr)
    NSString(string: "樱花粉底色 + 纯白小电视").draw(in: CGRect(x: 0, y: 695, width: halfW, height: 26), withAttributes: lightSubAttr)
    NSString(string: "Dock 实际尺寸预览").draw(in: CGRect(x: 0, y: 65, width: halfW, height: 26), withAttributes: lightSubAttr)

    NSString(string: "深色模式 · Dark").draw(in: CGRect(x: halfW, y: 725, width: halfW, height: 42), withAttributes: darkTitleAttr)
    NSString(string: "深色玻璃底色 + 樱花粉发光小电视").draw(in: CGRect(x: halfW, y: 695, width: halfW, height: 26), withAttributes: darkSubAttr)
    NSString(string: "Dock 实际尺寸预览").draw(in: CGRect(x: halfW, y: 65, width: halfW, height: 26), withAttributes: darkSubAttr)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func writeIconsetAndICNS(appearance: IconAppearance, iconsetURL: URL, icnsURL: URL) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: iconsetURL.path) {
        try fm.removeItem(at: iconsetURL)
    }
    try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

    let specs: [(name: String, px: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    var cache: [Int: Data] = [:]
    for spec in specs {
        let png: Data
        if let cached = cache[spec.px] {
            png = cached
        } else {
            guard let fresh = renderIcon(appearance: appearance, size: spec.px) else {
                throw NSError(domain: "BiliMacIconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render \(spec.px)px icon"])
            }
            cache[spec.px] = fresh
            png = fresh
        }
        try png.write(to: iconsetURL.appendingPathComponent(spec.name))
    }

    // Encode official Apple ICNS (with TOC header + standard & Retina slots) via Apple ImageIO
    let icnsSizes = [16, 32, 64, 128, 256, 512, 1024]
    guard let dest = CGImageDestinationCreateWithURL(icnsURL as CFURL, "com.apple.icns" as CFString, icnsSizes.count, nil) else {
        throw NSError(domain: "BiliMacIconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create ImageIO ICNS destination"])
    }
    for px in icnsSizes {
        if let data = cache[px],
           let src = CGImageSourceCreateWithData(data as CFData, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            CGImageDestinationAddImage(dest, cg, nil)
        }
    }
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "BiliMacIconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize ImageIO ICNS"])
    }
}

let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "."
let outURL = URL(fileURLWithPath: outDir, isDirectory: true)
try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

guard let lightData = renderIcon(appearance: .light, size: 1024),
      let darkData = renderIcon(appearance: .dark, size: 1024),
      let previewData = renderPreviewSheet(lightPNG: lightData, darkPNG: darkData) else {
    fputs("Failed to render BiliMac icons\n", stderr)
    exit(1)
}

try lightData.write(to: outURL.appendingPathComponent("AppIcon-Light.png"))
try darkData.write(to: outURL.appendingPathComponent("AppIcon-Dark.png"))
try previewData.write(to: outURL.appendingPathComponent("AppIcon-Preview.png"))
try writeIconsetAndICNS(
    appearance: .light,
    iconsetURL: outURL.appendingPathComponent("AppIcon.iconset", isDirectory: true),
    icnsURL: outURL.appendingPathComponent("AppIcon.icns")
)
try writeIconsetAndICNS(
    appearance: .dark,
    iconsetURL: outURL.appendingPathComponent("AppIcon-Dark.iconset", isDirectory: true),
    icnsURL: outURL.appendingPathComponent("AppIcon-Dark.icns")
)
fputs("Generated standard .iconset + Apple ImageIO ICNS in \(outURL.path)\n", stdout)
