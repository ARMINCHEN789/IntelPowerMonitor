#!/usr/bin/env swift
// SPDX-License-Identifier: BSD-3-Clause
//
// Vector-drawn macOS app icon generator for IntelPowerMonitor.
//
// Design (macOS Big Sur+ "squircle" convention):
//   * Intel-blue diagonal gradient body with a soft top highlight + drop shadow
//   * a tilted elliptical energy arc -- both a nod to the classic Intel swirl
//     and a live "power ring" for the monitor
//   * a white CPU die with contact pins and an oscilloscope-style power pulse
//   * the "intel" wordmark in the brand variant
//   * sizes <= 128 px drop the contact pins; <= 64 px also drop the wordmark
//     and thicken the strokes (small-size legibility)
//
// No external image tooling is required: Core Graphics renders every size
// directly, so 16 px and 1024 px are equally sharp.
//
// Usage: make-icon <iconset-dir> <brand|minimal> [preview-1024.png]

import Foundation
import AppKit
import CoreGraphics
import CoreText

let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [r, g, b, a])!
}

enum Style { case brand, minimal }

func render(size: Int, style: Style) -> CGImage? {
    let S = CGFloat(size)
    let simple = size <= 64          // no wordmark, heavier strokes, larger die
    let showPins = size > 128        // pins turn into visual noise at 128 px and below

    // Design space: 0..1, y = 0 at the top. Core Graphics y grows upward.
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * S, y: (1 - y) * S) }
    func L(_ v: CGFloat) -> CGFloat { v * S }
    func R(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        CGRect(x: x0 * S, y: (1 - y1) * S, width: (x1 - x0) * S, height: (y1 - y0) * S)
    }

    guard let ctx = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: srgb,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // ---- 1. squircle body + drop shadow ---------------------------------
    let body = CGPath(roundedRect: R(0.088, 0.088, 0.912, 0.912),
                      cornerWidth: L(0.185), cornerHeight: L(0.185), transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -L(0.014)),
                  blur: L(0.045), color: rgba(0.01, 0.04, 0.12, 0.55))
    ctx.addPath(body)
    ctx.setFillColor(rgba(0.04, 0.10, 0.22))
    ctx.fillPath()
    ctx.restoreGState()

    // ---- 2. Intel-blue gradient + glass highlight ------------------------
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip(using: .winding)

    let bgColors: [CGColor]
    switch style {
    case .brand:
        bgColors = [rgba(0.035, 0.115, 0.325),   // deep navy
                    rgba(0.035, 0.385, 0.780),   // Intel blue #0068B5 family
                    rgba(0.000, 0.670, 0.910)]   // bright cyan
    case .minimal:
        bgColors = [rgba(0.020, 0.050, 0.125),
                    rgba(0.055, 0.205, 0.480),
                    rgba(0.115, 0.405, 0.830)]
    }
    let bg = CGGradient(colorsSpace: srgb, colors: bgColors as CFArray,
                        locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(bg, start: P(0.08, 0.02), end: P(0.92, 0.98), options: [])

    let gloss = CGGradient(colorsSpace: srgb,
                           colors: [rgba(1, 1, 1, 0.27), rgba(1, 1, 1, 0.0)] as CFArray,
                           locations: [0.0, 1.0])!
    ctx.drawLinearGradient(gloss, start: P(0.5, 0.088), end: P(0.5, 0.52), options: [])

    ctx.restoreGState()

    ctx.addPath(body)
    ctx.setStrokeColor(rgba(1, 1, 1, 0.22))
    ctx.setLineWidth(L(0.007))
    ctx.strokePath()

    // ---- 3. swirl / energy ring (behind the die, so it reads as orbiting) -
    let cx: CGFloat = 0.5
    let cy: CGFloat = (style == .brand) ? 0.445 : 0.50
    let rx: CGFloat = simple ? 0.405 : 0.375
    let ry: CGFloat = simple ? 0.205 : 0.175
    let rot = CGFloat(-18) * .pi / 180
    let t0 = CGFloat(22) * .pi / 180
    let t1 = CGFloat(338) * .pi / 180

    let arc = CGMutablePath()
    let steps = 200
    for i in 0...steps {
        let t = t0 + (t1 - t0) * CGFloat(i) / CGFloat(steps)
        let x = rx * cos(t), y = ry * sin(t)
        let xr = x * cos(rot) - y * sin(rot)
        let yr = x * sin(rot) + y * cos(rot)
        let p = P(cx + xr, cy + yr)
        if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
    }

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: L(0.055), color: rgba(0.20, 0.78, 1.0, 0.85))
    ctx.addPath(arc)
    ctx.setStrokeColor(rgba(0.35, 0.88, 1.0, 0.45))
    ctx.setLineWidth(L(simple ? 0.075 : 0.060))
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(arc)
    ctx.setLineWidth(L(simple ? 0.055 : 0.031))
    ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip(using: .winding)
    let arcGrad = CGGradient(colorsSpace: srgb,
                             colors: [rgba(0.62, 0.97, 1.0),
                                      rgba(0.02, 0.62, 0.99),
                                      rgba(0.42, 0.40, 0.96)] as CFArray,
                             locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(arcGrad, start: P(0.10, 0.14), end: P(0.90, 0.84), options: [])
    ctx.restoreGState()

    // ---- 4. CPU die: pins, body, waveform --------------------------------
    let (x0, y0, x1, y1): (CGFloat, CGFloat, CGFloat, CGFloat) =
        (style == .brand) ? (0.335, 0.285, 0.665, 0.615) : (0.300, 0.300, 0.700, 0.700)
    let chip = CGPath(roundedRect: R(x0, y0, x1, y1),
                      cornerWidth: L(0.052), cornerHeight: L(0.052), transform: nil)

    if showPins {
        ctx.saveGState()
        ctx.setStrokeColor(rgba(1, 1, 1, 0.80))
        ctx.setLineWidth(L(0.011))
        ctx.setLineCap(.round)
        for i in 0..<6 {
            let f = 0.18 + 0.64 * CGFloat(i) / 5.0
            let px = x0 + f * (x1 - x0)
            let py = y0 + f * (y1 - y0)
            let pin: CGFloat = 0.034
            for (a, b) in [(P(px, y0), P(px, y0 - pin)),
                           (P(px, y1), P(px, y1 + pin)),
                           (P(x0, py), P(x0 - pin, py)),
                           (P(x1, py), P(x1 + pin, py))] {
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -L(0.012)),
                  blur: L(0.035), color: rgba(0.0, 0.03, 0.14, 0.65))
    ctx.addPath(chip)
    ctx.setFillColor(rgba(1, 1, 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(chip)
    ctx.clip(using: .winding)
    let chipGrad = CGGradient(colorsSpace: srgb,
                              colors: [rgba(1.0, 1.0, 1.0), rgba(0.80, 0.91, 1.0)] as CFArray,
                              locations: [0.0, 1.0])!
    ctx.drawLinearGradient(chipGrad, start: P(x0, y0), end: P(x1, y1), options: [])
    ctx.restoreGState()

    ctx.addPath(chip)
    ctx.setStrokeColor(rgba(0.32, 0.55, 0.85, 0.35))
    ctx.setLineWidth(L(0.006))
    ctx.strokePath()

    let wave: [(CGFloat, CGFloat)] = [
        (0.08, 0.66), (0.22, 0.66), (0.33, 0.31),
        (0.45, 0.73), (0.56, 0.20), (0.67, 0.58), (0.92, 0.58)
    ]
    func WP(_ p: (CGFloat, CGFloat)) -> CGPoint {
        P(x0 + p.0 * (x1 - x0), y0 + p.1 * (y1 - y0))
    }
    let wavePath = CGMutablePath()
    wavePath.move(to: WP(wave[0]))
    for p in wave.dropFirst() { wavePath.addLine(to: WP(p)) }

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: L(0.030), color: rgba(0.0, 0.65, 1.0, 0.75))
    ctx.addPath(wavePath)
    ctx.setStrokeColor(rgba(0.0, 0.62, 0.96, 0.45))
    ctx.setLineWidth(L(simple ? 0.060 : 0.046))
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(wavePath)
    ctx.setLineWidth(L(simple ? 0.036 : 0.024))
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip(using: .winding)
    let waveGrad = CGGradient(colorsSpace: srgb,
                              colors: [rgba(0.00, 0.42, 0.88),
                                       rgba(0.00, 0.75, 0.98)] as CFArray,
                              locations: [0.0, 1.0])!
    ctx.drawLinearGradient(waveGrad, start: WP((0.08, 0.66)), end: WP((0.92, 0.58)), options: [])
    ctx.restoreGState()

    // pulse peak marker
    let peak = WP((0.56, 0.20))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: L(0.025), color: rgba(0.1, 0.8, 1.0, 0.9))
    ctx.setFillColor(rgba(1, 1, 1))
    ctx.addEllipse(in: CGRect(x: peak.x - L(0.014), y: peak.y - L(0.014),
                              width: L(0.028), height: L(0.028)))
    ctx.fillPath()
    ctx.restoreGState()

    // ---- 5. wordmark (brand variant, readable sizes only) ---------------
    if style == .brand && !simple {
        let fontSize = L(0.112)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: L(0.010)
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "intel", attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -L(0.005)),
                      blur: L(0.018), color: rgba(0.0, 0.08, 0.28, 0.55))
        ctx.textPosition = P(0.5 - bounds.width / (2 * S), 0.822)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    return ctx.makeImage()
}

