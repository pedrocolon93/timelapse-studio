import AppKit
import CoreImage
import TimelapseCore

/// Decoded playback copies, kept in memory around the playhead.
final class ProxyCache: @unchecked Sendable {
    /// Boxes a CGImage, since NSCache only holds objects.
    private final class Entry { let image: CGImage; init(_ i: CGImage) { image = i } }
    private let cache = NSCache<NSString, Entry>()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var waiting: [String: [(CGImage?) -> Void]] = [:]
    private let analyzer: Analyzer

    init(analyzer: Analyzer) {
        self.analyzer = analyzer
        cache.totalCostLimit = Int(min(ProcessInfo.processInfo.physicalMemory / 16, 3 << 30))
        queue.maxConcurrentOperationCount = 6
        queue.qualityOfService = .userInitiated
    }

    /// The playback copy if it is already in memory.
    func cached(_ frame: SourceFrame) -> CGImage? { cache.object(forKey: frame.cacheKey as NSString)?.image }

    /// `done` is called on a background thread.
    func load(_ frame: SourceFrame, urgent: Bool = true, done: ((CGImage?) -> Void)? = nil) {
        if let hit = cached(frame) { done?(hit); return }
        let key = frame.cacheKey
        let alreadyQueued = lock.withLock { () -> Bool in
            let queued = waiting[key] != nil
            waiting[key, default: []].append(contentsOf: done.map { [$0] } ?? [])
            return queued
        }
        if alreadyQueued { return }
        let op = BlockOperation { [self] in
            let image = autoreleasepool {
                ImageLoader.decoded(analyzer.proxyURL(for: frame)) ?? ImageLoader.thumbnail(frame.url, longEdge: Analyzer.proxyLongEdge)
            }
            if let image { cache.setObject(Entry(image), forKey: key as NSString, cost: image.bytesPerRow * image.height) }
            let callbacks = lock.withLock { waiting.removeValue(forKey: key) ?? [] }
            callbacks.forEach { $0(image) }
        }
        op.queuePriority = urgent ? .veryHigh : .normal
        queue.addOperation(op)
    }

    /// Small pictures for the filmstrip and project list.
    private let thumbs = NSCache<NSString, NSImage>()
    /// A small picture of `url`, or of `fallback` if that can't be read, cached under `key`.
    func thumbnail(key: String, url: URL, fallback: URL?) async -> NSImage? {
        if let hit = thumbs.object(forKey: key as NSString) { return hit }
        return await withCheckedContinuation { c in
            queue.addOperation { [self] in
                let cg = autoreleasepool { ImageLoader.thumbnail(url, longEdge: 320) ?? fallback.flatMap { ImageLoader.thumbnail($0, longEdge: 320) } }
                let image = cg.map { NSImage(cgImage: $0, size: .zero) }
                if let image { thumbs.setObject(image, forKey: key as NSString) }
                c.resume(returning: image)
            }
        }
    }
    /// A small picture of a frame, from its proxy if there is one.
    func thumbnail(for frame: SourceFrame) async -> NSImage? {
        await thumbnail(key: frame.cacheKey, url: analyzer.proxyURL(for: frame), fallback: frame.url)
    }
}
