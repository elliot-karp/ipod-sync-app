#!/usr/bin/env swift
import AppKit
import Foundation

let args = CommandLine.arguments
let outputPath: String = {
    if args.count > 1 { return args[1] }
    return "Resources/How to Open First Time.png"
}()

// Render at 2x Retina (1440 x 920 px -> crisp 720 x 460 pt card)
let scale: CGFloat = 2.0
let W: CGFloat = 760 * scale
let H: CGFloat = 520 * scale

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(W),
    pixelsHigh: Int(H),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = ctx
let cg = ctx.cgContext
cg.scaleBy(x: scale, y: scale)

func hex(_ v: UInt32, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((v >> 16) & 0xFF) / 255.0,
        green: CGFloat((v >> 8) & 0xFF) / 255.0,
        blue: CGFloat(v & 0xFF) / 255.0,
        alpha: a
    )
}

func fillRound(_ rect: NSRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1.0) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}

func drawText(_ text: String, at point: NSPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, maxWidth: CGFloat? = nil, align: NSTextAlignment = .left) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    para.lineSpacing = 2.5
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    if let maxWidth {
        let bounds = str.boundingRect(with: NSSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let rect = NSRect(x: point.x, y: point.y - bounds.height - 2, width: maxWidth, height: bounds.height + 4)
        str.draw(in: rect)
    } else {
        let bounds = str.size()
        str.draw(at: NSPoint(x: point.x, y: point.y - bounds.height))
    }
}

func drawCenteredInRect(_ text: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight = .bold, color: NSColor) {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let sz = str.size()
    let drawRect = NSRect(x: rect.minX, y: rect.midY - sz.height / 2.0, width: rect.width, height: sz.height + 2)
    str.draw(in: drawRect)
}

let logicalW: CGFloat = 760
let logicalH: CGFloat = 520

// Warm Sepia outer canvas matching iPod Sync
fillRound(NSRect(x: 0, y: 0, width: logicalW, height: logicalH), radius: 16, fill: hex(0xF9F2DC), stroke: hex(0xD6C9A3), lineWidth: 2)

// Header Strip
fillRound(NSRect(x: 20, y: logicalH - 96, width: logicalW - 40, height: 76), radius: 12, fill: hex(0xEFE6C8), stroke: hex(0xD6C9A3), lineWidth: 1)
drawText("First-Time Open Guide (Takes 10 Seconds — One Time Only)", at: NSPoint(x: 38, y: logicalH - 34), size: 18, weight: .bold, color: hex(0x2B251D))
drawText("1. Drag “iPod Sync” into “Applications” first.   2. If macOS says “Not Opened”, follow Steps A → B below:", at: NSPoint(x: 38, y: logicalH - 62), size: 12.5, weight: .medium, color: hex(0x6E6352))

// ================= LEFT CARD: STEP A ("Done") =================
let cardY: CGFloat = 68
let cardH: CGFloat = 334
let leftX: CGFloat = 20
let leftW: CGFloat = 236
fillRound(NSRect(x: leftX, y: cardY, width: leftW, height: cardH), radius: 12, fill: hex(0xFFFFFF), stroke: hex(0xD6C9A3), lineWidth: 1)

// Step A Badge
let stepABadge = NSRect(x: leftX + 16, y: cardY + cardH - 38, width: 68, height: 22)
fillRound(stepABadge, radius: 6, fill: hex(0x9A4A1C))
drawCenteredInRect("STEP A", in: stepABadge, size: 10.5, weight: .bold, color: hex(0xFDF9EC))
drawText("Click “Done”", at: NSPoint(x: leftX + 94, y: cardY + cardH - 18), size: 14, weight: .bold, color: hex(0x2B251D))

// Mock macOS Alert Box inside Step A
let alertRect = NSRect(x: leftX + 20, y: cardY + 22, width: leftW - 40, height: 256)
fillRound(alertRect, radius: 14, fill: hex(0xF5F5F7), stroke: hex(0xD2D2D7), lineWidth: 1)

