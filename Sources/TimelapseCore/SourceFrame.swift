import CryptoKit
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
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
