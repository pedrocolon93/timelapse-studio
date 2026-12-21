import Foundation
import Testing
@testable import TimelapseKit

func fakeFrames(_ n: Int, _ w: Int = 6000, _ h: Int = 4000) -> [SourceFrame] {
    (0..<n).map { SourceFrame(url: URL(filePath: "/x/\($0).jpg"), captureDate: nil, width: w, height: h, fileSize: 1, modified: .distantPast) }
}
func spread(_ v: [Double]) -> Double { let m = v.reduce(0, +) / Double(v.count); return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot() }

@Suite struct DeflickerTests {
    let full = DeflickerSettings(enabled: true, strength: 1, window: 25)

    @Test func removesFlickerAndKeepsTheSunset() {
        var rng = SystemRandomNumberGenerator()
        let n = 600
        let trend = (0..<n).map { -1 - 6 / (1 + exp(-(Double($0) - 300) / 60)) }
        let noise = (0..<n).map { _ in Double.random(in: -0.2...0.2, using: &rng) }
        let c = Deflicker.corrections(luminance: zip(trend, noise).map { exp2($0 + $1) }, settings: full)
        let left = (0..<n).map { noise[$0] + c[$0] }
        // Flicker is what changes between neighbouring frames.
        func jumps(_ v: [Double]) -> Double { spread(zip(v.dropFirst(), v).map { $0 - $1 }) }
        #expect(jumps(left) < jumps(noise) * 0.2)
        // With no flicker the trend itself is left alone, ends included.
        let clean = Deflicker.corrections(luminance: trend.map { exp2($0) }, settings: full)
        #expect(clean.map(abs).max()! < 0.02)
    }

    @Test func slopedEndsAreNotPulled() {
        let c = Deflicker.corrections(luminance: (0..<100).map { exp2(-0.05 * Double($0)) }, settings: full)
        #expect(c.map(abs).max()! < 0.001)
    }

    @Test func loneFlashIsRemovedWithoutDisturbingNeighbours() {
        var lum = [Double](repeating: 0.1, count: 100)
        lum[50] = 0.4
        let c = Deflicker.corrections(luminance: lum, settings: full)
        #expect(abs(c[50] + 2) < 0.05)
        #expect(abs(c[49]) < 0.05 && abs(c[51]) < 0.05)
    }

    @Test func cameraExposureStepBecomesARamp() {
        let lum = (0..<100).map { $0 < 50 ? 0.1 : 0.1 * exp2(0.5) }
        let c = Deflicker.corrections(luminance: lum, settings: full)
        let after = zip(lum, c).map { log2($0) + $1 }
        #expect(zip(after.dropFirst(), after).map { abs($0 - $1) }.max()! < 0.1)
    }

    @Test(arguments: DeflickerMethod.allCases) func everyMethodRemovesRandomFlicker(method: DeflickerMethod) {
        var rng = SystemRandomNumberGenerator()
        let noise = (0..<300).map { _ in Double.random(in: -0.2...0.2, using: &rng) }
        var s = full; s.method = method
        let c = Deflicker.corrections(luminance: noise.map { exp2(-3 + $0) }, settings: s)
        let left = zip(noise, c).map { $0 + $1 }
        func jumps(_ v: [Double]) -> Double { spread(zip(v.dropFirst(), v).map { $0 - $1 }) }
        #expect(jumps(left) < jumps(noise) * 0.3)
    }

    @Test(arguments: DeflickerMethod.allCases) func everyMethodHandlesHarmlessInputs(method: DeflickerMethod) {
        var s = full; s.method = method
        for lum in [[], [0.2], [0.2, 0.3], [0.2, 0, 0.1, .nan, 0.2, .infinity]] {
            let c = Deflicker.corrections(luminance: lum, settings: s)
            #expect(c.count == lum.count && c.allSatisfy { $0.isFinite && abs($0) <= 4 })
        }
    }

    @Test func medianIgnoresALoneFlash() {
        var lum = [Double](repeating: 0.1, count: 100)
        lum[50] = 0.4
        var s = full; s.method = .median
        let c = Deflicker.corrections(luminance: lum, settings: s)
        #expect(abs(c[50] + 2) < 1e-9)
        #expect(c.enumerated().allSatisfy { $0.offset == 50 || abs($0.element) < 1e-9 })
    }

