#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Everything the renderer needs to know about one output frame.
public struct FrameParameters: Equatable, Sendable {
    public var exposureEV = 0.0
    public var temperature = Keyframe.neutralTemperature
    public var tint = 0.0
    /// Fractions of the photo, origin top left.
    public var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    public init() {}
}

/// Turns a sequence and its settings into per-frame parameters.
/// Preview and export both read from here, which is what makes them match.
public struct Timeline: Sendable {
    public let frames: [SourceFrame]
    /// The trimmed part that gets exported.
    public let range: Range<Int>
    /// Measured brightness per frame, linear 0...1.
    public let luminance: [Double?]
    public let corrections: [Double]
    public let settings: ProjectSettings

    private let indexByName: [String: Int]
    private let exposure: Ramp, temperature: Ramp, tint: Ramp

    /// Pass the previous timeline to skip smoothing again when nothing that affects it has changed.
    public init(frames all: [SourceFrame], luminance measured: [String: Double], settings: ProjectSettings, reusing old: Timeline? = nil) {
        let frames = settings.excluded.isEmpty ? all : all.filter { !settings.excluded.contains($0.name) }
        let index = Dictionary(frames.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        self.frames = frames
        self.settings = settings
        indexByName = index

        let a = settings.trimIn.flatMap { index[$0] } ?? 0
        let b = settings.trimOut.flatMap { index[$0] } ?? frames.count - 1
        range = frames.isEmpty ? 0..<0 : min(a, b)..<(max(a, b) + 1)

        let levels = frames.map { measured[$0.name] }
        luminance = levels
        if let old, old.settings.deflicker == settings.deflicker, old.luminance == levels {
            corrections = old.corrections
        } else {
            // Frames without a measurement are skipped, not treated as black.
            let known = levels.indices.filter { levels[$0] != nil }
            let fixes = Deflicker.corrections(luminance: known.map { levels[$0]! }, settings: settings.deflicker)
            var all = [Double](repeating: 0, count: frames.count)
            for (i, ev) in zip(known, fixes) { all[i] = ev }
            corrections = all
        }

        var byIndex: [Int: Keyframe] = [:]
        for k in settings.keyframes { if let i = index[k.frame] { byIndex[i] = k } }
        let sorted = byIndex.sorted { $0.key < $1.key }
        func ramp(_ value: (Keyframe) -> Double) -> Ramp {
            Ramp(x: sorted.map(\.key), y: sorted.map { value($0.value) }, curves: sorted.map(\.value.curve))
        }
        exposure = ramp(\.exposure); temperature = ramp(\.temperature); tint = ramp(\.tint)
    }

    public func index(of name: String) -> Int? { indexByName[name] }
    public func keyframeIndex(_ k: Keyframe) -> Int? { indexByName[k.frame] }
    public func rampExposure(at i: Int) -> Double { exposure.value(at: i) ?? 0 }

    public func progress(at i: Int) -> Double {
        range.count > 1 ? min(1, max(0, Double(i - range.lowerBound) / Double(range.count - 1))) : 0
    }

    public func parameters(at i: Int) -> FrameParameters {
        var p = FrameParameters()
        guard frames.indices.contains(i) else { return p }
        p.exposureEV = corrections[i] + rampExposure(at: i)
        p.temperature = temperature.value(at: i) ?? p.temperature
        p.tint = tint.value(at: i) ?? p.tint
        let photo = Double(frames[i].width) / Double(frames[i].height), output = settings.output.aspect
        p.crop = settings.pan.crop(at: progress(at: i), photoAspect: photo, outputAspect: output)
            .rect(photoAspect: photo, outputAspect: output)
        return p
    }

    /// Source pixels across the tightest crop. Below the output width, the video is upscaled.
    public var tightestCropWidth: Int {
        guard !range.isEmpty else { return 0 }
        return [range.lowerBound, range.upperBound - 1]
            .map { Int((parameters(at: $0).crop.width * Double(frames[$0].width)).rounded()) }.min() ?? 0
    }
}
