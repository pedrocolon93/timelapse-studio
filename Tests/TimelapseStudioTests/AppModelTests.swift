import CoreGraphics
import Foundation
import ImageIO
import Testing
import TimelapseCore
import UniformTypeIdentifiers
@testable import TimelapseStudio

@MainActor @Suite struct AppModelTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "app-\(UUID().uuidString)")
    var photos: URL { root.appending(path: "Sunset") }

    func write(_ name: String, gray: CGFloat) throws {
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let c = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        let d = CGImageDestinationCreateWithURL(photos.appending(path: name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
    }
    func model() -> AppModel { AppModel(support: root.appending(path: "support"), cache: root.appending(path: "cache")) }
    func opened(_ n: Int = 10) async throws -> AppModel {
        for i in 0..<n { try write("\(i).jpg", gray: 0.2 + 0.05 * CGFloat(i)) }
        let m = model()
        await m.openFolder(photos)
        await m.createProject()
        await m.analysisTask?.value
        return m
    }

    @Test func opensAnalyzesAndRemembers() async throws {
        let m = try await opened()
        #expect(m.timeline.frames.count == 10 && m.luminance.count == 10 && m.project?.name == "Sunset")
        m.edit { $0.fps = 30 }
        m.saveNow()
        let again = model()
        #expect(again.projects.map(\.settings.fps) == [30])
        await again.openFolder(photos) // the same folder reopens its project instead of making a second one
        #expect(again.project?.id == m.project?.id && again.projects.count == 1)
    }

    @Test func emptyFolderExplainsItself() async throws {
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let m = model()
        await m.openFolder(photos)
        #expect(m.project == nil && m.message != nil)
    }

    @Test func undoTreatsADragAsOneStep() async throws {
        let m = try await opened()
        let original = m.settings
        for v in [0.1, 0.2, 0.3] { m.edit("strength") { $0.deflicker.strength = v } }
        m.endEdit()
        m.edit("strength") { $0.deflicker.strength = 0.9 }
        m.undo()
        #expect(m.settings.deflicker.strength == 0.3)
        m.undo()
        #expect(m.settings == original && !m.canUndo)
        m.redo(); m.redo()
        #expect(m.settings.deflicker.strength == 0.9 && !m.canRedo)
    }

    @Test func addingAKeyframeTwiceSelectsTheFirst() async throws {
        let m = try await opened()
        m.seek(4); m.addKeyframe()
        let first = m.selectedKeyframe
        m.selectedKeyframe = nil
        m.addKeyframe()
        #expect(m.settings.keyframes.count == 1 && m.selectedKeyframe == first && first != nil)
    }

    @Test func newKeyframeKeepsTheLookItLandsOn() async throws {
        let m = try await opened()
        m.seek(0); m.addKeyframe(); m.editKeyframe { $0.exposure = 0 }
        m.seek(8); m.addKeyframe(); m.editKeyframe { $0.exposure = 2 }
        let before = m.timeline.rampExposure(at: 4)
        m.seek(4); m.addKeyframe()
        #expect(abs(m.timeline.rampExposure(at: 4) - before) < 0.01 && before > 0.5)
    }

    @Test func movingAKeyframeOntoAnotherIsRefused() async throws {
        let m = try await opened()
        m.seek(2); m.addKeyframe(); let a = m.selectedKeyframe!
        m.seek(6); m.addKeyframe()
        m.moveKeyframe(a, to: 6)
        #expect(Set(m.settings.keyframes.map(\.frame)) == ["2.jpg", "6.jpg"])
        m.moveKeyframe(a, to: 3)
        #expect(Set(m.settings.keyframes.map(\.frame)) == ["3.jpg", "6.jpg"])
    }

    @Test func rescanPicksUpReexportedPhotos() async throws {
        let m = try await opened()
        m.seek(3); m.addKeyframe()
        let before = m.luminance["3.jpg"]!
        try write("3.jpg", gray: 0.95)
        try write("10.jpg", gray: 0.5)
        await m.rescan()
        await m.analysisTask?.value
        #expect(m.luminance["3.jpg"]! > before * 2 && m.timeline.frames.count == 11 && m.lastAnalysisDecoded == 2)
        #expect(m.timeline.keyframeIndex(m.settings.keyframes[0]) == 3)
        await m.rescan()
        await m.analysisTask?.value
        #expect(m.lastAnalysisDecoded == 2) // nothing changed, nothing ran
    }

    @Test func trimAndSeekStayInRange() async throws {
        let m = try await opened()
        m.seek(99); #expect(m.playhead == 9)
        m.seek(-5); #expect(m.playhead == 0)
        m.seek(2); m.trimStart(); m.seek(7); m.trimEnd()
        #expect(m.timeline.range == 2..<8)
        m.setTrim(start: 9); #expect(m.timeline.range == 7..<8) // cannot cross the other end
    }

    @Test func theLastProjectClickedIsTheOneThatOpens() async throws {
        let m = try await opened(300), big = m.project!
        let other = root.appending(path: "Small")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: photos.appending(path: "1.jpg"), to: other.appending(path: "1.jpg"))
        await m.openFolder(other); await m.createProject(); await m.analysisTask?.value
        let small = m.project!
        m.close()
        let first = Task { await m.open(big) }
        await Task.yield()
        await m.open(small)
        await first.value
        #expect(m.project?.id == small.id && m.timeline.frames.count == 1 && m.scanning == nil)
    }

    @Test func aPhotoThatFailsToDecodeStaysOutUntilItChanges() async throws {
        let m = try await opened()
        // A HEIC cut short passes the quick scan, because only decoding reveals the damage.
        let whole = NSMutableData(), src = CGImageSourceCreateWithURL(photos.appending(path: "1.jpg") as CFURL, nil)!
        let d = CGImageDestinationCreateWithData(whole, UTType.heic.identifier as CFString, 1, nil)!
        CGImageDestinationAddImageFromSource(d, src, 0, nil); CGImageDestinationFinalize(d)
        let bad = photos.appending(path: "20.heic")
        try (whole as Data).prefix(whole.length - 60).write(to: bad)
        await m.rescan(); await m.analysisTask?.value
        #expect(m.timeline.frames.count == 10 && m.scan.unreadable == ["20.heic"])
        await m.rescan()
        #expect(m.timeline.frames.count == 10 && m.analysis == nil) // nothing restarted
        try (whole as Data).write(to: bad)
        await m.rescan(); await m.analysisTask?.value
        #expect(m.timeline.frames.count == 11 && m.scan.unreadable.isEmpty)
    }

    @Test func projectStaysOpenWhileExporting() async throws {
        let m = try await opened()
        m.isExporting = { true }
        m.showExport = true
        await m.openFolder(root)
        m.close()
        #expect(m.project != nil && m.showExport)
    }
}
