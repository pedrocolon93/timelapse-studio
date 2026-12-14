import Foundation
import ImageIO

public struct Gap: Codable, Equatable, Sendable {
    public var afterFrame: String
    public var missing: Int
}

public struct ScanResult: Sendable {
    public var frames: [SourceFrame] = []
    public var gaps: [Gap] = []
    /// Photos that are byte-for-byte the same as the one before them.
    public var duplicates: [String] = []
    /// Photos whose size differs from most of the sequence.
    public var mismatched: [String] = []
    public var unreadable: [String] = []
    public var interval: TimeInterval?
}

public enum FolderScanner {
    public static let extensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "heic", "heif", "png"]

    /// Reads only file headers, so thousands of photos scan in a moment.
    public static func scan(_ folder: URL, progress: ((Int, Int) -> Void)? = nil) throws -> ScanResult {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }

        var found = [SourceFrame?](repeating: nil, count: urls.count)
        let lock = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let frame = autoreleasepool { read(urls[i]) }
            lock.withLock {
                found[i] = frame
                done += 1
                if done % 25 == 0 || done == urls.count { progress?(done, urls.count) }
            }
        }

        var result = ScanResult()
        result.unreadable = zip(urls, found).filter { $0.1 == nil }.map(\.0.lastPathComponent).sorted(by: naturalOrder)
        result.frames = sorted(found.compactMap { $0 })
        findGaps(&result)
        findDuplicates(&result)
        findMismatched(&result)
        return result
    }

    static func naturalOrder(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    private static func sorted(_ frames: [SourceFrame]) -> [SourceFrame] {
        let useDates = frames.allSatisfy { $0.captureDate != nil }
        return frames.sorted { a, b in
            if useDates, let x = a.captureDate, let y = b.captureDate, x != y { return x < y }
            return naturalOrder(a.name, b.name)
        }
    }

    private static func read(_ url: URL) -> SourceFrame? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, size > 0, let modified = values.contentModificationDate,
              FileIntegrity.looksComplete(url, size: size),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var w = props[kCGImagePropertyPixelWidth] as? Int, var h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) { swap(&w, &h) }
        return SourceFrame(url: url, captureDate: captureDate(props), width: w, height: h, fileSize: size, modified: modified)
    }

    private static func captureDate(_ props: [CFString: Any]) -> Date? {
        guard let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count >= 6, parts[0] > 0 else { return nil }
        // Only differences matter, so treat the camera's clock as UTC.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                      hour: parts[3], minute: parts[4], second: parts[5]))
        let sub = (exif[kCGImagePropertyExifSubsecTimeOriginal] as? String).flatMap { Double("0." + $0.filter(\.isNumber)) }
        return date?.addingTimeInterval(sub ?? 0)
    }

    private static func findGaps(_ r: inout ScanResult) {
        let dates = r.frames.compactMap(\.captureDate)
        guard dates.count == r.frames.count, dates.count >= 3 else { return }
        let steps = zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) }
        let median = steps.sorted()[steps.count / 2]
        guard median > 0 else { return }
        r.interval = median
        // Cameras often record whole seconds only, which shifts a step by up to one second.
        let wholeSeconds = dates.allSatisfy { $0.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0 }
        for (i, step) in steps.enumerated() where step > median * 1.5 && (!wholeSeconds || step - median > 1) {
            r.gaps.append(Gap(afterFrame: r.frames[i].name, missing: max(1, Int((step / median).rounded()) - 1)))
        }
    }

    private static func findDuplicates(_ r: inout ScanResult) {
        for (a, b) in zip(r.frames, r.frames.dropFirst()) where a.fileSize == b.fileSize && a.captureDate == b.captureDate {
            guard let x = try? Data(contentsOf: a.url, options: .alwaysMapped),
                  let y = try? Data(contentsOf: b.url, options: .alwaysMapped) else { continue }
            if x == y { r.duplicates.append(b.name) }
        }
    }

    private static func findMismatched(_ r: inout ScanResult) {
        let groups = Dictionary(grouping: r.frames) { "\($0.width)x\($0.height)" }
        guard groups.count > 1, let main = groups.max(by: { $0.value.count < $1.value.count })?.key else { return }
        r.mismatched = r.frames.filter { "\($0.width)x\($0.height)" != main }.map(\.name)
    }
}

/// Catches photos that are still being written. ImageIO opens a half-written JPEG
/// without complaint and fills the rest with grey, so it has to be checked here.
enum FileIntegrity {
    static func looksComplete(_ url: URL, size: Int) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        func bytes(at offset: Int, count: Int) -> [UInt8] {
            guard offset >= 0, offset < size, (try? file.seek(toOffset: UInt64(offset))) != nil else { return [] }
            return (try? file.read(upToCount: min(count, size - offset))).flatMap { $0 }.map { [UInt8]($0) } ?? []
        }
        let head = bytes(at: 0, count: 8)
        guard head.count == 8 else { return false }
        if head[0] == 0xFF, head[1] == 0xD8 {
            let tail = bytes(at: max(0, size - 4096), count: 4096)
            return zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
        }
        if Array(head[0..<4]) == [0x89, 0x50, 0x4E, 0x47] {
            return String(decoding: bytes(at: max(0, size - 12), count: 12), as: UTF8.self).contains("IEND")
        }
        let little = head[0] == 0x49 && head[1] == 0x49
        guard little || (head[0] == 0x4D && head[1] == 0x4D) else { return true }

        func int(_ b: ArraySlice<UInt8>) -> Int { (little ? Array(b.reversed()) : Array(b)).reduce(0) { $0 << 8 | Int($1) } }
        guard int(head[2..<4]) == 42 else { return true } // BigTIFF: left to the decoder
        let ifd = int(head[4..<8])
        let countBytes = bytes(at: ifd, count: 2)
        guard countBytes.count == 2 else { return false }
        let entries = int(countBytes[0..<2])
        let table = bytes(at: ifd + 2, count: entries * 12)
        guard table.count == entries * 12 else { return false }
        // The last strip or tile must end inside the file.
        func lastValue(_ tag: Int) -> Int?? {
            for e in 0..<entries {
                let b = table[(e * 12)..<(e * 12 + 12)], s = b.startIndex
                guard int(b[s..<s + 2]) == tag else { continue }
                let width = int(b[s + 2..<s + 4]) == 3 ? 2 : 4, n = int(b[s + 4..<s + 8])
                guard n > 0 else { return .some(nil) }
                if n * width <= 4 { return int(b[(s + 8 + (n - 1) * width)..<(s + 8 + n * width)]) }
                let v = bytes(at: int(b[s + 8..<s + 12]) + (n - 1) * width, count: width)
                return v.count == width ? int(v[0..<width]) : .some(nil)
            }
            return nil
        }
        for (offsetTag, countTag) in [(273, 279), (324, 325)] {
            guard let offset = lastValue(offsetTag) else { continue }
            guard let offset, let count = lastValue(countTag), let count else { return false }
            return offset + count <= size
        }
        return true
    }
}
