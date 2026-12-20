#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// One photo in the source folder.
public struct SourceFrame: Codable, Hashable, Identifiable, Sendable {
    public var url: URL
    public var captureDate: Date?
    /// Pixel size as displayed, after EXIF orientation is applied.
    public var width: Int
    public var height: Int
    public var fileSize: Int
    public var modified: Date

    public var id: String { name }
    public var name: String { url.lastPathComponent }

    public init(url: URL, captureDate: Date?, width: Int, height: Int, fileSize: Int, modified: Date) {
        self.url = url
        self.captureDate = captureDate
        self.width = width
        self.height = height
        self.fileSize = fileSize
        self.modified = modified
    }

    /// Changes whenever the file is re-exported, so cached analysis is never stale.
    public var cacheKey: String {
        let text = "\(url.standardizedFileURL.path)|\(fileSize)|\(modified.timeIntervalSince1970)"
        #if canImport(CryptoKit)
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        #else
        // Two 64-bit FNV-1a hashes with different seeds. Only needs to be stable on one machine.
        func fnv(_ seed: UInt64) -> UInt64 { text.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100000001b3 } }
        return String(format: "%016llx%016llx", fnv(0xcbf29ce484222325), fnv(0x84222325cbf29ce4))
        #endif
    }
}
