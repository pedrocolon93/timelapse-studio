import Foundation

public enum Deflicker {
    /// Darkest level that is still measured. Below this, log2 runs away.
    private static let floor = 1e-5
    private static let limit = 4.0

    /// Exposure correction in EV for each frame.
    ///
    /// The target is a straight line fitted around every frame, weighted toward its centre.
    /// A line, unlike an average, follows a sunset and the ends of the sequence without bias.
    public static func corrections(luminance: [Double], settings: DeflickerSettings) -> [Double] {
        guard settings.enabled, settings.strength > 0, luminance.count > 1 else { return luminance.map { _ in 0 } }
        let level = luminance.map { log2(max($0.isFinite ? $0 : 0, floor)) }
        let half = max(1, settings.window / 2)
        let weights = (-half...half).map { d -> Double in
            let t = abs(Double(d)) / Double(half + 1)
            return pow(1 - t * t * t, 3)
        }
        return level.indices.map { i in
            let lo = max(0, i - half), hi = min(level.count - 1, i + half)
            var w = (lo...hi).map { weights[$0 - i + half] }
            let first = fit(level, lo, w, at: i)
            // Second pass: frames far off the line, such as a car's headlights, stop counting.
            let off = (lo...hi).map { abs(level[$0] - first.value(Double($0 - i))) }
            let scale = max(0.02, 6 * off.sorted()[off.count / 2])
            for k in w.indices { let r = off[k] / scale; w[k] *= r < 1 ? pow(1 - r * r, 2) : 0 }
            let target = fit(level, lo, w, at: i).value(0)
            let ev = (target - level[i]) * settings.strength
            return ev.isFinite ? min(limit, max(-limit, ev)) : 0
        }
    }

    private struct Line {
        var a: Double, b: Double
        func value(_ x: Double) -> Double { a + b * x }
    }

    private static func fit(_ y: [Double], _ lo: Int, _ w: [Double], at center: Int) -> Line {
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
