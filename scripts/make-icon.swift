// Draws the app icon: a sun's path over a ridge. Usage: swift make-icon.swift <out.iconset>
import AppKit
let out = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let s = CGFloat(px) / 1024, space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: s, y: s)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)); c.clip()
    func rgb(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [rgb(0x141A3A), rgb(0x4A3A6B), rgb(0xE8743B), rgb(0xFFB347)] as CFArray, locations: [0, 0.4, 0.75, 1])!, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 330), options: .drawsAfterEndLocation)
    for i in 0..<5 { // the sun, frame by frame
        let t = CGFloat(i) / 4, x = 250 + 420 * t, y = 720 - 270 * t * t, r: CGFloat = 46 + 34 * t
        c.setFillColor(rgb(0xFFE2A8, 0.18 + 0.82 * t * t)); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    for (color, pts) in [(0x3B2B52, [(100, 400), (300, 520), (430, 410), (610, 560), (760, 430), (924, 520)]), (0x15142B, [(100, 300), (260, 350), (420, 270), (560, 400), (700, 290), (924, 380)])] {
        c.move(to: CGPoint(x: 100, y: 100)); for p in pts { c.addLine(to: CGPoint(x: p.0, y: p.1)) }; c.addLine(to: CGPoint(x: 924, y: 100)); c.closePath()
        c.setFillColor(rgb(color)); c.fillPath()
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] { for k in [1, 2] {
    try draw(size * k).write(to: out.appending(path: "icon_\(size)x\(size)\(k == 2 ? "@2x" : "").png"))
} }
