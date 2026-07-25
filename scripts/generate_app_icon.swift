#!/usr/bin/env swift
// Reproducible app-icon generator (macOS/AppKit). Renders a 1024x1024 PNG with a
// brand gradient (blue -> violet) and a white scan/cube mark, and writes it into
// the app's AppIcon asset set.
//
// Usage:  swift scripts/generate_app_icon.swift

import AppKit
import CoreGraphics

let size = 1024
let out = "ios-scanner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

guard let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}

let rect = CGRect(x: 0, y: 0, width: size, height: size)

// Background gradient (brand blue -> violet), diagonal.
let colors = [CGColor(red: 0.18, green: 0.36, blue: 0.92, alpha: 1),
              CGColor(red: 0.49, green: 0.30, blue: 1.0, alpha: 1)] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                      locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size),
                       end: CGPoint(x: size, y: 0), options: [])

// Centered cube/scan mark drawn as an isometric hexagon outline + inner edges.
let cx = Double(size) / 2, cy = Double(size) / 2
let r = Double(size) * 0.30
func pt(_ angleDeg: Double) -> CGPoint {
    let a = angleDeg * .pi / 180
    return CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
}
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
ctx.setLineWidth(Double(size) * 0.045)
ctx.setLineJoin(.round)
ctx.setLineCap(.round)

// Outer hexagon (isometric cube silhouette).
let hex = [pt(90), pt(30), pt(-30), pt(-90), pt(-150), pt(150)]
ctx.beginPath()
ctx.move(to: hex[0])
for p in hex.dropFirst() { ctx.addLine(to: p) }
ctx.closePath()
ctx.strokePath()

// Three inner edges to the center (cube faces).
let center = CGPoint(x: cx, y: cy)
for p in [hex[0], hex[2], hex[4]] {
    ctx.beginPath(); ctx.move(to: center); ctx.addLine(to: p); ctx.strokePath()
}

guard let cg = ctx.makeImage() else { fatalError("no image") }
let rep = NSBitmapImageRep(cgImage: cg)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
let url = URL(fileURLWithPath: out)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
try! png.write(to: url)
print("Wrote \(out) (\(png.count) bytes)")
