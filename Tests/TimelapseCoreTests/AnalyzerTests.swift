import CoreImage
import Foundation
import Testing
@testable import TimelapseCore

@Suite struct AnalyzerTests {
    let folder = TempFolder(), cache = TempFolder()
    func frames() throws -> [SourceFrame] { try FolderScanner.scan(folder.url).frames }

    @Test func measuresExposureInStops() throws {
        Fixture.write(Fixture.image { x, y in (0.1 * x, 0.1 * y, 0.1) }, "a.tif", in: folder)
        Fixture.write(Fixture.image { x, y in (0.2 * x, 0.2 * y, 0.2) }, "b.tif", in: folder)
        let r = Analyzer(cacheDirectory: cache.url).analyze(try frames())
        #expect(abs(log2(r.luminance["b.tif"]! / r.luminance["a.tif"]!) - 1) < 0.02)
    }

    @Test func colourSpaceDoesNotChangeBrightness() throws {
        let scene: (Double, Double) -> Fixture.RGB = { x, y in (0.3 * x, 0.2, 0.3 * y) }
        Fixture.write(Fixture.image(space: CGColorSpace.sRGB, scene), "a.jpg", in: folder)
        Fixture.write(Fixture.image(space: CGColorSpace.rommrgb, scene), "b.tif", in: folder)
        let r = Analyzer(cacheDirectory: cache.url).analyze(try frames())
        #expect(abs(log2(r.luminance["b.tif"]! / r.luminance["a.jpg"]!)) < 0.05)
    }

    @Test func onlyNewAndChangedPhotosAreAnalyzed() throws {
        for i in 0..<4 { Fixture.write(Fixture.gray(0.1 * Double(i + 1)), "\(i).jpg", in: folder) }
        #expect(Analyzer(cacheDirectory: cache.url).analyze(try frames()).decoded == 4)
        let second = Analyzer(cacheDirectory: cache.url) // as after relaunching
        let before = second.analyze(try frames())
        #expect(before.decoded == 0 && before.luminance.count == 4)
        Fixture.write(Fixture.gray(0.9), "2.jpg", in: folder)
        let after = second.analyze(try frames())
        #expect(after.decoded == 1 && after.luminance["2.jpg"]! > 0.8)
    }

    @Test func corruptPhotoDoesNotStopTheRest() throws {
        Fixture.write(Fixture.gray(0.2), "a.jpg", in: folder)
        Fixture.write(Fixture.gray(0.2), "b.jpg", in: folder)
        let list = try frames()
        try Data("nonsense".utf8).write(to: list[0].url)
        let r = Analyzer(cacheDirectory: cache.url).analyze(list)
        #expect(r.failed == ["a.jpg"] && r.luminance.keys.sorted() == ["b.jpg"])
    }

    @Test func fullDecodeIsUprightAndOnlyReducedWhenAllowed() throws {
        Fixture.write(Fixture.gray(0.2, 800, 400), "a.jpg", in: folder)
        Fixture.write(Fixture.gray(0.2, 800, 400), "r.jpg", in: folder, orientation: 6)
        let f = try frames()
        #expect(try ImageLoader.full(f[0], minWidth: 400).extent.width == 400)
        #expect(try ImageLoader.full(f[0], minWidth: 401).extent.width == 800)
        #expect(try ImageLoader.full(f[0]).extent.width == 800)
        #expect(try ImageLoader.full(f[1]).extent.size == CGSize(width: 400, height: 800))
    }

    /// The direct TIFF reader and Apple's decoder must agree, in either byte order.
    @Test(arguments: [false, true]) func plainTIFFMatchesTheSystemDecoder(bigEndian: Bool) throws {
        let scene = Fixture.image(120, 80, space: CGColorSpace.rommrgb) { x, y in (x, y * 0.5, 0.2) }
        let url = Fixture.write(scene, "a.tif", in: folder)
        var file = try Data(contentsOf: url)
        if bigEndian { file = Fixture.rgb16TIFF(120, 80, bigEndian: true, profileFrom: scene); try file.write(to: url) }
        let space = CGColorSpace(name: CGColorSpace.rommrgb)!
        let fast = try #require(TIFFReader.image(file, colorSpace: space))
        let slow = CIImage(cgImage: try #require(ImageLoader.decoded(url)))
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        func px(_ i: CIImage, _ x: Int, _ y: Int) -> [Float] {
            var p = [Float](repeating: 0, count: 4)
            context.render(i, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            return p
        }
        for (x, y) in [(0, 0), (119, 79), (50, 30)] { for (a, b) in zip(px(fast, x, y), px(slow, x, y)) { #expect(abs(a - b) < 0.0005) } }
    }

    @Test func projectsRoundTripAndBadFilesAreSkipped() throws {
        let store = ProjectStore(directory: cache.url)
        var p = Project(folder: folder.url)
        p.settings.keyframes = [Keyframe(frame: "a.jpg", exposure: 1)]
        try store.save(p)
        try Data("{".utf8).write(to: cache.url.appending(path: "bad.json"))
        #expect(store.all().map(\.settings) == [p.settings])
        store.delete(p)
        #expect(store.all().isEmpty)
    }
}

@Suite struct ColourJumpTests {
    @Test func seesAColourShiftThatKeepsItsBrightness() {
        let dir = TempFolder(), cache = TempFolder()
        let frames = (0..<12).map { i -> SourceFrame in
            let warm = i >= 6
            let url = Fixture.write(Fixture.image { _, _ in warm ? (0.35, 0.28, 0.2) : (0.3, 0.3, 0.3) }, String(format: "%02d.jpg", i), in: dir)
            return SourceFrame(url: url, captureDate: nil, width: 96, height: 64, fileSize: 1, modified: .now)
        }
        let analyzer = Analyzer(cacheDirectory: cache.url)
        _ = analyzer.analyze(frames)
        #expect(SequenceCheck.colourJumps(analyzer.averageColours(frames)).map(\.index) == [6])
    }
}
