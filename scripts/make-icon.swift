#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Warm Parchment & Rust Click-Wheel macOS Icon Generator for "iPod Sync"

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

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func makeRoundedRectPath(rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Draws a filled triangle with gently rounded corners for tactile hardware glyphs.
func addRoundedTriangle(
    to ctx: CGContext,
    p1: CGPoint,
    p2: CGPoint,
    p3: CGPoint,
    cornerRadius: CGFloat
) {
    let path = CGMutablePath()
    let mid12 = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
    path.move(to: mid12)
    path.addArc(tangent1End: p2, tangent2End: p3, radius: cornerRadius)
    path.addArc(tangent1End: p3, tangent2End: p1, radius: cornerRadius)
    path.addArc(tangent1End: p1, tangent2End: p2, radius: cornerRadius)
    path.closeSubpath()
    ctx.addPath(path)
    ctx.fillPath()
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

    // Normalize coordinate space to 1024x1024 (origin bottom-left)
    let scale = size / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // 1. Apple macOS Squircle Canvas (824x824 centered inside 1024x1024)
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircleRadius: CGFloat = 186.0
    let squirclePath = makeRoundedRectPath(rect: squircleRect, radius: squircleRadius)

    // Soft macOS icon drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -16),
        blur: 32,
        color: CGColor(srgbRed: 0.14, green: 0.11, blue: 0.07, alpha: 0.30)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(color(0xF6F0DC))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip interior of squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Warm matte cream parchment surface (#F9F2DC -> #F1E9D0)
    let bgColors = [color(0xFAF4E2), color(0xF5EED6), color(0xEFE6C9)] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: squircleRect.maxY),
        end: CGPoint(x: 512, y: squircleRect.minY),
        options: []
    )

    // Subtle crisp outer rim highlight inside squircle
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(color(0xD6C9A3, alpha: 0.65))
    ctx.setLineWidth(4.0)
    ctx.strokePath()

    // Thin inset warm tan framing line (matching Dieter Rams / parchment reference)
    let insetRect = squircleRect.insetBy(dx: 34, dy: 34)
    let insetPath = makeRoundedRectPath(rect: insetRect, radius: squircleRadius - 32)
    ctx.addPath(insetPath)
    ctx.setStrokeColor(color(0xD6C9A3))
    ctx.setLineWidth(7.5)
    ctx.strokePath()

    // 2. Recessed Sand-Tan Click Wheel
    let center = CGPoint(x: 512, y: 512)
    let wheelRadius: CGFloat = 304.0
    let wheelRect = CGRect(
        x: center.x - wheelRadius,
        y: center.y - wheelRadius,
        width: wheelRadius * 2,
        height: wheelRadius * 2
    )

    // Subtle light bevel below recessed well
    let wellBevelRect = wheelRect.offsetBy(dx: 0, dy: -3)
    ctx.setStrokeColor(color(0xFFFDF5, alpha: 0.85))
    ctx.setLineWidth(6.0)
    ctx.strokeEllipse(in: wellBevelRect)

    // Fill click wheel with warm sand-tan (#E7DAB9 -> #DFCFA9)
    ctx.saveGState()
    ctx.addEllipse(in: wheelRect)
    ctx.clip()

    let wheelColors = [color(0xE8DCB9), color(0xE3D5AF), color(0xDCCA9F)] as CFArray
    let wheelGrad = CGGradient(colorsSpace: colorSpace, colors: wheelColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        wheelGrad,
        start: CGPoint(x: 512, y: wheelRect.maxY),
        end: CGPoint(x: 512, y: wheelRect.minY),
        options: []
    )

    // Subtle inner top recess shadow along the wheel edge
    ctx.setStrokeColor(color(0xB9A77F, alpha: 0.55))
    ctx.setLineWidth(10.0)
    ctx.strokeEllipse(in: wheelRect.offsetBy(dx: 0, dy: -3))
    ctx.restoreGState()

    // Crisp outer stroke on click wheel
    ctx.setStrokeColor(color(0xC6B792))
    ctx.setLineWidth(5.5)
    ctx.strokeEllipse(in: wheelRect)

    // 3. Minimalist Deep Espresso Ink (#2B251D) Cardinal Glyphs
    let ink = color(0x2B251D)
    ctx.setFillColor(ink)

    // Top: 3-bar menu glyph
    let menuCenterY = center.y + 215
    let menuBarW: CGFloat = 68
    let menuBarH: CGFloat = 10.5
    let menuStep: CGFloat = 21.5
    for offset in [-menuStep, 0, menuStep] {
        let r = CGRect(
            x: center.x - menuBarW / 2,
            y: menuCenterY + offset - menuBarH / 2,
            width: menuBarW,
            height: menuBarH
        )
        ctx.addPath(makeRoundedRectPath(rect: r, radius: menuBarH / 2))
        ctx.fillPath()
    }

    // Bottom: Play triangle + Pause bars
    let bottomY = center.y - 216
    addRoundedTriangle(
        to: ctx,
        p1: CGPoint(x: center.x - 41, y: bottomY + 23),
        p2: CGPoint(x: center.x - 41, y: bottomY - 23),
        p3: CGPoint(x: center.x - 2, y: bottomY),
        cornerRadius: 4.0
    )
    let pauseBarW: CGFloat = 11.0
    let pauseBarH: CGFloat = 42.0
    for bx in [center.x + 11.0, center.x + 30.0] {
        let pr = CGRect(x: bx, y: bottomY - pauseBarH / 2, width: pauseBarW, height: pauseBarH)
        ctx.addPath(makeRoundedRectPath(rect: pr, radius: 4.5))
        ctx.fillPath()
    }

    // Left: Previous (bar + 2 left-pointing triangles)
    let leftCenterX = center.x - 215
    let prevBarRect = CGRect(x: leftCenterX - 42, y: center.y - 21, width: 10.5, height: 42)
    ctx.addPath(makeRoundedRectPath(rect: prevBarRect, radius: 4.5))
    ctx.fillPath()
    addRoundedTriangle(
        to: ctx,
        p1: CGPoint(x: leftCenterX - 28, y: center.y),
        p2: CGPoint(x: leftCenterX + 8, y: center.y + 22),
        p3: CGPoint(x: leftCenterX + 8, y: center.y - 22),
        cornerRadius: 3.5
    )
    addRoundedTriangle(
        to: ctx,
        p1: CGPoint(x: leftCenterX + 7, y: center.y),
        p2: CGPoint(x: leftCenterX + 43, y: center.y + 22),
        p3: CGPoint(x: leftCenterX + 43, y: center.y - 22),
        cornerRadius: 3.5
    )

    // Right: Next (2 right-pointing triangles + bar)
    let rightCenterX = center.x + 215
    addRoundedTriangle(
        to: ctx,
        p1: CGPoint(x: rightCenterX - 43, y: center.y + 22),
        p2: CGPoint(x: rightCenterX - 43, y: center.y - 22),
        p3: CGPoint(x: rightCenterX - 7, y: center.y),
        cornerRadius: 3.5
    )
    addRoundedTriangle(
        to: ctx,
        p1: CGPoint(x: rightCenterX - 8, y: center.y + 22),
        p2: CGPoint(x: rightCenterX - 8, y: center.y - 22),
        p3: CGPoint(x: rightCenterX + 28, y: center.y),
        cornerRadius: 3.5
    )
    let nextBarRect = CGRect(x: rightCenterX + 31.5, y: center.y - 21, width: 10.5, height: 42)
    ctx.addPath(makeRoundedRectPath(rect: nextBarRect, radius: 4.5))
    ctx.fillPath()

    // 4. Tactile Burnt Rust-Amber Center Select Button (#9A4A1C)
    let btnRadius: CGFloat = 132.0
    let btnRect = CGRect(
        x: center.x - btnRadius,
        y: center.y - btnRadius,
        width: btnRadius * 2,
        height: btnRadius * 2
    )

    // Outer recessed collar around center button
    let collarRect = btnRect.insetBy(dx: -8, dy: -8)
    ctx.setFillColor(color(0xD3C49E))
    ctx.fillEllipse(in: collarRect)

    // Button drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -5),
        blur: 10,
        color: color(0x2B251D, alpha: 0.25)
    )
    ctx.setFillColor(color(0x9A4A1C))
    ctx.fillEllipse(in: btnRect)
    ctx.restoreGState()

    // Subtle matte domed gradient on rust button (#A65222 -> #8C3F15)
    ctx.saveGState()
    ctx.addEllipse(in: btnRect)
    ctx.clip()
    let rustColors = [color(0xA65222), color(0x9A4A1C), color(0x883D14)] as CFArray
    let rustGrad = CGGradient(colorsSpace: colorSpace, colors: rustColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        rustGrad,
        start: CGPoint(x: 512, y: btnRect.maxY),
        end: CGPoint(x: 512, y: btnRect.minY),
        options: []
    )
    // Soft upper highlight rim
    ctx.setStrokeColor(color(0xC97643, alpha: 0.45))
    ctx.setLineWidth(6.0)
    ctx.strokeEllipse(in: btnRect.insetBy(dx: 4, dy: 4).offsetBy(dx: 0, dy: -2))
    ctx.restoreGState()

    // Crisp deep rust rim
    ctx.setStrokeColor(color(0x6C2F0E))
    ctx.setLineWidth(5.5)
    ctx.strokeEllipse(in: btnRect)

    // 5. Warm Cream Circular Sync Arrow (#FDF9EC) Inside Center Button
    let arrowColor = color(0xF9F2DC)
    let arcRadius: CGFloat = 45.0
    let strokeW: CGFloat = 14.5

    // Note: CoreGraphics Y axis points UP, so angles go counter-clockwise from +X (0 deg).
    // Clockwise sweep from 42° (top-right) all the way around to -12° (right-slightly-below):
    let startAngle = CGFloat(42.0 * .pi / 180.0)
    let endAngle = CGFloat(-10.0 * .pi / 180.0)

    ctx.saveGState()
    ctx.setStrokeColor(arrowColor)
    ctx.setLineWidth(strokeW)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Draw open circular arc clockwise (true in CG means visually counter-clockwise when y-up? No: in CG default coords (y-up), clockwise: true goes clockwise visually!)
    ctx.addArc(
        center: center,
        radius: arcRadius,
        startAngle: endAngle,
        endAngle: startAngle,
        clockwise: true
    )
    ctx.strokePath()

    // Arrowhead at the clockwise end (top-right at startAngle = 42°)
    let tip = CGPoint(
        x: center.x + arcRadius * cos(startAngle),
        y: center.y + arcRadius * sin(startAngle)
    )
    // Tangent direction going clockwise at startAngle is (sin(a), -cos(a))
    // Arrow wings extend back-left and straight-up from the tip
    let wingLen: CGFloat = 23.0
    let wing1 = CGPoint(x: tip.x - wingLen * 0.96, y: tip.y + wingLen * 0.05)
    let wing2 = CGPoint(x: tip.x + wingLen * 0.06, y: tip.y + wingLen * 0.96)

    ctx.move(to: wing1)
    ctx.addLine(to: tip)
    ctx.addLine(to: wing2)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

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