// Warning shield circle
fillRound(NSRect(x: alertRect.midX - 22, y: alertRect.maxY - 56, width: 44, height: 44), radius: 12, fill: hex(0xE5E5EA), stroke: hex(0xC7C7CC), lineWidth: 1)
fillRound(NSRect(x: alertRect.midX + 2, y: alertRect.maxY - 58, width: 22, height: 20), radius: 5, fill: hex(0xF5A623))
drawText("!", at: NSPoint(x: alertRect.midX + 2, y: alertRect.maxY - 41), size: 13, weight: .bold, color: .white, maxWidth: 22, align: .center)

drawText("“iPod Sync” Not Opened", at: NSPoint(x: alertRect.minX + 12, y: alertRect.maxY - 68), size: 12.5, weight: .bold, color: hex(0x1D1D1F), maxWidth: alertRect.width - 24, align: .center)
drawText("Apple could not verify “iPod Sync” is free of malware…", at: NSPoint(x: alertRect.minX + 14, y: alertRect.maxY - 90), size: 10.5, weight: .regular, color: hex(0x6E6E73), maxWidth: alertRect.width - 28, align: .center)

// Move to Trash (dimmed/crossed hint)
let trashBtn = NSRect(x: alertRect.minX + 16, y: alertRect.minY + 54, width: alertRect.width - 32, height: 28)
fillRound(trashBtn, radius: 14, fill: hex(0x007AFF, 0.35))
drawCenteredInRect("Move to Trash (Don't click)", in: trashBtn, size: 10, weight: .semibold, color: .white)

// Done button (highlighted with orange callout border!)
let doneBtn = NSRect(x: alertRect.minX + 16, y: alertRect.minY + 16, width: alertRect.width - 32, height: 30)
fillRound(doneBtn, radius: 15, fill: hex(0xE5E5EA), stroke: hex(0x9A4A1C), lineWidth: 2.5)
drawCenteredInRect("Done   ← Click this", in: doneBtn, size: 11, weight: .bold, color: hex(0x9A4A1C))


// ================= RIGHT CARD: STEP B (System Settings -> Privacy & Security -> Open Anyway) =================
let rightX: CGFloat = 272
let rightW: CGFloat = logicalW - rightX - 20
fillRound(NSRect(x: rightX, y: cardY, width: rightW, height: cardH), radius: 12, fill: hex(0xFFFFFF), stroke: hex(0xD6C9A3), lineWidth: 1)

// Step B Badge
let stepBBadge = NSRect(x: rightX + 16, y: cardY + cardH - 38, width: 68, height: 22)
fillRound(stepBBadge, radius: 6, fill: hex(0x9A4A1C))
drawCenteredInRect("STEP B", in: stepBBadge, size: 10.5, weight: .bold, color: hex(0xFDF9EC))
drawText("System Settings → Privacy & Security → Open Anyway", at: NSPoint(x: rightX + 94, y: cardY + cardH - 18), size: 13.5, weight: .bold, color: hex(0x2B251D))

// Mock macOS System Settings window
let sysWin = NSRect(x: rightX + 16, y: cardY + 22, width: rightW - 32, height: 256)
fillRound(sysWin, radius: 12, fill: hex(0xF5F5F7), stroke: hex(0xD2D2D7), lineWidth: 1)

// Left sidebar of System Settings
let sysSide = NSRect(x: sysWin.minX, y: sysWin.minY, width: 138, height: sysWin.height)
fillRound(sysSide, radius: 12, fill: hex(0xEAEAEF), stroke: hex(0xD2D2D7), lineWidth: 1)

// Traffic lights
for (idx, col) in [hex(0xFF5F57), hex(0xFEBC2E), hex(0x28C840)].enumerated() {
    fillRound(NSRect(x: sysSide.minX + 12 + CGFloat(idx) * 14, y: sysSide.maxY - 20, width: 9, height: 9), radius: 4.5, fill: col)
}

