// Draws Murmur's app icon: a voice waveform that ends in a text cursor ("speech becomes text").
// Run: swift Icon/render.swift Icon/out   (writes icon-1024.png and menubar@2x.png)
import AppKit
import SwiftUI

let out = CommandLine.arguments.dropFirst().first ?? "."
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func save(_ ctx: CGContext, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
}

func canvas(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// The glyph, in a 1024 space centred on (512, 512). Bars: (centre x, height). The last one is the cursor.
let bars: [(x: CGFloat, h: CGFloat)] = [(382, 160), (470, 320), (558, 220)]
let barWidth: CGFloat = 60
let cursor = (x: CGFloat(654), h: CGFloat(440), w: CGFloat(34))

func bar(_ cx: CGFloat, _ h: CGFloat, _ w: CGFloat, cy: CGFloat = 512) -> CGPath {
    CGPath(roundedRect: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h),
           cornerWidth: w / 2, cornerHeight: w / 2, transform: nil)
}

// MARK: App icon (macOS grid: 824 px rounded square on a 1024 canvas, room for the shadow)
do {
    let ctx = canvas(1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: tile).cgPath

    // Soft drop shadow, like Apple's own icons
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(shape); ctx.setFillColor(color(0x15183A)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    // Night-indigo background, lighter at the top
    let bg = CGGradient(colorsSpace: nil, colors: [color(0x3B3F8F), color(0x1C1F4A), color(0x101230)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A quiet glow behind the glyph
    let glow = CGGradient(colorsSpace: nil, colors: [color(0x8A8CFF, 0.30), color(0x8A8CFF, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 470, y: 540), startRadius: 0,
                           endCenter: CGPoint(x: 470, y: 540), endRadius: 380, options: [])
    // Light catching the top edge
    ctx.addPath(shape); ctx.setStrokeColor(color(0xFFFFFF, 0.14)); ctx.setLineWidth(4); ctx.strokePath()

    // Waveform: white bars, fading slightly toward the cursor
    for (i, b) in bars.enumerated() {
        ctx.addPath(bar(b.x, b.h, barWidth))
        ctx.setFillColor(color(0xFFFFFF, 1 - CGFloat(i) * 0.12))
        ctx.fillPath()
    }
    // Text cursor in warm amber, with a soft halo
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 30, color: color(0xFFB45C, 0.55))
    ctx.addPath(bar(cursor.x, cursor.h, cursor.w))
    let amber = CGGradient(colorsSpace: nil, colors: [color(0xFFD08A), color(0xFF9F45)] as CFArray, locations: [0, 1])!
    ctx.clip()
    ctx.drawLinearGradient(amber, start: CGPoint(x: 0, y: 512 + cursor.h / 2), end: CGPoint(x: 0, y: 512 - cursor.h / 2), options: [])
    ctx.restoreGState()
    ctx.restoreGState()
    save(ctx, "icon-1024.png")
}

// MARK: Menu bar template (black on clear; macOS tints it). 36 px = 18 pt @2x.
for (size, name) in [(36, "menubar@2x.png"), (18, "menubar.png")] {
    let ctx = canvas(size)
    let s = CGFloat(size) / 1024 * 1.7 // glyph fills the small square
    ctx.translateBy(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
    ctx.scaleBy(x: s, y: s)
    ctx.translateBy(x: -518, y: -512)
    ctx.setFillColor(color(0x000000))
    for b in bars { ctx.addPath(bar(b.x, b.h, barWidth)) }
    ctx.addPath(bar(cursor.x, cursor.h, cursor.w + 8))
    ctx.fillPath()
    save(ctx, name)
}
print("wrote \(out)")
