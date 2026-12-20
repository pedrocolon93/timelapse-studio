import AVFoundation
import CoreImage
import Foundation
import VideoToolbox

/// How far an export has got, and how fast it is going.
public struct ExportProgress: Sendable {
    public var completed: Int
    public var total: Int
    public var fps: Double
    public var remaining: TimeInterval

    public init(completed: Int, total: Int, fps: Double, remaining: TimeInterval) {
        (self.completed, self.total, self.fps, self.remaining) = (completed, total, fps, remaining)
    }
}

/// Writes the trimmed sequence to a movie.
///
/// Workers decode and render several frames at once, straight into the video encoder's own
/// buffers. One writer hands them over in order. Nothing is written to disk except the movie.
public final class Exporter: @unchecked Sendable {
    private let timeline: Timeline
    private let destination: URL
    private let renderer: FrameRenderer
    private let lock = NSLock()
    private var cancelled = false

    public init(timeline: Timeline, destination: URL, renderer: FrameRenderer = FrameRenderer()) {
        self.timeline = timeline; self.destination = destination; self.renderer = renderer
    }

    public func cancel() { lock.withLock { cancelled = true } }
    private var isCancelled: Bool { lock.withLock { cancelled } }

    public static func estimatedBytes(settings: ProjectSettings, frameCount: Int) -> Int {
        Int(settings.codec.bitRate(settings.output, fps: settings.fps) / 8 * Double(frameCount) / Double(settings.fps))
    }

    /// Blocks until the movie is finished. Call it off the main thread.
    public func run(progress: ((ExportProgress) -> Void)? = nil) throws {
        let settings = timeline.settings, frames = Array(timeline.frames[timeline.range])
        guard !frames.isEmpty else { throw TimelapseError.empty }
        guard settings.codec.supports(settings.output) else {
            throw TimelapseError.encoder("\(settings.codec.name) can’t go above 4096 pixels. Choose HEVC or ProRes for \(settings.output.name).")
        }
        let missing = frames.filter { !FileManager.default.fileExists(atPath: $0.url.path) }.map(\.name)
        guard missing.isEmpty else { throw TimelapseError.missing(missing) }
        let folder = destination.deletingLastPathComponent(), needed = Exporter.estimatedBytes(settings: settings, frameCount: frames.count)
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free > 0, Int(free) < needed { throw TimelapseError.diskFull(needed: needed, free: Int(free)) }

        // Written under a temporary name, so a failed export never damages an existing movie.
        Exporter.removeLeftovers(in: folder)
        let partial = folder.appending(path: "\(Exporter.partialPrefix)\(UUID().uuidString).\(settings.codec.fileExtension)")
        defer { try? FileManager.default.removeItem(at: partial) }
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Exporting a timelapse")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        try write(frames, to: partial, settings: settings, progress: progress)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: destination)
        }
    }

    private static let partialPrefix = ".timelapse-partial-"

    /// Hidden partial movies stay behind only after a crash, and can be huge. One still being written has a recent date.
    private static func removeLeftovers(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix(partialPrefix) {
            let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let date, date.timeIntervalSinceNow < -300 { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func write(_ frames: [SourceFrame], to url: URL, settings: ProjectSettings, progress: ((ExportProgress) -> Void)?) throws {
        let size = settings.output
        let writer = try AVAssetWriter(outputURL: url, fileType: settings.codec.fileExtension == "mov" ? .mov : .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings.codec.videoSettings(size, fps: settings.fps))
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = CMTimeScale(settings.fps * 100)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: settings.codec.pixelFormat,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(input) else { throw TimelapseError.encoder("This format isn’t supported on this Mac.") }
        writer.add(input)
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else {
            throw TimelapseError.encoder(writer.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: .zero)

        // One decode size for the whole shot. Switching part-way through a zoom would show as a jump in sharpness.
        let first = timeline.range.lowerBound
        let tightest = frames.indices.map { timeline.parameters(at: first + $0).crop.width }.min() ?? 1
        let minWidth = Int((Double(size.width) / Double(tightest)).rounded(.up))

        let queue = OrderedWork(count: frames.count, limit: Exporter.workerCount(frames, minWidth: minWidth)) { [timeline, renderer] i in
            let image = try ImageLoader.full(frames[i], minWidth: minWidth)
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw TimelapseError.encoder("Not enough memory.")
            }
            let out = renderer.output(image, timeline.parameters(at: first + i), size: CGSize(width: size.width, height: size.height))
            try renderer.render(out, to: buffer)
            return buffer
        }
        var finished = false
        defer {
            queue.stop()
            if !finished { writer.cancelWriting() }
        }

        var meter = SpeedMeter(total: frames.count)
        for i in frames.indices {
            let buffer = try queue.next(isCancelled: { self.isCancelled })
            while !input.isReadyForMoreMediaData {
                if isCancelled { throw TimelapseError.cancelled }
                if writer.status != .writing { break }
                usleep(500)
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(settings.fps))) else {
                throw TimelapseError.encoder(writer.error?.localizedDescription ?? "")
            }
            if let p = meter.tick() { progress?(p) }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: CMTimeScale(settings.fps)))
        let wait = DispatchSemaphore(value: 0)
        writer.finishWriting { wait.signal() }
        wait.wait()
        guard writer.status == .completed else { throw TimelapseError.encoder(writer.error?.localizedDescription ?? "") }
        finished = true
        if isCancelled { throw TimelapseError.cancelled }
    }

    /// As many frames at once as the Mac has cores, but never more than a quarter of its memory.
    static func workerCount(_ frames: [SourceFrame], minWidth: Int) -> Int {
        let largest = frames.map { f -> Int in
            let jpeg = ImageLoader.isJPEG(f)
            let factor = jpeg ? ImageLoader.reduction(f, minWidth: minWidth) ?? 1 : 1
            return (f.width / factor) * (f.height / factor) * (jpeg ? 4 : 8)
        }.max() ?? 1
        // Each photo is held decoded, as a texture, and in part as scaled copies.
        let budget = Int(ProcessInfo.processInfo.physicalMemory / 4) / (largest * 3)
        return max(2, min(ProcessInfo.processInfo.activeProcessorCount, budget))
    }
}

