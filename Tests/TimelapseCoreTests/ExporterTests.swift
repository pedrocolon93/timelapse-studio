import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import TimelapseCore

@Suite(.serialized) struct ExporterTests {
    let folder = TempFolder(), out = TempFolder()

    /// Each photo has its own brightness, so order can be checked.
    func timeline(_ n: Int = 24, codec: Codec = .hevc10, w: Int = 640, h: Int = 360, _ change: (inout ProjectSettings) -> Void = { _ in }) throws -> Timeline {
        for i in 0..<n {
            let v = 0.05 + 0.6 * Double(i) / Double(max(1, n - 1))
            Fixture.write(Fixture.image(800, 450) { x, _ in (v, v * 0.8, x < 0.5 ? v : v * 0.5) }, String(format: "%03d.jpg", i), in: folder)
        }
        var s = ProjectSettings()
        s.deflicker.enabled = false; s.codec = codec; s.output = OutputSize(name: "test", width: w, height: h); s.fps = 25
        change(&s)
        return Timeline(frames: try FolderScanner.scan(folder.url).frames, luminance: [:], settings: s)
    }

    func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: out.url.path) }

    /// Decodes to 16-bit RGB in the movie's own Rec.709 values.
    func decode(_ url: URL) async throws -> [[Double]] {
        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output); reader.startReading()
        var frames: [[Double]] = []
        while let sample = output.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(sample) {
            CVPixelBufferLockBaseAddress(b, .readOnly)
            let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self) + CVPixelBufferGetHeight(b) / 2 * CVPixelBufferGetBytesPerRow(b) + 40 * 4
            frames.append([Double(p[2]), Double(p[1]), Double(p[0])])
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
        }
        return frames
    }

    @Test func leftoversFromACrashAreRemoved() throws {
        let old = out.url.appending(path: ".timelapse-partial-old.mov"), active = out.url.appending(path: ".timelapse-partial-active.mov")
        try Data(count: 10).write(to: old); try Data(count: 10).write(to: active)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: old.path)
        try Exporter(timeline: timeline(4), destination: out.url.appending(path: "m.mp4")).run()
        #expect(Set(try files()) == [".timelapse-partial-active.mov", "m.mp4"])
    }

    /// Reads the movie the way QuickTime does, then compares it with the photo itself.
    @Test(arguments: Codec.allCases) func movieLooksLikeThePhotosInQuickTime(codec: Codec) async throws {
        let t = try timeline(8, codec: codec), url = out.url.appending(path: "c." + codec.fileExtension)
        try Exporter(timeline: t, destination: url).run { _ in }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        for i in 0..<8 {
            let image = try await generator.image(at: CMTime(value: Int64(i), timescale: 25)).image
            var p = [UInt8](repeating: 0, count: 640 * 360 * 4)
            CGContext(data: &p, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 2560, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: 640, height: 360))
            func sRGB(_ linear: Double) -> Double { 255 * (1.055 * pow(linear, 1 / 2.4) - 0.055) } // fixture values are linear
            let v = 0.05 + 0.6 * Double(i) / 7, at = 180 * 2560 + 40 * 4
            #expect(abs(Double(p[at]) - sRGB(v)) < 4 && abs(Double(p[at + 1]) - sRGB(v * 0.8)) < 4, "frame \(i): \(p[at]), \(p[at + 1]) for \(sRGB(v)), \(sRGB(v * 0.8))")
        }
    }

    @Test(arguments: Codec.allCases) func writesACorrectMovie(codec: Codec) async throws {
        let t = try timeline(codec: codec), url = out.url.appending(path: "m." + codec.fileExtension)
        var last: ExportProgress?
        try Exporter(timeline: t, destination: url).run { last = $0 }
        #expect(last?.completed == 24 && last?.total == 24)
        #expect(try files() == [url.lastPathComponent])

        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0]
        let (size, fps, formats) = try await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        #expect(size == CGSize(width: 640, height: 360) && abs(fps - 25) < 0.01)
        #expect(abs(try await asset.load(.duration).seconds - 24.0 / 25) < 0.001)
        let expected: [Codec: CMVideoCodecType] = [.proRes422HQ: kCMVideoCodecType_AppleProRes422HQ, .proRes4444: kCMVideoCodecType_AppleProRes4444,
                                                   .hevc10: kCMVideoCodecType_HEVC, .h264: kCMVideoCodecType_H264]
        #expect(CMFormatDescriptionGetMediaSubType(formats[0]) == expected[codec])
        let ext = CMFormatDescriptionGetExtensions(formats[0]) as! [CFString: Any]
        #expect(ext[kCMFormatDescriptionExtension_ColorPrimaries] as? String == "ITU_R_709_2")
        #expect(ext[kCMFormatDescriptionExtension_TransferFunction] as? String == "ITU_R_709_2")
        #expect(ext[kCMFormatDescriptionExtension_YCbCrMatrix] as? String == "ITU_R_709_2")

        let frames = try await decode(url)
        #expect(frames.count == 24)
        #expect(zip(frames.dropFirst(), frames).allSatisfy { $0[1] > $1[1] })

        // The movie shows the colours the renderer produced.
        let r = FrameRenderer()
        for i in [3, 12, 20] {
            let img = r.output(try ImageLoader.full(t.frames[i]), t.parameters(at: i), size: size)
            var px = [UInt8](repeating: 0, count: 4)
            r.context.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 40, y: 180, width: 1, height: 1), format: .RGBA8, colorSpace: FrameRenderer.rec709)
            for c in 0..<3 { #expect(abs(frames[i][c] - Double(px[c])) <= 3, "\(codec) frame \(i) channel \(c): \(frames[i][c]) vs \(px[c])") }
        }
    }

    @Test func exportsOnlyTheTrimmedPart() async throws {
        let url = out.url.appending(path: "t.mp4")
        try Exporter(timeline: try timeline { $0.trimIn = "005.jpg"; $0.trimOut = "009.jpg"; $0.excluded = ["007.jpg"] }, destination: url).run()
        #expect(try await decode(url).count == 4)
    }

    @Test func singlePhoto() async throws {
        let url = out.url.appending(path: "one.mp4")
        try Exporter(timeline: try timeline(1), destination: url).run()
        #expect(try await decode(url).count == 1)
    }

    @Test func cancelLeavesExistingMovieAlone() throws {
        let url = out.url.appending(path: "m.mp4")
        try Data("old".utf8).write(to: url)
        let e = Exporter(timeline: try timeline(60), destination: url)
        #expect(throws: TimelapseError.cancelled) { try e.run { _ in e.cancel() } }
        #expect(try files() == ["m.mp4"])
        #expect(try Data(contentsOf: url) == Data("old".utf8))
    }

    @Test func missingAndBrokenPhotosAreNamed() throws {
        let t = try timeline(), url = out.url.appending(path: "m.mp4")
        try Data(contentsOf: t.frames[8].url).prefix(900).write(to: t.frames[8].url)
        #expect(throws: TimelapseError.unreadable("008.jpg")) { try Exporter(timeline: t, destination: url).run() }
        try FileManager.default.removeItem(at: t.frames[10].url)
        #expect(throws: TimelapseError.missing(["010.jpg"])) { try Exporter(timeline: t, destination: url).run() }
        #expect(try files().isEmpty)
    }

    @Test func replacesAnExistingMovieOnSuccess() async throws {
        let url = out.url.appending(path: "m.mp4")
        try Data("old".utf8).write(to: url)
        try Exporter(timeline: try timeline(5), destination: url).run()
        #expect(try await decode(url).count == 5)
    }

    @Test func refusesWhatItCannotDo() throws {
        let url = out.url.appending(path: "m.mp4")
        #expect(throws: TimelapseError.self) { try Exporter(timeline: try timeline(2, codec: .h264, w: 7680, h: 4320), destination: url).run() }
        #expect(throws: TimelapseError.empty) { try Exporter(timeline: Timeline(frames: [], luminance: [:], settings: ProjectSettings()), destination: url).run() }
    }
}
