import CoreImage
import Foundation
import ImageIO

public enum TimelapseError: LocalizedError, Equatable {
    case unreadable(String)
    case missing([String])
    case encoder(String)
    case diskFull(needed: Int, free: Int)
    case empty
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): "“\(name)” can’t be read. Export it again from Lightroom, or leave it out of the sequence."
        case .missing(let names):
            names.count == 1 ? "“\(names[0])” is no longer in the folder."
                : "\(names.count) photos are no longer in the folder, starting with “\(names[0])”."
        case .encoder(let reason): "The video couldn’t be written. \(reason)"
        case .diskFull(let needed, let free):
            "This export needs about \(needed.formatted(.byteCount(style: .file))), but only \(free.formatted(.byteCount(style: .file))) is free."
        case .empty: "There are no photos to export."
        case .cancelled: "Export cancelled."
        }
    }
}

public enum ImageLoader {
    /// Decodes on the calling thread and returns the photo upright.
    ///
    /// JPEGs can be decoded at 1/2, 1/4 or 1/8 size far faster than in full. That is used
    /// only while the result is still at least `minWidth` pixels wide.
    public static func full(_ frame: SourceFrame, minWidth: Int = .max) throws -> CIImage {
        let size = (try? FileManager.default.attributesOfItem(atPath: frame.url.path)[.size] as? Int) ?? 0
        guard size > 0, FileIntegrity.looksComplete(frame.url, size: size),
              let source = CGImageSourceCreateWithURL(frame.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw TimelapseError.unreadable(frame.name) }
        var options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        if ["jpg", "jpeg"].contains(frame.url.pathExtension.lowercased()),
           let factor = [8, 4, 2].first(where: { frame.width / $0 >= minWidth }) {
            options[kCGImageSourceSubsampleFactor] = factor
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
        else { throw TimelapseError.unreadable(frame.name) }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        return CIImage(cgImage: image).oriented(CGImagePropertyOrientation(rawValue: raw) ?? .up)
    }

    static func thumbnail(_ url: URL, longEdge: Int) -> CGImage? {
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
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
