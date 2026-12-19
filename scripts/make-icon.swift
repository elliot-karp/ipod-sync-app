#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Boutique macOS Icon Generator for "iPod Sync"

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let projectRoot: URL = {
    if FileManager.default.fileExists(atPath: "Package.swift") {
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }
    return scriptURL.deletingLastPathComponent().deletingLastPathComponent()
}()

let resourcesDir = projectRoot.appendingPathComponent("Resources", isDirectory: true)
let outputICNSURL = resourcesDir.appendingPathComponent("AppIcon.icns", isDirectory: false)
let tempIconsetDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("IPodSync-\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: tempIconsetDir, withIntermediateDirectories: true)
defer {
    try? FileManager.default.removeItem(at: tempIconsetDir)
}

func makeRoundedRectPath(rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func renderIconImage(pixelSize: Int) -> CGImage {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: pixelSize * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Unable to create CGContext for size \(pixelSize)")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Normalize coordinate space to 1024x1024 with origin at bottom-left
    let scale = size / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // 1. Apple macOS Big Sur / Sonoma Squircle Canvas (824x824 centered inside 1024x1024)
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircleRadius: CGFloat = 185.0
    let squirclePath = makeRoundedRectPath(rect: squircleRect, radius: squircleRadius)

    // Drop shadow behind squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 36,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.48)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for interior artwork
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Dark obsidian vertical gradient background
    let bgColors = [
        CGColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0),
        CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1.0),
        CGColor(srgbRed: 0.03, green: 0.035, blue: 0.05, alpha: 1.0)
    ] as CFArray
    let bgLocations: [CGFloat] = [0.0, 0.55, 1.0]
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: bgLocations)!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )

    // Ambient emerald halo behind the iPod
    let glowColors = [
        CGColor(srgbRed: 0.12, green: 0.84, blue: 0.38, alpha: 0.28),
        CGColor(srgbRed: 0.08, green: 0.55, blue: 0.30, alpha: 0.08),
        CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
    ] as CFArray
    let glowLocations: [CGFloat] = [0.0, 0.5, 1.0]
    let glowGradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: glowLocations)!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: 512, y: 585),
        startRadius: 20,
        endCenter: CGPoint(x: 512, y: 560),
        endRadius: 390,
        options: []
    )

    // 2. 4th Gen Click-Wheel iPod Body (Centered Classic Proportions)
    let ipodWidth: CGFloat = 376
    let ipodHeight: CGFloat = 604
    let ipodRect = CGRect(
        x: (1024 - ipodWidth) / 2.0,
        y: (1024 - ipodHeight) / 2.0,
        width: ipodWidth,
        height: ipodHeight
    )
    let ipodCorner: CGFloat = 54.0
    let ipodPath = makeRoundedRectPath(rect: ipodRect, radius: ipodCorner)

    // iPod drop shadow onto obsidian surface
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -22),
        blur: 44,
        color: CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.72)
    )
    ctx.addPath(ipodPath)
    ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Stainless outer chrome chamfer rim
    let rimRect = ipodRect.insetBy(dx: -3.0, dy: -3.0)
    let rimPath = makeRoundedRectPath(rect: rimRect, radius: ipodCorner + 3.0)
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.clip()
    let chromeColors = [
        CGColor(srgbRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.95),
        CGColor(srgbRed: 0.58, green: 0.62, blue: 0.68, alpha: 0.95),
        CGColor(srgbRed: 0.84, green: 0.87, blue: 0.91, alpha: 0.95)
    ] as CFArray
    let chromeGrad = CGGradient(colorsSpace: colorSpace, colors: chromeColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        chromeGrad,
        start: CGPoint(x: rimRect.minX, y: rimRect.maxY),
        end: CGPoint(x: rimRect.maxX, y: rimRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Polycarbonate pearl-white 4th Gen faceplate
    ctx.saveGState()
    ctx.addPath(ipodPath)
    ctx.clip()
    let bodyColors = [
        CGColor(srgbRed: 0.99, green: 0.995, blue: 1.0, alpha: 1.0),
        CGColor(srgbRed: 0.93, green: 0.945, blue: 0.965, alpha: 1.0),
        CGColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1.0)
    ] as CFArray
    let bodyGrad = CGGradient(colorsSpace: colorSpace, colors: bodyColors, locations: [0.0, 0.65, 1.0])!
    ctx.drawLinearGradient(
        bodyGrad,
        start: CGPoint(x: 512, y: ipodRect.maxY),
        end: CGPoint(x: 512, y: ipodRect.minY),
        options: []
    )
    ctx.restoreGState()

    // 3. Backlit 4th Gen Screen With Glowing Emerald Waveform
    let screenWidth: CGFloat = 286
    let screenHeight: CGFloat = 212
    let screenRect = CGRect(
        x: (1024 - screenWidth) / 2.0,
        y: ipodRect.maxY - 48 - screenHeight,
        width: screenWidth,
        height: screenHeight
    )
    let screenCorner: CGFloat = 18.0
    let screenPath = makeRoundedRectPath(rect: screenRect, radius: screenCorner)

    // Deep obsidian/emerald LCD cavity
    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()

    let screenColors = [
        CGColor(srgbRed: 0.05, green: 0.14, blue: 0.11, alpha: 1.0),
        CGColor(srgbRed: 0.03, green: 0.08, blue: 0.07, alpha: 1.0),
        CGColor(srgbRed: 0.02, green: 0.05, blue: 0.05, alpha: 1.0)
    ] as CFArray
    let screenGrad = CGGradient(colorsSpace: colorSpace, colors: screenColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawLinearGradient(
        screenGrad,
        start: CGPoint(x: 512, y: screenRect.maxY),
        end: CGPoint(x: 512, y: screenRect.minY),
        options: []
    )

    // Subtle backlit radial emerald glow inside LCD
    let lcdGlowColors = [
        CGColor(srgbRed: 0.12, green: 0.85, blue: 0.42, alpha: 0.34),
        CGColor(srgbRed: 0.12, green: 0.85, blue: 0.42, alpha: 0.0)
    ] as CFArray
    let lcdGlow = CGGradient(colorsSpace: colorSpace, colors: lcdGlowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        lcdGlow,
        startCenter: CGPoint(x: screenRect.midX, y: screenRect.midY - 8),
        startRadius: 8,
        endCenter: CGPoint(x: screenRect.midX, y: screenRect.midY - 8),
        endRadius: 155,
        options: []
    )

    // Classic 4th Gen top title bar divider + tiny battery icon
    let headerY = screenRect.maxY - 34
    ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.90, blue: 0.52, alpha: 0.32))
    ctx.setLineWidth(2.0)
    ctx.move(to: CGPoint(x: screenRect.minX + 16, y: headerY))
    ctx.addLine(to: CGPoint(x: screenRect.maxX - 16, y: headerY))
    ctx.strokePath()

    // Tiny status pill ("Now Playing" bar) & battery indicator on top bar
    let titlePill = CGRect(x: screenRect.minX + 20, y: headerY + 11, width: 88, height: 8)
    ctx.addPath(makeRoundedRectPath(rect: titlePill, radius: 4))
    ctx.setFillColor(CGColor(srgbRed: 0.45, green: 0.96, blue: 0.64, alpha: 0.72))
    ctx.fillPath()

    let battRect = CGRect(x: screenRect.maxX - 44, y: headerY + 9, width: 22, height: 12)
    ctx.addPath(makeRoundedRectPath(rect: battRect, radius: 3))
    ctx.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.96, blue: 0.64, alpha: 0.8))
    ctx.setLineWidth(2.0)
    ctx.strokePath()
    ctx.fill(CGRect(x: battRect.minX + 3, y: battRect.minY + 3, width: 13, height: 6))

    // Glowing Emerald Audio Waveform Bars inside screen
    let barHeights: [CGFloat] = [26, 48, 78, 108, 66, 120, 88, 52, 96, 64, 34]
    let barWidth: CGFloat = 11.0
    let barSpacing: CGFloat = 9.5
    let totalBarsWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
    let startX = screenRect.midX - totalBarsWidth / 2.0
    let waveCenterY = screenRect.minY + (headerY - screenRect.minY) / 2.0

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 14,
        color: CGColor(srgbRed: 0.12, green: 0.92, blue: 0.44, alpha: 0.85)
    )
    for (idx, h) in barHeights.enumerated() {
        let bx = startX + CGFloat(idx) * (barWidth + barSpacing)
        let barRect = CGRect(
            x: bx,
            y: waveCenterY - h / 2.0,
            width: barWidth,
            height: h
        )
        ctx.addPath(makeRoundedRectPath(rect: barRect, radius: barWidth / 2.0))
        ctx.setFillColor(CGColor(srgbRed: 0.22, green: 0.95, blue: 0.49, alpha: 0.96))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Subtle glass reflection across top half of LCD
    let glossPath = CGMutablePath()
    glossPath.move(to: CGPoint(x: screenRect.minX, y: screenRect.maxY))
    glossPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.maxY))
    glossPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.midY + 22))
    glossPath.addLine(to: CGPoint(x: screenRect.minX, y: screenRect.midY - 12))
    glossPath.closeSubpath()
    ctx.addPath(glossPath)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.055))
    ctx.fillPath()

    ctx.restoreGState() // end screen clip

    // Screen inner bezel stroke
    ctx.addPath(screenPath)
    ctx.setStrokeColor(CGColor(srgbRed: 0.18, green: 0.22, blue: 0.26, alpha: 0.85))
    ctx.setLineWidth(3.0)
    ctx.strokePath()

    // 4. Classic 4th Gen Grey Click Wheel + Pearl Center Select Button
    let wheelCenter = CGPoint(x: 512, y: ipodRect.minY + 174)
    let wheelOuterRadius: CGFloat = 122.0
    let wheelInnerRadius: CGFloat = 46.0

    let wheelRect = CGRect(
        x: wheelCenter.x - wheelOuterRadius,
        y: wheelCenter.y - wheelOuterRadius,
        width: wheelOuterRadius * 2,
        height: wheelOuterRadius * 2
    )

    ctx.saveGState()
    ctx.addEllipse(in: wheelRect)
    ctx.clip()
    let wheelColors = [
        CGColor(srgbRed: 0.80, green: 0.82, blue: 0.85, alpha: 1.0),
        CGColor(srgbRed: 0.73, green: 0.75, blue: 0.79, alpha: 1.0)
    ] as CFArray
    let wheelGrad = CGGradient(colorsSpace: colorSpace, colors: wheelColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        wheelGrad,
        start: CGPoint(x: wheelCenter.x, y: wheelRect.maxY),
        end: CGPoint(x: wheelCenter.x, y: wheelRect.minY),
        options: []
    )
    ctx.restoreGState()

    ctx.strokeEllipse(in: wheelRect)
    ctx.setStrokeColor(CGColor(srgbRed: 0.62, green: 0.65, blue: 0.69, alpha: 0.9))
    ctx.setLineWidth(2.0)
    ctx.strokeEllipse(in: wheelRect)

    // Minimalist Click Wheel cardinal glyphs (MENUbar / Prev / Next / Play-Pause)
    ctx.setFillColor(CGColor(srgbRed: 0.98, green: 0.99, blue: 1.0, alpha: 0.92))
    // Top MENU pill
    let menuGlyphRect = CGRect(x: wheelCenter.x - 22, y: wheelCenter.y + 82, width: 44, height: 7)
    ctx.addPath(makeRoundedRectPath(rect: menuGlyphRect, radius: 3.5))
    ctx.fillPath()

    // Bottom Play/Pause triangle + bars
    let playY = wheelCenter.y - 87
    let playTri = CGMutablePath()
    playTri.move(to: CGPoint(x: wheelCenter.x - 14, y: playY + 8))
    playTri.addLine(to: CGPoint(x: wheelCenter.x - 14, y: playY - 8))
    playTri.addLine(to: CGPoint(x: wheelCenter.x - 1, y: playY))
    playTri.closeSubpath()
    ctx.addPath(playTri)
    ctx.fillPath()
    ctx.fill(CGRect(x: wheelCenter.x + 4, y: playY - 7, width: 3.5, height: 14))
    ctx.fill(CGRect(x: wheelCenter.x + 10.5, y: playY - 7, width: 3.5, height: 14))

    // Left Prev & Right Next triangles
    let rightX = wheelCenter.x + 86
    let rightTri = CGMutablePath()
    rightTri.move(to: CGPoint(x: rightX - 9, y: wheelCenter.y + 7))
    rightTri.addLine(to: CGPoint(x: rightX - 9, y: wheelCenter.y - 7))
    rightTri.addLine(to: CGPoint(x: rightX + 3, y: wheelCenter.y))
    rightTri.closeSubpath()
    ctx.addPath(rightTri)
    ctx.fillPath()
    ctx.fill(CGRect(x: rightX + 5, y: wheelCenter.y - 7, width: 3, height: 14))

    let leftX = wheelCenter.x - 86
    let leftTri = CGMutablePath()
    leftTri.move(to: CGPoint(x: leftX + 9, y: wheelCenter.y + 7))
    leftTri.addLine(to: CGPoint(x: leftX + 9, y: wheelCenter.y - 7))
    leftTri.addLine(to: CGPoint(x: leftX - 3, y: wheelCenter.y))
    leftTri.closeSubpath()
    ctx.addPath(leftTri)
    ctx.fillPath()
    ctx.fill(CGRect(x: leftX - 8, y: wheelCenter.y - 7, width: 3, height: 14))

    // Center Select Button
    let centerRect = CGRect(
        x: wheelCenter.x - wheelInnerRadius,
        y: wheelCenter.y - wheelInnerRadius,
        width: wheelInnerRadius * 2,
        height: wheelInnerRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: centerRect)
    ctx.clip()
    let btnColors = [
        CGColor(srgbRed: 0.98, green: 0.99, blue: 1.0, alpha: 1.0),
        CGColor(srgbRed: 0.89, green: 0.91, blue: 0.94, alpha: 1.0)
    ] as CFArray
    let btnGrad = CGGradient(colorsSpace: colorSpace, colors: btnColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        btnGrad,
        start: CGPoint(x: wheelCenter.x, y: centerRect.maxY),
        end: CGPoint(x: wheelCenter.x, y: centerRect.minY),
        options: []
    )
    ctx.restoreGState()

    ctx.setStrokeColor(CGColor(srgbRed: 0.62, green: 0.65, blue: 0.70, alpha: 0.95))
    ctx.setLineWidth(2.0)
    ctx.strokeEllipse(in: centerRect)

    ctx.restoreGState() // end squircle clip

    // Subtle specular outer border on the dark obsidian squircle
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.14))
    ctx.setLineWidth(2.5)
    ctx.strokePath()

    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to write PNG \(url.lastPathComponent)"])
    }
}

let iconSpecs: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

var cachedByPixels: [Int: CGImage] = [:]
for spec in iconSpecs {
    let image: CGImage
    if let existing = cachedByPixels[spec.pixels] {
        image = existing
    } else {
        let rendered = renderIconImage(pixelSize: spec.pixels)
        cachedByPixels[spec.pixels] = rendered
        image = rendered
    }
    try savePNG(image, to: tempIconsetDir.appendingPathComponent(spec.filename))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", tempIconsetDir.path, "-o", outputICNSURL.path]
try iconutil.run()
iconutil.waitUntilExit()

guard iconutil.terminationStatus == 0 else {
    fputs("error: iconutil exited with status \(iconutil.terminationStatus)\n", stderr)
    exit(iconutil.terminationStatus)
}

print("Generated \(outputICNSURL.path)")
