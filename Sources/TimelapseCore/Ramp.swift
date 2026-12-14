import Foundation

/// Blends values between keyframes.
struct Ramp {
    private let x: [Double], y: [Double], slope: [Double], curves: [RampCurve]

    init(x: [Int], y: [Double], curves: [RampCurve]) {
        self.x = x.map(Double.init); self.y = y; self.curves = curves
        slope = Ramp.monotoneSlopes(self.x, y)
    }

    func value(at index: Int) -> Double? {
        let t = Double(index)
        guard let first = x.first, let last = x.last else { return nil }
        if t <= first { return y[0] }
        if t >= last { return y[y.count - 1] }
        let i = x.lastIndex { $0 <= t }!
        let h = x[i + 1] - x[i], u = (t - x[i]) / h
        switch curves[i] {
        case .linear: return y[i] + (y[i + 1] - y[i]) * u
        case .ease: return y[i] + (y[i + 1] - y[i]) * u * u * (3 - 2 * u)
        case .smooth:
            let u2 = u * u, u3 = u2 * u
            return y[i] * (2 * u3 - 3 * u2 + 1) + slope[i] * h * (u3 - 2 * u2 + u)
                + y[i + 1] * (3 * u2 - 2 * u3) + slope[i + 1] * h * (u3 - u2)
        }
    }

    /// Fritsch–Butland slopes: the curve passes through every keyframe and never overshoots one.
    private static func monotoneSlopes(_ x: [Double], _ y: [Double]) -> [Double] {
        var m = [Double](repeating: 0, count: x.count)
        guard x.count > 2 else { return m }
        for i in 1..<(x.count - 1) {
            let h0 = x[i] - x[i - 1], h1 = x[i + 1] - x[i]
            let d0 = (y[i] - y[i - 1]) / h0, d1 = (y[i + 1] - y[i]) / h1
            guard d0 * d1 > 0 else { continue }
            m[i] = 3 * (h0 + h1) / ((2 * h1 + h0) / d0 + (h1 + 2 * h0) / d1)
        }
        return m
    }
}