let navItems = ["Wi-Fi", "Bluetooth", "General", "Appearance", "Privacy & Security"]
for (i, item) in navItems.enumerated() {
    let rowY = sysSide.maxY - 58 - CGFloat(i) * 30
    let isSelected = (item == "Privacy & Security")
    if isSelected {
        fillRound(NSRect(x: sysSide.minX + 8, y: rowY - 4, width: sysSide.width - 16, height: 26), radius: 6, fill: hex(0x007AFF))
    }
    drawText(
        item,
        at: NSPoint(x: sysSide.minX + 16, y: rowY + 17),
        size: 11,
        weight: isSelected ? .semibold : .regular,
        color: isSelected ? .white : hex(0x1D1D1F)
    )
}

// Right pane of System Settings (Privacy & Security -> Security section at bottom)
let paneX = sysSide.maxX + 16
let paneW = sysWin.maxX - paneX - 16

drawText("Privacy & Security", at: NSPoint(x: paneX, y: sysWin.maxY - 18), size: 14, weight: .bold, color: hex(0x1D1D1F))
drawText("Scroll down to the “Security” section:", at: NSPoint(x: paneX, y: sysWin.maxY - 40), size: 11, weight: .medium, color: hex(0x6E6E73))

// Security group box
let secBox = NSRect(x: paneX, y: sysWin.minY + 34, width: paneW, height: 146)
fillRound(secBox, radius: 10, fill: hex(0xFFFFFF), stroke: hex(0xD2D2D7), lineWidth: 1)

drawText("Security", at: NSPoint(x: secBox.minX + 14, y: secBox.maxY - 12), size: 12, weight: .bold, color: hex(0x1D1D1F))
drawText("Allow applications from:  App Store & Known Developers", at: NSPoint(x: secBox.minX + 14, y: secBox.maxY - 34), size: 9.5, weight: .regular, color: hex(0x6E6E73), maxWidth: secBox.width - 28)

// Divider
let div = NSBezierPath()
div.move(to: NSPoint(x: secBox.minX + 14, y: secBox.minY + 76))
div.line(to: NSPoint(x: secBox.maxX - 14, y: secBox.minY + 76))
hex(0xE5E5EA).setStroke()
div.lineWidth = 1
div.stroke()

// Blocked message + Open Anyway button!
drawText("“iPod Sync” was blocked to protect your Mac.", at: NSPoint(x: secBox.minX + 14, y: secBox.minY + 62), size: 10.5, weight: .medium, color: hex(0x1D1D1F), maxWidth: secBox.width - 126)

let openAnywayBtn = NSRect(x: secBox.maxX - 114, y: secBox.minY + 22, width: 100, height: 28)
fillRound(openAnywayBtn, radius: 7, fill: hex(0xF5F5F7), stroke: hex(0x9A4A1C), lineWidth: 2.5)
drawCenteredInRect("Open Anyway", in: openAnywayBtn, size: 11, weight: .bold, color: hex(0x9A4A1C))

drawText("↑ Click “Open Anyway”, then confirm “Open”!", at: NSPoint(x: paneX, y: sysWin.minY + 24), size: 11, weight: .bold, color: hex(0x9A4A1C))

// Footer note
let footerRect = NSRect(x: 20, y: 16, width: logicalW - 40, height: 38)
fillRound(footerRect, radius: 9, fill: hex(0xEFE6C8), stroke: hex(0xD6C9A3), lineWidth: 1)
drawCenteredInRect("✓  You only do this ONCE — future updates inside iPod Sync (“Check for Updates…”) install automatically with zero popups!", in: footerRect, size: 11, weight: .semibold, color: hex(0x2B251D))

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Generated \(outURL.path) (\(pngData.count) bytes)")
