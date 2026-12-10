#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("clipvault-icon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // 1. macOS squircle canvas inset
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.045, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(red: 0.11, green: 0.21, blue: 0.45, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Background rich blue-indigo gradient
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.09, green: 0.15, blue: 0.34, alpha: 1.0),
        CGColor(red: 0.15, green: 0.33, blue: 0.72, alpha: 1.0),
        CGColor(red: 0.24, green: 0.56, blue: 0.96, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }

    // Subtle top ambient sheen
    let sheenColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0, 1]) {
        ctx.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.88),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.88),
            endRadius: s * 0.55,
            options: []
        )
    }

    // Back stacked card (vault depth effect)
    let backRect = CGRect(x: s * 0.28, y: s * 0.25, width: s * 0.44, height: s * 0.49)
    let backPath = CGPath(roundedRect: backRect, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil)
    ctx.saveGState()
    ctx.translateBy(x: s * 0.5, y: s * 0.5)
    ctx.rotate(by: -0.10)
    ctx.translateBy(x: -s * 0.5, y: -s * 0.5)
    ctx.addPath(backPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.fillPath()
    ctx.restoreGState()

    // Front clipboard sheet
    let boardRect = CGRect(x: s * 0.27, y: s * 0.21, width: s * 0.46, height: s * 0.53)
    let boardPath = CGPath(roundedRect: boardRect, cornerWidth: s * 0.065, cornerHeight: s * 0.065, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.05, color: CGColor(red: 0.03, green: 0.08, blue: 0.22, alpha: 0.38))
    ctx.addPath(boardPath)
    ctx.setFillColor(CGColor(red: 0.97, green: 0.985, blue: 1.0, alpha: 0.98))
    ctx.fillPath()
    ctx.restoreGState()

    // Top metallic clip clasp
    let clipRect = CGRect(x: s * 0.39, y: s * 0.685, width: s * 0.22, height: s * 0.095)
    let clipPath = CGPath(roundedRect: clipRect, cornerWidth: s * 0.042, cornerHeight: s * 0.042, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.02, color: CGColor(red: 0.05, green: 0.12, blue: 0.30, alpha: 0.30))
    ctx.addPath(clipPath)
    ctx.setFillColor(CGColor(red: 0.20, green: 0.46, blue: 0.88, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Inner white pill inside clasp
    let innerClipRect = CGRect(x: s * 0.445, y: s * 0.72, width: s * 0.11, height: s * 0.026)
    let innerClipPath = CGPath(roundedRect: innerClipRect, cornerWidth: s * 0.013, cornerHeight: s * 0.013, transform: nil)
    ctx.addPath(innerClipPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
    ctx.fillPath()

    // Content lines on clipboard sheet
    let lineSpecs: [(y: CGFloat, w: CGFloat, color: CGColor)] = [
        (0.56, 0.30, CGColor(red: 0.20, green: 0.45, blue: 0.86, alpha: 0.90)),
        (0.46, 0.24, CGColor(red: 0.32, green: 0.56, blue: 0.92, alpha: 0.55)),
        (0.36, 0.28, CGColor(red: 0.32, green: 0.56, blue: 0.92, alpha: 0.45)),
        (0.28, 0.18, CGColor(red: 0.32, green: 0.56, blue: 0.92, alpha: 0.35))
    ]
    for spec in lineSpecs {
        let r = CGRect(x: s * 0.35, y: s * spec.y, width: s * spec.w, height: s * 0.042)
        let p = CGPath(roundedRect: r, cornerWidth: s * 0.021, cornerHeight: s * 0.021, transform: nil)
        ctx.addPath(p)
        ctx.setFillColor(spec.color)
        ctx.fillPath()
    }

    // Subtle inner rim highlight
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, s * 0.008))
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    guard let png = renderIcon(pixelSize: item.px) else {
        fputs("Failed to render icon size \(item.px)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetDir.appendingPathComponent(item.name))
}

let parentDir = outputICNS.deletingLastPathComponent()
try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated icon: \(outputICNS.path)")
