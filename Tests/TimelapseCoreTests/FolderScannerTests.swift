import Foundation
import Testing
@testable import TimelapseCore

@Suite struct FolderScannerTests {
    let folder = TempFolder()
    func scan() throws -> ScanResult { try FolderScanner.scan(folder.url) }

    @Test func captureTimeBeatsFileName() throws {
        Fixture.write(Fixture.gray(0.2), "a.jpg", in: folder, at: 20)
        Fixture.write(Fixture.gray(0.3), "b.jpg", in: folder, at: 10)
        #expect(try scan().frames.map(\.name) == ["b.jpg", "a.jpg"])
    }

    @Test func sameSecondKeepsNaturalNameOrder() throws {
        for (i, n) in ["IMG_10.jpg", "IMG_9.jpg", "IMG_11.jpg"].enumerated() {
            Fixture.write(Fixture.gray(0.1 * Double(i + 1)), n, in: folder, at: 5)
        }
        #expect(try scan().frames.map(\.name) == ["IMG_9.jpg", "IMG_10.jpg", "IMG_11.jpg"])
    }

    @Test func missingDateFallsBackToNamesForAll() throws {
        Fixture.write(Fixture.gray(0.1), "1.jpg", in: folder, at: 50)
        Fixture.write(Fixture.gray(0.2), "2.jpg", in: folder)
        Fixture.write(Fixture.gray(0.3), "10.jpg", in: folder, at: 10)
        #expect(try scan().frames.map(\.name) == ["1.jpg", "2.jpg", "10.jpg"])
    }

    @Test func reportsGaps() throws {
        for (i, t) in [0.0, 5, 10, 25, 30].enumerated() { Fixture.write(Fixture.gray(0.1 * Double(i + 1)), "\(i).jpg", in: folder, at: t) }
        let r = try scan()
        #expect(r.gaps == [Gap(afterFrame: "2.jpg", missing: 2)])
        #expect(r.interval == 5)
    }

    @Test func wholeSecondRoundingIsNotAGap() throws {
        // 1.5 s interval recorded without sub-seconds: steps alternate between 1 and 2.
        for i in 0..<8 { Fixture.write(Fixture.gray(0.1 + 0.05 * Double(i)), "\(i).jpg", in: folder, at: Double(i) * 1.5) }
        #expect(try scan().gaps.isEmpty)
    }

    @Test func findsIdenticalNeighbours() throws {
        let a = Fixture.write(Fixture.gray(0.2), "a.jpg", in: folder, at: 0)
        try FileManager.default.copyItem(at: a, to: folder.url.appending(path: "a-2.jpg"))
        Fixture.write(Fixture.gray(0.3), "b.jpg", in: folder, at: 5)
        #expect(try scan().duplicates.count == 1)
    }

    @Test(arguments: ["jpg", "tif"]) func brokenFilesAreReportedNotLoaded(ext: String) throws {
        let noisy = Fixture.image(300, 200) { _, _ in let v = Double.random(in: 0...1); return (v, v, v) }
        Fixture.write(noisy, "good.\(ext)", in: folder, at: 0)
        let half = Fixture.write(noisy, "half.\(ext)", in: folder, at: 5)
        let data = try Data(contentsOf: half)
        try data.prefix(data.count / 2).write(to: half)
        try Data().write(to: folder.url.appending(path: "empty.\(ext)"))
        let r = try scan()
        #expect(r.frames.map(\.name) == ["good.\(ext)"])
        #expect(Set(r.unreadable) == ["half.\(ext)", "empty.\(ext)"])
    }

    @Test func ignoresEverythingElse() throws {
        Fixture.write(Fixture.gray(0.2), "a.jpg", in: folder)
        Fixture.write(Fixture.gray(0.2), "._a.jpg", in: folder)
        try Data("x".utf8).write(to: folder.url.appending(path: "notes.txt"))
        try FileManager.default.createDirectory(at: folder.url.appending(path: "sub.jpg"), withIntermediateDirectories: true)
        let r = try scan()
        #expect(r.frames.count == 1 && r.unreadable.isEmpty)
    }

    @Test func appliesOrientationAndFlagsOddSizes() throws {
        Fixture.write(Fixture.gray(0.1), "a.jpg", in: folder, orientation: 6)
        Fixture.write(Fixture.gray(0.2, 64, 96), "b.jpg", in: folder)
        Fixture.write(Fixture.gray(0.3), "c.jpg", in: folder)
        let r = try scan()
        #expect(r.frames[0].width == 64 && r.frames[0].height == 96)
        #expect(r.mismatched == ["c.jpg"])
    }
}
