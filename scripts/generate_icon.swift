#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Procedurally renders ChengYing's macOS 26 / 27 Layered Liquid Glass AppIcon
/// across all required iconutil resolutions (16px to 1024px).
let args = CommandLine.arguments
let iconsetPath = args.count > 1 ? args[1] : "build/AppIcon.iconset"
let iconsetURL = URL(fileURLWithPath: iconsetPath, isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderChengYingIcon(pixelSize: Int) -> CGImage {
    let s = CGFloat(pixelSize)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = s * 0.085
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.228
    let squircle = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Ambient macOS icon elevation shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.07, green: 0.11, blue: 0.28, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Layer 1: Deep optical sapphire-to-violet substrate with luminous cyan caustic glow
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.10, green: 0.16, blue: 0.42, alpha: 1.0),
        CGColor(red: 0.15, green: 0.34, blue: 0.88, alpha: 1.0),
        CGColor(red: 0.34, green: 0.24, blue: 0.86, alpha: 1.0)
    ] as CFArray
    var bgLocs: [CGFloat] = [0.0, 0.55, 1.0]
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: &bgLocs) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Upper-left luminous sky refraction orb
    let topOrb = [
        CGColor(red: 0.40, green: 0.88, blue: 1.0, alpha: 0.82),
        CGColor(red: 0.25, green: 0.60, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let rad1 = CGGradient(colorsSpace: cs, colors: topOrb, locations: [0.0, 1.0]) {
        let c1 = CGPoint(x: cardRect.minX + cardRect.width * 0.24, y: cardRect.maxY - cardRect.height * 0.18)
        ctx.drawRadialGradient(rad1, startCenter: c1, startRadius: 0, endCenter: c1, endRadius: cardRect.width * 0.72, options: [])
    }

    // Lower-right magenta-violet optical prism bloom
    let bottomOrb = [
        CGColor(red: 0.85, green: 0.45, blue: 1.0, alpha: 0.58),
        CGColor(red: 0.55, green: 0.25, blue: 0.95, alpha: 0.0)
    ] as CFArray
    if let rad2 = CGGradient(colorsSpace: cs, colors: bottomOrb, locations: [0.0, 1.0]) {
        let c2 = CGPoint(x: cardRect.maxX - cardRect.width * 0.20, y: cardRect.minY + cardRect.height * 0.20)
        ctx.drawRadialGradient(rad2, startCenter: c2, startRadius: 0, endCenter: c2, endRadius: cardRect.width * 0.62, options: [])
    }

    // Layer 2: Floating frosted glass concentric viewfinder frame
    let frameRect = cardRect.insetBy(dx: cardRect.width * 0.16, dy: cardRect.height * 0.16)
    let framePath = CGPath(roundedRect: frameRect, cornerWidth: frameRect.width * 0.24, cornerHeight: frameRect.height * 0.24, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.04, color: CGColor(red: 0.02, green: 0.05, blue: 0.18, alpha: 0.35))
    ctx.addPath(framePath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(framePath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.52))
    ctx.setLineWidth(max(1.2, s * 0.016))
    ctx.strokePath()

    // Layer 3: Precision white aperture viewfinder corners
    let vfRect = frameRect.insetBy(dx: frameRect.width * 0.13, dy: frameRect.height * 0.13)
    let arm = vfRect.width * 0.24
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.setLineWidth(max(1.5, s * 0.036))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let brackets: [(CGPoint, CGPoint, CGPoint)] = [
        (CGPoint(x: vfRect.minX, y: vfRect.maxY - arm), CGPoint(x: vfRect.minX, y: vfRect.maxY), CGPoint(x: vfRect.minX + arm, y: vfRect.maxY)),
        (CGPoint(x: vfRect.maxX - arm, y: vfRect.maxY), CGPoint(x: vfRect.maxX, y: vfRect.maxY), CGPoint(x: vfRect.maxX, y: vfRect.maxY - arm)),
        (CGPoint(x: vfRect.minX, y: vfRect.minY + arm), CGPoint(x: vfRect.minX, y: vfRect.minY), CGPoint(x: vfRect.minX + arm, y: vfRect.minY)),
        (CGPoint(x: vfRect.maxX - arm, y: vfRect.minY), CGPoint(x: vfRect.maxX, y: vfRect.minY), CGPoint(x: vfRect.maxX, y: vfRect.minY + arm))
    ]
    for (p1, c, p2) in brackets {
        ctx.move(to: p1)
        ctx.addLine(to: c)
        ctx.addLine(to: p2)
        ctx.strokePath()
    }

    // Layer 4: Layered optical glass shutter lens ring with specular highlight
    let outerR = cardRect.width * 0.165
    let outerRect = CGRect(x: cardRect.midX - outerR, y: cardRect.midY - outerR, width: outerR * 2, height: outerR * 2)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.30))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
    ctx.fillEllipse(in: outerRect)
    ctx.restoreGState()

    let innerR = cardRect.width * 0.095
    let innerRect = CGRect(x: cardRect.midX - innerR, y: cardRect.midY - innerR, width: innerR * 2, height: innerR * 2)
    ctx.saveGState()
    ctx.addEllipse(in: innerRect)
    ctx.clip()
    let lensColors = [
        CGColor(red: 0.22, green: 0.78, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.14, green: 0.38, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.48, green: 0.24, blue: 0.95, alpha: 1.0)
    ] as CFArray
    if let lensGrad = CGGradient(colorsSpace: cs, colors: lensColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            lensGrad,
            start: CGPoint(x: innerRect.minX, y: innerRect.maxY),
            end: CGPoint(x: innerRect.maxX, y: innerRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Tiny glass glint specular dot inside lens
    let glintR = cardRect.width * 0.028
    let glintRect = CGRect(x: cardRect.midX - innerR * 0.48, y: cardRect.midY + innerR * 0.18, width: glintR * 2, height: glintR * 2)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
    ctx.fillEllipse(in: glintRect)

    // Top-left Liquid Glass specular edge highlight
    ctx.restoreGState()
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.38))
    ctx.setLineWidth(max(1.0, s * 0.014))
    ctx.strokePath()

    return ctx.makeImage()!
}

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
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    let cg = renderChengYingIcon(pixelSize: spec.px)
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(spec.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(spec.name))
}

print("Generated ChengYing iconset at \(iconsetURL.path)")