/// Runs work on several threads and returns the results in order, keeping at most `limit` unclaimed.
final class OrderedWork<Output>: @unchecked Sendable {
    private let condition = NSCondition()
    private let count: Int, limit: Int
    private let work: (Int) throws -> Output
    private var results: [Int: Result<Output, Error>] = [:]
    private var started = 0, claimed = 0, running: Int, stopped = false

    init(count: Int, limit: Int, work: @escaping (Int) throws -> Output) {
        self.count = count; self.limit = limit; self.work = work
        running = min(count, limit)
        for _ in 0..<running {
            let t = Thread { self.loop() }
            t.qualityOfService = .userInitiated
            t.stackSize = 4 << 20
            t.start()
        }
    }

    private func loop() {
        while true {
            condition.lock()
            while !stopped, started < count, started - claimed >= limit { condition.wait() }
            guard !stopped, started < count else {
                running -= 1
                condition.broadcast(); condition.unlock()
                return
            }
            let i = started
            started += 1
            condition.unlock()
            let result = autoreleasepool { Result { try work(i) } }
            condition.lock()
            results[i] = result
            condition.broadcast(); condition.unlock()
        }
    }

    func next(isCancelled: () -> Bool) throws -> Output {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if isCancelled() { throw TimelapseError.cancelled }
            if let r = results.removeValue(forKey: claimed) {
                claimed += 1
                condition.broadcast()
                return try r.get()
            }
            condition.wait(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    /// Returns once no worker is still running.
    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        while running > 0 { condition.wait() }
        results = [:]
        condition.unlock()
    }
}

private struct SpeedMeter {
    let total: Int
    private var done = 0
    private var samples: [(time: Double, done: Int)]
    private var lastReport = 0.0

    init(total: Int) { self.total = total; samples = [(ProcessInfo.processInfo.systemUptime, 0)] }

    /// Speed over the last few seconds, reported about ten times a second.
    mutating func tick() -> ExportProgress? {
        done += 1
        let now = ProcessInfo.processInfo.systemUptime
        guard done == total || now - lastReport > 0.1 else { return nil }
        lastReport = now
        samples.append((now, done))
        while samples.count > 2, now - samples[0].time > 3 { samples.removeFirst() }
        let fps = Double(done - samples[0].done) / max(1e-6, now - samples[0].time)
        return ExportProgress(completed: done, total: total, fps: fps, remaining: Double(total - done) / max(0.01, fps))
    }
}

extension Codec {
    var pixelFormat: OSType {
        switch self {
        case .proRes422HQ: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        case .proRes4444: kCVPixelFormatType_64RGBAHalf
        case .hevc10: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        case .h264: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
    }

    func videoSettings(_ size: OutputSize, fps: Int) -> [String: Any] {
        let type: AVVideoCodecType = switch self {
        case .proRes422HQ: .proRes422HQ
        case .proRes4444: .proRes4444
        case .hevc10: .hevc
        case .h264: .h264
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: type, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        if self == .hevc10 || self == .h264 {
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: Int(bitRate(size, fps: fps)),
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: self == .hevc10 ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any]
        }
        return settings
    }
}
