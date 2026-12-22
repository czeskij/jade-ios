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
    if icon {
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [color(0x103f3a), color(0x041c25)] as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 80, y: 100), options: [.drawsAfterEndLocation])
        c.translateBy(x: 12, y: 12)
        c.scaleBy(x: 0.76, y: 0.76)
    }
    func facet(_ rgb: Int, _ points: [(Int, Int)]) {
        c.beginPath()
        c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        c.closePath()
        c.setFillColor(color(rgb))
        c.setStrokeColor(color(rgb))
        c.setLineWidth(0.35)
        c.drawPath(using: .fillStroke)
    }
    let top = (50, 1), a = (20, 11), b = (6, 40), d = (50, 99), e = (94, 40), f = (80, 11)
    let l = (26, 40), r = (74, 40), u = (50, 16), v = (50, 62)
    facet(0x11a67d, [top,a,b,d,e,f])
    facet(0x99ffce, [a,top,u,l])
    facet(0x4ee6af, [top,f,r,u])
    facet(0x36d49d, [a,b,l])
    facet(0x079977, [f,e,r])
    facet(0x00826b, [l,u,r,v])
    facet(0x05ac83, [b,d,l])
    facet(0x006552, [e,d,r])
    facet(0x5ef2b7, [l,v,d])
    facet(0x23c597, [r,v,d])
    c.setFillColor(color(0xe4fff3))
    c.fillEllipse(in: CGRect(x: 36, y: 25, width: 28, height: 28))
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
try draw(size: 1024, icon: true, path: "Jade/Assets.xcassets/AppIcon.appiconset/Jade.png")
try draw(size: 240, icon: false, path: "Jade/Assets.xcassets/Gem.imageset/Gem.png")