func writePNG(_ image: CGImage, to path: String) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "PNG encode failed: \(path)"])
    }
    try data.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(
        Data("usage: make-icon <iconset-dir> <brand|minimal> [preview-1024.png]\n".utf8))
    exit(2)
}
let outDir = args[1]
let style: Style = (args[2] == "minimal") ? .minimal : .brand

do {
    try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let specs: [(String, Int)] = [
        ("icon_16x16.png",        16),
        ("icon_16x16@2x.png",     32),
        ("icon_32x32.png",        32),
        ("icon_32x32@2x.png",     64),
        ("icon_128x128.png",     128),
        ("icon_128x128@2x.png",  256),
        ("icon_256x256.png",     256),
        ("icon_256x256@2x.png",  512),
        ("icon_512x512.png",     512),
        ("icon_512x512@2x.png", 1024)
    ]
    for (name, size) in specs {
        guard let image = render(size: size, style: style) else {
            throw NSError(domain: "make-icon", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "render failed at \(size)px"])
        }
        try writePNG(image, to: (outDir as NSString).appendingPathComponent(name))
    }
    if args.count >= 4 {
        guard let image = render(size: 1024, style: style) else { exit(3) }
        try writePNG(image, to: args[3])
    }
    print("make-icon: wrote \(specs.count) sizes (\(style)) to \(outDir)")
} catch {
    FileHandle.standardError.write(Data("make-icon: \(error)\n".utf8))
    exit(1)
}
