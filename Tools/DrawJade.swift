// Run from the project root with swift Tools/DrawJade.swift.
import AppKit

func draw(size: Int, icon: Bool, path: String) throws {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: (icon ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    func color(_ rgb: Int) -> CGColor {
        CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    c.translateBy(x: 0, y: CGFloat(size))
    c.scaleBy(x: CGFloat(size) / 100, y: -CGFloat(size) / 100)
    // A jade tram with a rounded body, bright destination sign and curved tracks.
    let night = 0x073732
    let body = icon ? 0x68ebbc : 0x0ead82
    let glass = 0x073c39
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ fill: Int) {
        c.setFillColor(color(fill))
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                         cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.fillPath()
    }
    if icon {
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [color(0x086453), color(night)] as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 50, y: 100), options: [.drawsAfterEndLocation])
        c.translateBy(x: 10, y: 10)
        c.scaleBy(x: 0.8, y: 0.8)
    }
    c.setLineCap(.round)
    c.setLineWidth(7)
    c.setStrokeColor(color(body))
    for x: CGFloat in [38, 74] {
        c.move(to: CGPoint(x: x, y: 74))
        c.addCurve(to: CGPoint(x: x - 19, y: 96), control1: CGPoint(x: x, y: 87),
                   control2: CGPoint(x: x - 8, y: 92))
        c.strokePath()
    }
    box(10, 4, 80, 76, 22, body)
    box(35, 11, 30, 7, 3.5, glass)
    box(18, 24, 64, 32, 10, glass)
    c.saveGState()
    c.addPath(CGPath(roundedRect: CGRect(x: 18, y: 24, width: 64, height: 32),
                     cornerWidth: 10, cornerHeight: 10, transform: nil))
    c.clip()
    c.setLineWidth(11)
    c.setStrokeColor(color(0x20635a))
    c.move(to: CGPoint(x: 58, y: 19))
    c.addLine(to: CGPoint(x: 31, y: 61))
    c.strokePath()
    c.restoreGState()
    for x: CGFloat in [23, 67] { box(x, 62, 10, 10, 5, 0xffe379) }
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
try draw(size: 1024, icon: true, path: "Jade/Assets.xcassets/AppIcon.appiconset/Jade.png")
try draw(size: 240, icon: false, path: "Jade/Assets.xcassets/Gem.imageset/Gem.png")
