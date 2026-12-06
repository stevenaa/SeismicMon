#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let size = 1024
let width = size
let height = size

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
          data: nil,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: 0,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

let rect = CGRect(x: 0, y: 0, width: width, height: height)

// macOS Big Sur+ squircle-like rounded rect inset
let insetRect = rect.insetBy(dx: 64, dy: 64)
let bgPath = CGPath(roundedRect: insetRect, cornerWidth: 204, cornerHeight: 204, transform: nil)

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

// Deep observatory gradient background
let bgColors = [
    CGColor(red: 0.055, green: 0.090, blue: 0.145, alpha: 1.0),
    CGColor(red: 0.025, green: 0.040, blue: 0.070, alpha: 1.0)
] as CFArray
if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: 960),
        end: CGPoint(x: 512, y: 64),
        options: []
    )
}

// Subtle cyan radial glow behind the waveform
let glowColors = [
    CGColor(red: 0.12, green: 0.65, blue: 0.95, alpha: 0.24),
    CGColor(red: 0.12, green: 0.65, blue: 0.95, alpha: 0.0)
] as CFArray
if let radGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radGrad,
        startCenter: CGPoint(x: 512, y: 512),
        startRadius: 20,
        endCenter: CGPoint(x: 512, y: 512),
        endRadius: 420,
        options: []
    )
}

// Subtle seismograph grid lines
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
ctx.setLineWidth(2.0)
for i in 1...5 {
    let p = 64 + CGFloat(i) * (896.0 / 6.0)
    ctx.move(to: CGPoint(x: 64, y: p))
    ctx.addLine(to: CGPoint(x: 960, y: p))
    ctx.move(to: CGPoint(x: p, y: 64))
    ctx.addLine(to: CGPoint(x: p, y: 960))
}
ctx.strokePath()

// Subtle center baseline
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(3.0)
ctx.move(to: CGPoint(x: 64, y: 512))
ctx.addLine(to: CGPoint(x: 960, y: 512))
ctx.strokePath()

// Seismic P/S-wave trace points (normalized x from 110..914)
let wavePoints: [(CGFloat, CGFloat)] = [
    (110, 512), (170, 515), (215, 506), (255, 520), (290, 502),
    (325, 535), (355, 470), (382, 575), (410, 425),
    (438, 665), (468, 305), (498, 765), (528, 250), (558, 720),
    (588, 360), (618, 610), (648, 430), (678, 565), (710, 475),
    (745, 535), (785, 498), (825, 520), (865, 508), (914, 512)
]

func buildWavePath() -> CGMutablePath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: wavePoints[0].0, y: wavePoints[0].1))
    for i in 1..<wavePoints.count {
        path.addLine(to: CGPoint(x: wavePoints[i].0, y: wavePoints[i].1))
    }
    return path
}

let wavePath = buildWavePath()

// Outer cyan glow pass
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 36, color: CGColor(red: 0.22, green: 0.80, blue: 0.98, alpha: 0.90))
ctx.setStrokeColor(CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.55))
ctx.setLineWidth(26)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.addPath(wavePath)
ctx.strokePath()
ctx.restoreGState()

// Crisp bright core trace
ctx.setStrokeColor(CGColor(red: 0.45, green: 0.90, blue: 1.0, alpha: 1.0))
ctx.setLineWidth(14)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.addPath(wavePath)
ctx.strokePath()

ctx.restoreGState()

// Crisp outer border on squircle
ctx.setStrokeColor(CGColor(red: 0.35, green: 0.78, blue: 0.98, alpha: 0.35))
ctx.setLineWidth(6)
ctx.addPath(bgPath)
ctx.strokePath()

guard let masterImage = ctx.makeImage() else {
    fputs("Failed to create CGImage\n", stderr)
    exit(1)
}

let specs: [(String, Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var icnsBody = Data()
for (osType, px) in specs {
    guard let scaledCtx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fputs("Failed to create scaled context for \(osType)\n", stderr)
        exit(1)
    }
    scaledCtx.interpolationQuality = .high
    scaledCtx.draw(masterImage, in: CGRect(x: 0, y: 0, width: px, height: px))
    guard let scaledCG = scaledCtx.makeImage(),
          let pngData = NSBitmapImageRep(cgImage: scaledCG).representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG for \(osType)\n", stderr)
        exit(1)
    }

    icnsBody.append(contentsOf: osType.utf8)
    var chunkLen = UInt32(8 + pngData.count).bigEndian
    icnsBody.append(Data(bytes: &chunkLen, count: 4))
    icnsBody.append(pngData)
}

var icnsData = Data("icns".utf8)
var totalLen = UInt32(8 + icnsBody.count).bigEndian
icnsData.append(Data(bytes: &totalLen, count: 4))
icnsData.append(icnsBody)

try icnsData.write(to: URL(fileURLWithPath: outputIcnsPath))
print("Generated \(outputIcnsPath) (\(icnsData.count) bytes)")
