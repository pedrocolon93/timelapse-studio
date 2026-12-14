import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import TimelapseCore

final class TempFolder {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "tl-\(UUID().uuidString)", directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

enum Fixture {
    typealias RGB = (Double, Double, Double)

    /// 16-bit image whose colour is given in linear sRGB per normalized (x, y), y down.
    static func image(_ w: Int = 96, _ h: Int = 64, space: CFString = CGColorSpace.sRGB,
                      _ color: (Double, Double) -> RGB) -> CGImage {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        var px = [Float](repeating: 1, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let c = color((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h)), i = (y * w + x) * 4
            px[i] = Float(c.0); px[i + 1] = Float(c.1); px[i + 2] = Float(c.2)
        } }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let data = px.withUnsafeBytes { Data($0) }
        let src = CGImage(width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: w * 16, space: linear,
                          bitmapInfo: CGBitmapInfo(rawValue: info), provider: CGDataProvider(data: data as CFData)!,
                          decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: 0, space: CGColorSpace(name: space)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    static func gray(_ v: Double, _ w: Int = 96, _ h: Int = 64) -> CGImage { image(w, h) { _, _ in (v, v, v) } }

    @discardableResult
    static func write(_ image: CGImage, _ name: String, in folder: TempFolder, at seconds: Double? = nil, orientation: Int = 1) -> URL {
        let url = folder.url.appending(path: name)
        let type: UTType = name.hasSuffix("tif") ? .tiff : .jpeg
        let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.98]
        if let seconds {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            props[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: f.string(from: Date(timeIntervalSince1970: 1_700_000_000 + seconds.rounded(.down)))]
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
        return url
    }

    /// A bare uncompressed RGB16 TIFF, holding the same pixels as `profileFrom`.
    static func rgb16TIFF(_ w: Int, _ h: Int, bigEndian: Bool, profileFrom image: CGImage) -> Data {
        func b(_ v: Int, _ n: Int) -> [UInt8] { let a = (0..<n).map { UInt8(v >> (8 * (n - 1 - $0)) & 255) }; return bigEndian ? a : a.reversed() }
        let src = image.dataProvider!.data! as Data
        var pixels: [UInt8] = []
        for y in 0..<h { for x in 0..<w { for c in 0..<3 {
            let i = y * image.bytesPerRow + x * 8 + c * 2
            pixels += b(Int(src[i]) | Int(src[i + 1]) << 8, 2)
        } } }
        let entries: [(Int, Int, Int, Int)] = [(256, 4, 1, w), (257, 4, 1, h), (258, 3, 3, 8), (259, 3, 1, 1), (262, 3, 1, 2),
                                               (273, 4, 1, 14), (277, 3, 1, 3), (278, 4, 1, h), (279, 4, 1, pixels.count), (284, 3, 1, 1)]
        var d = Data((bigEndian ? [0x4D, 0x4D] : [0x49, 0x49]) + b(42, 2) + b(14 + pixels.count, 4) + b(16, 2) + b(16, 2) + b(16, 2) + pixels)
        d += b(entries.count, 2)
        for (tag, type, n, v) in entries { d += b(tag, 2) + b(type, 2) + b(n, 4) + (type == 3 && n == 1 ? b(v, 2) + [0, 0] : b(v, 4)) }
        return d + Data([0, 0, 0, 0])
    }
}