    @Test func olderProjectsKeepTheirDeflickerSettings() throws {
        let old = try JSONDecoder().decode(DeflickerSettings.self, from: Data(#"{"enabled":true,"strength":1,"window":31}"#.utf8))
        #expect(old == DeflickerSettings(enabled: true, method: .trendLine, strength: 1, window: 31))
        let unknown = try JSONDecoder().decode(DeflickerSettings.self, from: Data(#"{"method":"future","strength":0.5}"#.utf8))
        #expect(unknown.method == .trendLine && unknown.strength == 0.5)
    }

    @Test func harmlessInputs() {
        #expect(Deflicker.corrections(luminance: [], settings: full) == [])
        #expect(Deflicker.corrections(luminance: [0.2], settings: full).allSatisfy { abs($0) < 1e-9 })
        #expect(Deflicker.corrections(luminance: [0.2, 0.3, 0.1], settings: full).allSatisfy { $0.isFinite })
        #expect(Deflicker.corrections(luminance: [0.2, 0, 0.1, .nan, 0.2], settings: full).allSatisfy { $0.isFinite && abs($0) <= 4 })
        var off = full; off.strength = 0
        #expect(Deflicker.corrections(luminance: [0.2, 0.3, 0.1], settings: off).allSatisfy { $0 == 0 })
        off = full; off.enabled = false
        #expect(Deflicker.corrections(luminance: [0.2, 0.3, 0.1], settings: off).allSatisfy { $0 == 0 })
    }
}

@Suite struct TimelineTests {
    var settings: ProjectSettings = { var s = ProjectSettings(); s.deflicker.enabled = false; return s }()

    @Test func noKeyframesIsNeutral() {
        let p = Timeline(frames: fakeFrames(1), luminance: [:], settings: settings).parameters(at: 0)
        #expect(p.exposureEV == 0 && p.temperature == 6500 && p.tint == 0)
    }

    @Test func emptySequenceIsSafe() {
        let t = Timeline(frames: [], luminance: [:], settings: settings)
        #expect(t.range.isEmpty)
        #expect(t.parameters(at: 0).exposureEV == 0)
    }

    @Test(arguments: RampCurve.allCases) func rampHitsKeyframesAndNeverOvershoots(curve: RampCurve) {
        var s = settings
        s.keyframes = [Keyframe(frame: "80.jpg", exposure: 2, curve: curve), Keyframe(frame: "10.jpg", exposure: 0, temperature: 5000, curve: curve),
                       Keyframe(frame: "40.jpg", exposure: 2, curve: curve)]
        let t = Timeline(frames: fakeFrames(100), luminance: [:], settings: s)
        let ev = (0..<100).map { t.parameters(at: $0).exposureEV }
        #expect(ev[10] == 0 && ev[40] == 2 && ev[80] == 2 && ev[0] == 0 && ev[99] == 2)
        #expect(ev.allSatisfy { $0 >= -1e-9 && $0 <= 2 + 1e-9 })
        #expect(zip(ev.dropFirst(), ev).allSatisfy { $0 >= $1 - 1e-9 })
        #expect(t.parameters(at: 0).temperature == 5000)
    }

    @Test func excludingAPhotoKeepsKeyframesOnTheirPhotos() {
        var s = settings
        s.keyframes = [Keyframe(frame: "5.jpg", exposure: 1), Keyframe(frame: "2.jpg", exposure: 3)]
        s.excluded = ["1.jpg", "2.jpg"]
        let t = Timeline(frames: fakeFrames(10), luminance: [:], settings: s)
        #expect(t.frames.count == 8 && t.frames[3].name == "5.jpg")
        #expect(t.parameters(at: 3).exposureEV == 1)
        #expect(t.keyframeIndex(s.keyframes[0]) == 3 && t.keyframeIndex(s.keyframes[1]) == nil)
    }

    @Test func deflickerAddsToTheRamp() {
        var s = settings
        s.deflicker = DeflickerSettings(enabled: true, strength: 1, window: 11)
        s.keyframes = [Keyframe(frame: "0.jpg", exposure: 0.5)]
        var lum = Dictionary(uniqueKeysWithValues: (0..<40).map { ("\($0).jpg", 0.1) })
        lum["20.jpg"] = 0.2
        let t = Timeline(frames: fakeFrames(40), luminance: lum, settings: s)
        #expect(abs(t.parameters(at: 20).exposureEV - (-0.5)) < 0.05)
        #expect(abs(t.parameters(at: 3).exposureEV - 0.5) < 0.01)
    }

    @Test func panCoversExactlyTheTrimmedRange() {
        var s = settings
        s.pan = PanSettings(enabled: true, start: CropRect(x: 0, y: 0, width: 0.5), end: CropRect(x: 0.5, y: 0.5, width: 0.5), easing: .easeInOut)
        s.trimIn = "10.jpg"; s.trimOut = "29.jpg"
        let t = Timeline(frames: fakeFrames(50), luminance: [:], settings: s)
        #expect(t.range == 10..<30)
        #expect(abs(t.parameters(at: 10).crop.minX) < 1e-9 && abs(t.parameters(at: 5).crop.minX) < 1e-9)
        #expect(abs(t.parameters(at: 29).crop.minX - 0.5) < 1e-9)
        #expect(abs(t.parameters(at: 29).crop.minY - 0.5) < 1e-9)
    }

    @Test func reversedOrMissingTrimPointsStillWork() {
        var s = settings
        s.trimIn = "8.jpg"; s.trimOut = "2.jpg"
        #expect(Timeline(frames: fakeFrames(10), luminance: [:], settings: s).range == 2..<9)
        s.trimIn = "gone.jpg"; s.trimOut = nil
        #expect(Timeline(frames: fakeFrames(10), luminance: [:], settings: s).range == 0..<10)
    }

    @Test(arguments: OutputSize.all) func cropIsNeverStretchedOrOutside(size: OutputSize) {
        for (w, h) in [(6000, 4000), (4000, 6000), (8256, 5504), (3840, 2160)] {
            for enabled in [true, false] {
                var s = settings
                s.output = size
                s.pan = PanSettings(enabled: enabled, start: CropRect(x: -0.3, y: 0.9, width: 1.4), end: CropRect(x: 0.9, y: 0.9, width: 0.3), easing: .linear)
                let t = Timeline(frames: fakeFrames(9, w, h), luminance: [:], settings: s)
                for i in 0..<9 {
                    let c = t.parameters(at: i).crop
                    #expect(c.minX >= -1e-9 && c.minY >= -1e-9 && c.maxX <= 1 + 1e-9 && c.maxY <= 1 + 1e-9)
                    // Split up so Linux, where CGFloat is not Double, type-checks it quickly.
                    let shown: Double = Double(c.width) * Double(w) / (Double(c.height) * Double(h))
                    #expect(abs(shown - size.aspect) < 1e-6)
                }
            }
        }
    }

    @Test func zoomIsAStraightLineAtConstantSpeed() {
        var s = settings
        s.pan = PanSettings(enabled: true, start: CropRect(x: 0, y: 0, width: 1), end: CropRect(x: 0.6, y: 0.1, width: 0.25), easing: .linear)
        let t = Timeline(frames: fakeFrames(51), luminance: [:], settings: s)
        let c = (0..<51).map { t.parameters(at: $0).crop }
        let ratios = zip(c.dropFirst(), c).map { $0.width / $1.width }
        #expect(ratios.max()! - ratios.min()! < 1e-9)
        for r in c.dropFirst() { #expect(abs((r.midX - c[0].midX) / (c[50].midX - c[0].midX) - (r.midY - c[0].midY) / (c[50].midY - c[0].midY)) < 1e-6) }
    }

    @Test func settingsSurviveJSONAndMissingKeys() throws {
        var s = ProjectSettings()
        s.keyframes = [Keyframe(frame: "a", exposure: 1.5, tint: 4, curve: .ease)]
        s.trimIn = "b"; s.excluded = ["c"]; s.codec = .h264; s.output = OutputSize.all.last!
        #expect(try JSONDecoder().decode(ProjectSettings.self, from: JSONEncoder().encode(s)) == s)
        #expect(try JSONDecoder().decode(ProjectSettings.self, from: Data(#"{"fps":30,"codec":"future"}"#.utf8)).fps == 30)
    }

    @Test func warnsAboutUpscaling() {
        var s = settings
        s.pan = PanSettings(enabled: true, start: CropRect(x: 0, y: 0, width: 1), end: CropRect(x: 0, y: 0, width: 0.5), easing: .linear)
        #expect(Timeline(frames: fakeFrames(9), luminance: [:], settings: s).tightestCropWidth == 3000)
    }
}
