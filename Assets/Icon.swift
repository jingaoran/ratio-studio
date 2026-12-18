// Run "swift -O Icon.swift" from this directory to regenerate Studio.icns.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

private let space = CGColorSpace(name: CGColorSpace.sRGB)!
private func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat(rgb >> 16) / 255, CGFloat((rgb >> 8) & 255) / 255,
        CGFloat(rgb & 255) / 255, alpha
    ])!
}

private func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { $0.1 } as CFArray,
               locations: stops.map { $0.0 })!
}

// Continuous corners keep the silhouette balanced at Dock sizes.
private func plate(_ inset: CGFloat) -> CGPath {
    let a = 100 + inset, b = 1024 - a
    let r = (b - a) * 0.32
    let p = CGMutablePath()
    p.move(to: CGPoint(x: b - r, y: b))
    for i in 0...3 {
        let t = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: -CGFloat(i) * .pi / 2).translatedBy(x: -512, y: -512)
        func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: b - r * x, y: b - r * y).applying(t)
        }
        p.addCurve(to: corner(0.18, 0.18), control1: corner(0.55, 0), control2: corner(0.35, 0.01))
        p.addCurve(to: corner(0, 1), control1: corner(0.01, 0.35), control2: corner(0, 0.55))
        p.addLine(to: CGPoint(x: b, y: a + r).applying(t))
    }
    p.closeSubpath()
    return p
}

private func draw(_ c: CGContext, size: Int) {
    let compact = size <= 32
    let scale = CGFloat(size) / 1024
    c.scaleBy(x: scale, y: scale)
    let w = c.ctm.a // CG shadows use device coordinates.
    c.setAllowsAntialiasing(true)
    let body = plate(0)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10*w), blur: w*19, color: color(0x070504, 0.38))
    c.addPath(body)
    c.setFillColor(color(0x161516))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(body)
    c.clip()
    c.drawLinearGradient(gradient([(0, color(0x464548)), (0.48, color(0x262629)), (1, color(0x141315))]),
                         start: CGPoint(x: 340, y: 924), end: CGPoint(x: 680, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.addPath(plate(3))
    c.setStrokeColor(color(0xffffff, 0.12))
    c.setLineWidth(4)
    c.strokePath()
    c.restoreGState()

    c.translateBy(x: 512, y: 512)
    // A radial scale and a warm index are legible without lettering.
    let count = compact ? 12 : 36
    for i in 1..<count {
        c.saveGState()
        c.rotate(by: -CGFloat(i) * 2 * .pi / CGFloat(count))
        let major = compact || i % 3 == 0
        let height: CGFloat = compact ? 54 : major ? 44 : 22
        let width: CGFloat = compact ? 26 : major ? 15 : 9
        c.setFillColor(major ? color(0xeae6dc) : color(0xa3a1a0))
        c.addPath(CGPath(roundedRect: CGRect(x: -width / 2, y: 338-height, width: width, height: height),
                         cornerWidth: width/3, cornerHeight: width/3, transform: nil))
        c.fillPath()
        c.restoreGState()
    }
    let index: CGFloat = compact ? 48 : 36
    c.setLineJoin(.round)
    c.move(to: CGPoint(x: -index, y: 338))
    c.addLine(to: CGPoint(x: index, y: 338))
    c.addLine(to: CGPoint(x: 0, y: 281))
    c.closePath()
    c.setLineWidth(9)
    c.setFillColor(color(0xffa040))
    c.setStrokeColor(color(0xffa040))
    c.drawPath(using: .fillStroke)

    let r: CGFloat = compact ? 247 : 250
    let orb = CGRect(x: -r, y: -r, width: 2*r, height: 2*r)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 6*w, height: -14*w), blur: w*24, color: color(0x000000, 0.54))
    c.setFillColor(color(0x120e0d))
    c.fillEllipse(in: orb)
    c.restoreGState()

    c.saveGState()
    c.addEllipse(in: orb)
    c.clip()
    c.drawRadialGradient(gradient([(0, color(0x171216)), (0.42, color(0x221a1a)), (0.72, color(0x4d2e23)),
                                   (0.9, color(0x9d5731)), (1, color(0xf8a455))]),
                         startCenter: CGPoint(x: -18,y: 30), startRadius: 0,
                         endCenter: CGPoint(x: -16,y: 22), endRadius: r+34, options: [.drawsAfterEndLocation])

    c.saveGState()
    c.move(to: CGPoint(x: 0, y: r))
    c.addCurve(to: CGPoint(x: 0, y: -r),
               control1: CGPoint(x: 45, y: r*0.72), control2: CGPoint(x: 45, y: -r*0.72))
    c.addLine(to: CGPoint(x: -r, y: -r))
    c.addLine(to: CGPoint(x: -r, y: r))
    c.closePath()
    c.clip()
    c.drawRadialGradient(gradient([(0, color(0xfffdf3)), (0.25, color(0xfff5d7)), (0.57, color(0xffd391)),
                                   (0.83, color(0xff9d45)), (1, color(0xed7024))]),
                         startCenter: CGPoint(x: -151, y: 104), startRadius: 5,
                         endCenter: CGPoint(x: -216, y: 132), endRadius: 443, options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.restoreGState()
    c.setLineWidth(compact ? 12 : 5)
    c.setStrokeColor(color(0xffdb9d, 0.5))
    c.strokeEllipse(in: orb)
    c.restoreGState()
}

private func icon(_ size: Int) -> CGImage {
    let samples = size <= 128 ? 8 : 2
    let n = size * samples
    func buffer(_ side: Int) -> CGContext {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    let ctx = buffer(n)
    ctx.scaleBy(x: CGFloat(samples), y: CGFloat(samples))
    draw(ctx, size: size)
    let downsample = buffer(size)
    downsample.interpolationQuality = .high
    downsample.draw(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
    return downsample.makeImage()!
}

private func build() throws {
    let sizes = [512, 256, 128, 32, 16]
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.icns.identifier as CFString, sizes.count * 2, nil)!
    for dim in sizes {
        for scale in [2, 1] {
            let dpi = 72 * scale
            let options = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
            CGImageDestinationAddImage(dest, icon(dim * scale), options)
        }
    }
    precondition(CGImageDestinationFinalize(dest))
    let source = CGImageSourceCreateWithData(data, nil)!
    precondition(CGImageSourceGetCount(source) == sizes.count * 2)
    try data.write(to: URL(fileURLWithPath: "Studio.icns"), options: .atomic)
}

try build()
