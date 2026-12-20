import Foundation

/// Finds places where one photo doesn't follow on from the one before it.
public enum SequenceCheck {
    public struct Jump: Equatable, Sendable {
        /// The first frame after the jump.
        public var index: Int
        /// In EV. Positive is brighter or, for colour, the larger of the red and blue shifts.
        public var size: Double
    }

    /// Smallest steps, in EV, that tend to show in a video.
    public static let visibleBrightness = 0.06, visibleColour = 0.04

    /// Steps that stand out from the ones around them, so a steady sunset is not reported.
    public static func jumps(_ levels: [Double?], over threshold: Double) -> [Jump] {
        let known = levels.indices.filter { levels[$0]?.isFinite == true }
        guard known.count > 1 else { return [] }
        let steps = zip(known.dropFirst(), known).map { levels[$0]! - levels[$1]! }
        return steps.indices.compactMap { i in
            let near = (max(0, i - 6)...min(steps.count - 1, i + 6)).filter { $0 != i }.map { steps[$0] }.sorted()
            // Of the two middle steps, the smaller one, so that near the ends a jump isn't mistaken for the trend.
            let usual = near.isEmpty ? 0 : [near[(near.count - 1) / 2], near[near.count / 2]].min { abs($0) < abs($1) }!
            let size = steps[i] - usual
            return abs(size) > threshold ? Jump(index: known[i + 1], size: size) : nil
        }
    }

    /// `extra` is added to each frame in EV, to check the result after corrections.
    public static func brightnessJumps(_ luminance: [Double?], adding extra: [Double]? = nil) -> [Jump] {
        jumps(luminance.enumerated().map { i, v in v.map { log2(max($0, 1e-5)) + (extra?[i] ?? 0) } }, over: visibleBrightness)
    }

    public static func colourJumps(_ colours: [SIMD3<Double>?]) -> [Jump] {
        func balance(_ channel: Int) -> [Double?] {
            colours.map { c in c.flatMap { $0.y > 1e-4 && $0[channel] > 1e-5 ? log2($0[channel] / $0.y) : nil } }
        }
        var worst: [Int: Jump] = [:]
        for j in jumps(balance(0), over: visibleColour) + jumps(balance(2), over: visibleColour) where abs(j.size) > abs(worst[j.index]?.size ?? 0) {
            worst[j.index] = j
        }
        return worst.values.sorted { $0.index < $1.index }
    }
}
