import Foundation

/// Finds the smooth brightness curve that each frame is pulled toward.
///
/// To add a method, write a type that conforms to this and add a case for it to `DeflickerMethod`.
public protocol DeflickerCurve: Sendable {
    /// One target per frame. `levels` are log2 brightness; `window` is how many frames to look across.
    func target(_ levels: [Double], window: Int) -> [Double]
}

/// The deflicker methods a project can choose from. The raw value is what project files store.
public enum DeflickerMethod: String, Codable, CaseIterable, Sendable {
    /// A straight line fitted around each frame. Follows sunsets and the ends of the sequence without lag.
    case trendLine
    /// The middle value around each frame. Ignores single bright or dark frames, but lags a little on fast changes.
    case median

    public var name: String {
        switch self {
        case .trendLine: "Trend line"
        case .median: "Median"
        }
    }

    public var curve: any DeflickerCurve {
        switch self {
        case .trendLine: TrendLineCurve()
        case .median: MedianCurve()
        }
    }
}

/// Turns measured brightness into an exposure correction for each frame.
public enum Deflicker {
    /// Darkest level that is still measured. Below this, log2 runs away.
    private static let floor = 1e-5
    /// Largest correction, in EV, applied to any frame.
    private static let limit = 4.0

    /// Exposure correction in EV for each frame, from linear brightness 0...1.
    public static func corrections(luminance: [Double], settings: DeflickerSettings) -> [Double] {
        guard settings.enabled, settings.strength > 0, luminance.count > 1 else { return luminance.map { _ in 0 } }
        let level = luminance.map { log2(max($0.isFinite ? $0 : 0, floor)) }
        let target = settings.method.curve.target(level, window: max(3, settings.window))
        return zip(target, level).map { target, level in
            let ev = (target - level) * settings.strength
            return ev.isFinite ? min(limit, max(-limit, ev)) : 0
        }
    }
}

/// Fits a weighted line around every frame, twice. The second fit ignores frames far off the first,
/// such as a car's headlights.
struct TrendLineCurve: DeflickerCurve {
    func target(_ level: [Double], window: Int) -> [Double] {
        let half = max(1, window / 2)
        let weights = (-half...half).map { d -> Double in
            let t = abs(Double(d)) / Double(half + 1)
            return pow(1 - t * t * t, 3)
        }
        return level.indices.map { i in
            let lo = max(0, i - half), hi = min(level.count - 1, i + half)
            var w = (lo...hi).map { weights[$0 - i + half] }
            let first = fit(level, lo, w, at: i)
            let off = (lo...hi).map { abs(level[$0] - first.value(Double($0 - i))) }
            let scale = max(0.02, 6 * off.sorted()[off.count / 2])
            for k in w.indices { let r = off[k] / scale; w[k] *= r < 1 ? pow(1 - r * r, 2) : 0 }
            return fit(level, lo, w, at: i).value(0)
        }
    }

    private struct Line {
        var a: Double, b: Double
        func value(_ x: Double) -> Double { a + b * x }
    }

    private func fit(_ y: [Double], _ lo: Int, _ w: [Double], at center: Int) -> Line {
        var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for k in w.indices {
            let x = Double(lo + k - center), v = y[lo + k]
            sw += w[k]; sx += w[k] * x; sy += w[k] * v; sxx += w[k] * x * x; sxy += w[k] * x * v
        }
        guard sw > 1e-9 else { return Line(a: y[center], b: 0) }
        let d = sw * sxx - sx * sx
        guard d > 1e-9 else { return Line(a: sy / sw, b: 0) }
        let b = (sw * sxy - sx * sy) / d
        return Line(a: (sy - b * sx) / sw, b: b)
    }
}

/// The middle brightness of the frames around each one.
struct MedianCurve: DeflickerCurve {
    func target(_ level: [Double], window: Int) -> [Double] {
        let half = max(1, window / 2)
        return level.indices.map { i in
            let near = level[max(0, i - half)...min(level.count - 1, i + half)].sorted()
            return near.count % 2 == 1 ? near[near.count / 2] : (near[near.count / 2 - 1] + near[near.count / 2]) / 2
        }
    }
}
