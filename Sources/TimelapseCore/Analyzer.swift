import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Measures each photo's brightness and makes a small copy for smooth playback.
/// Both are cached per file, so only new or re-exported photos cost anything.
public final class Analyzer: @unchecked Sendable {
    public static let proxyLongEdge = 1600

    private let directory: URL
    private let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false,
    ])
    private let lock = NSLock()
    private var measured: [String: Double]
    private var indexURL: URL { directory.appending(path: "luminance.json") }

    public init(cacheDirectory: URL) {
        directory = cacheDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let index = directory.appending(path: "luminance.json")
        measured = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: index))) ?? [:]
    }

    public func proxyURL(for frame: SourceFrame) -> URL { directory.appending(path: frame.cacheKey + ".jpg") }

    public func cachedLuminance(for frame: SourceFrame) -> Double? {
        let value = lock.withLock { measured[frame.cacheKey] }
        return value != nil && FileManager.default.fileExists(atPath: proxyURL(for: frame).path) ? value : nil
    }

    public struct Result: Sendable {
        /// Linear brightness 0...1 by file name.
        public var luminance: [String: Double] = [:]
        public var failed: [String] = []
        /// How many photos had to be decoded.
        public var decoded = 0
    }

    /// Blocks until done. Call it off the main thread.
    public func analyze(_ frames: [SourceFrame], progress: ((Int, Int) -> Void)? = nil,
                        isCancelled: @escaping () -> Bool = { false }) -> Result {
        var result = Result()
        var pending: [SourceFrame] = []
        for f in frames {
            if let v = cachedLuminance(for: f) { result.luminance[f.name] = v } else { pending.append(f) }
        }
        let total = frames.count
        progress?(total - pending.count, total)
        guard !pending.isEmpty else { return result }

        let resultLock = NSLock()
        var done = total - pending.count
        DispatchQueue.concurrentPerform(iterations: pending.count) { i in
            if isCancelled() { return }
            let value = autoreleasepool { measure(pending[i]) }
            resultLock.withLock {
                if let value { result.luminance[pending[i].name] = value; result.decoded += 1 } else { result.failed.append(pending[i].name) }
                done += 1
                progress?(done, total)
            }
        }
        lock.withLock {
            for f in pending { if let v = result.luminance[f.name] { measured[f.cacheKey] = v } }
            try? JSONEncoder().encode(measured).write(to: indexURL, options: .atomic)
        }
        result.failed.sort(by: FolderScanner.naturalOrder)
        return result
    }

    private func measure(_ frame: SourceFrame) -> Double? {
        guard let image = ImageLoader.thumbnail(frame.url, longEdge: Analyzer.proxyLongEdge) else { return nil }
        let c = average(image), y = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        guard y.isFinite, write(image, to: proxyURL(for: frame)) else { return nil }
        return max(0, y)
    }

    /// Mean linear red, green and blue.
    private func average(_ image: CGImage) -> SIMD3<Double> {
        let ci = CIImage(cgImage: image)
        let average = ci.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: ci.extent)])
        var px = [Float](repeating: 0, count: 4)
        context.render(average, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
        return SIMD3(Double(px[0]), Double(px[1]), Double(px[2]))
    }

    /// Mean colour of each photo, read from the playback copies. Blocks until done; photos not analyzed yet are nil.
    public func averageColours(_ frames: [SourceFrame]) -> [SIMD3<Double>?] {
        var out = [SIMD3<Double>?](repeating: nil, count: frames.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: frames.count) { i in
            let c = autoreleasepool { ImageLoader.decoded(proxyURL(for: frames[i])).map(average) }
            lock.withLock { out[i] = c }
        }
        return out
    }

    private func write(_ image: CGImage, to url: URL) -> Bool {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest) && (try? (data as Data).write(to: url, options: .atomic)) != nil
    }

    /// Removes playback copies that have not been touched for a while.
    public func prune(olderThan days: Int = 60) {
        let cutoff = Date.now.addingTimeInterval(-Double(days) * 86400)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentAccessDateKey])) ?? []
        for url in files where url.pathExtension == "jpg" {
            if let used = try? url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate, used < cutoff {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
