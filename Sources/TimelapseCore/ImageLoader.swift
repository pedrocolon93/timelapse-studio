import CoreImage
import Foundation
import ImageIO

/// Decodes photos quickly, upright and in their own colour space.
public enum ImageLoader {
    /// Decodes on the calling thread and returns the photo upright.
    ///
    /// JPEGs can be decoded at 1/2, 1/4 or 1/8 size far faster than in full. That is used
    /// only while the result is still at least `minWidth` pixels wide.
    public static func full(_ frame: SourceFrame, minWidth: Int = .max) throws -> CIImage {
        guard let file = try? Data(contentsOf: frame.url, options: .alwaysMapped), FileIntegrity.looksComplete(file),
              let source = CGImageSourceCreateWithData(file as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw TimelapseError.unreadable(frame.name) }
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if isJPEG(frame), let factor = reduction(frame, minWidth: minWidth) { options[kCGImageSourceSubsampleFactor] = factor }
        guard let lazy = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
        else { throw TimelapseError.unreadable(frame.name) }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up

        if let space = lazy.colorSpace, space.model == .rgb, let plain = TIFFReader.image(file, colorSpace: space) {
            return plain.oriented(orientation)
        }
        guard let image = decodeNow(lazy) else { throw TimelapseError.unreadable(frame.name) }
        return CIImage(cgImage: image).oriented(orientation)
    }

    /// Asking the provider for the pixels decodes on the calling thread. The documented way,
    /// kCGImageSourceShouldCacheImmediately, sends every image in the app through one internal
    /// queue, which made exports 5 to 10 times slower.
    private static func decodeNow(_ lazy: CGImage) -> CGImage? {
        guard let pixels = lazy.dataProvider?.data, CFDataGetLength(pixels) >= lazy.bytesPerRow * (lazy.height - 1) + lazy.width * lazy.bitsPerPixel / 8,
              let space = lazy.colorSpace, let provider = CGDataProvider(data: pixels) else { return nil }
        return CGImage(width: lazy.width, height: lazy.height, bitsPerComponent: lazy.bitsPerComponent, bitsPerPixel: lazy.bitsPerPixel,
                       bytesPerRow: lazy.bytesPerRow, space: space, bitmapInfo: lazy.bitmapInfo, provider: provider,
                       decode: lazy.decode, shouldInterpolate: true, intent: lazy.renderingIntent)
    }

    static func isJPEG(_ frame: SourceFrame) -> Bool { ["jpg", "jpeg"].contains(frame.url.pathExtension.lowercased()) }

    /// How much smaller a JPEG can be decoded and still be `minWidth` wide.
    static func reduction(_ frame: SourceFrame, minWidth: Int) -> Int? { [8, 4, 2].first { frame.width / $0 >= minWidth } }

    public static func thumbnail(_ url: URL, longEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        // "Always" ignores the embedded thumbnail, which can be tiny or out of date.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
        ] as CFDictionary)
    }

    public static func decoded(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let lazy = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return decodeNow(lazy)
    }
}
