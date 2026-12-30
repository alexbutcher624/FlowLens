// Generates the FlowLens app icon (1024x1024 PNG) using CoreGraphics.
// Run on macOS: swift design/GenerateIcon.swift <output.png>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// Flip coordinate system so y grows downward (design coordinates)
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

// Background rounded rect
let bgPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: size, height: size), cornerWidth: 232, cornerHeight: 232, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()
let bgGradient = CGGradient(colorsSpace: cs, colors: [color(0x0B1026), color(0x141B4D), color(0x0A2E3F)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bgGradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1024, y: 1024), options: [])

// Soft glow top-left
let glowGradient = CGGradient(colorsSpace: cs, colors: [color(0x6D8BFF, 0.55), color(0x3E6BFF, 0.12), color(0x000000, 0)] as CFArray, locations: [0, 0.5, 1])!
ctx.drawRadialGradient(glowGradient, startCenter: CGPoint(x: 290, y: 225), startRadius: 0, endCenter: CGPoint(x: 290, y: 225), endRadius: 760, options: [])
ctx.restoreGState()

let center = CGPoint(x: 512, y: 512)

// Faint outer halo ring
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 60, color: color(0x4F7CFF, 0.7))
ctx.setStrokeColor(color(0x4F7CFF, 0.35))
ctx.setLineWidth(46)
ctx.addArc(center: center, radius: 304, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()
ctx.restoreGState()

// Lens ring with gradient stroke
ctx.saveGState()
let ringPath = CGMutablePath()
ringPath.addArc(center: center, radius: 330, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.addPath(ringPath)
ctx.clipToMask(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024), mask: {
    let mask = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    mask.translateBy(x: 0, y: 1024); mask.scaleBy(x: 1, y: -1)
    mask.setFillColor(color(0xFFFFFF))
    mask.setStrokeColor(color(0xFFFFFF))
    mask.setLineWidth(44)
    mask.addArc(center: center, radius: 330, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    mask.strokePath()
    return mask.makeImage()!
}())
let ringGrad = CGGradient(colorsSpace: cs, colors: [color(0x8FB4FF), color(0x4F7CFF), color(0x19E0C1)] as CFArray, locations: [0, 0.45, 1])!
ctx.drawLinearGradient(ringGrad, start: CGPoint(x: 190, y: 190), end: CGPoint(x: 850, y: 850), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

// Inner disc
ctx.setFillColor(color(0x0B1228, 0.94))
ctx.fillEllipse(in: CGRect(x: 512 - 240, y: 512 - 240, width: 480, height: 480))
ctx.setStrokeColor(color(0x5B7CFF, 0.35))
ctx.setLineWidth(10)
ctx.strokeEllipse(in: CGRect(x: 512 - 240, y: 512 - 240, width: 480, height: 480))

// Aperture blade hints
ctx.setStrokeColor(color(0x7FA2FF, 0.28))
ctx.setLineWidth(14)
ctx.setLineCap(.round)
let blades: [(CGPoint, CGPoint)] = [
    (CGPoint(x: 512, y: 286), CGPoint(x: 672, y: 392)),
    (CGPoint(x: 724, y: 452), CGPoint(x: 728, y: 640)),
    (CGPoint(x: 636, y: 720), CGPoint(x: 452, y: 734)),
    (CGPoint(x: 312, y: 642), CGPoint(x: 300, y: 458)),
    (CGPoint(x: 382, y: 344), CGPoint(x: 552, y: 300))
]
for b in blades {
    ctx.move(to: b.0); ctx.addLine(to: b.1); ctx.strokePath()
}

// Pulse path
let pulse = CGMutablePath()
pulse.move(to: CGPoint(x: 296, y: 556))
pulse.addLine(to: CGPoint(x: 430, y: 556))
pulse.addLine(to: CGPoint(x: 474, y: 430))
pulse.addLine(to: CGPoint(x: 546, y: 640))
pulse.addLine(to: CGPoint(x: 592, y: 556))
pulse.addLine(to: CGPoint(x: 728, y: 556))
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 26, color: color(0x5B7CFF, 0.8))
ctx.addPath(pulse)
ctx.setLineWidth(46)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.replacePathWithStrokedPath()
ctx.clip()
let pulseGrad = CGGradient(colorsSpace: cs, colors: [color(0x7DF9FF), color(0x4F7CFF), color(0xA78BFA)] as CFArray, locations: [0, 0.5, 1])!
ctx.drawLinearGradient(pulseGrad, start: CGPoint(x: 280, y: 556), end: CGPoint(x: 740, y: 556), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

// Nodes
ctx.setFillColor(color(0x7DF9FF)); ctx.fillEllipse(in: CGRect(x: 728 - 34, y: 556 - 34, width: 68, height: 68))
ctx.setFillColor(color(0xA78BFA)); ctx.fillEllipse(in: CGRect(x: 296 - 22, y: 556 - 22, width: 44, height: 44))
ctx.setFillColor(color(0x7DF9FF, 0.9)); ctx.fillEllipse(in: CGRect(x: 332 - 12, y: 344 - 12, width: 24, height: 24))
ctx.setFillColor(color(0x8FB4FF, 0.8)); ctx.fillEllipse(in: CGRect(x: 712 - 9, y: 336 - 9, width: 18, height: 18))
ctx.setFillColor(color(0x19E0C1, 0.85)); ctx.fillEllipse(in: CGRect(x: 690 - 11, y: 704 - 11, width: 22, height: 22))
ctx.setFillColor(color(0xA78BFA, 0.8)); ctx.fillEllipse(in: CGRect(x: 338 - 8, y: 700 - 8, width: 16, height: 16))

guard let image = ctx.makeImage() else { fatalError("render failed") }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("destination failed") }
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("write failed") }
print("Generated \(outPath)")
