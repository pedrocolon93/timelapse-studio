import Foundation
import TimelapseCore

// Measures how well each deflicker method works on a real sequence, and renders clips for comparison.
//   timelapse-eval table <folder> [cache]                 residual jitter and visible jumps per method
//   timelapse-eval curve <folder> <csv> [cache]           measured and smoothed brightness per frame
//   timelapse-eval export <folder> <movie> off|<strength> [cache]  1080p H.264, deflicker off or at a strength

let args = Array(CommandLine.arguments.dropFirst())

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

func load(_ folder: String, _ cache: String?) throws -> (ScanResult, [String: Double]) {
    let scan = try FolderScanner.scan(URL(filePath: folder))
    let dir = cache.map { URL(filePath: $0) } ?? FileManager.default.temporaryDirectory.appending(path: "timelapse-eval-cache")
    let result = Analyzer(cacheDirectory: dir).analyze(scan.frames)
    if !result.failed.isEmpty { print("Could not measure: \(result.failed.joined(separator: ", "))") }
    return (scan, result.luminance)
}

/// Frame-to-frame jitter in EV: the RMS second difference, scaled so random flicker of N EV reads as about N.
/// A smooth sunset, however steep, reads near zero.
func jitter(_ level: [Double]) -> Double {
    guard level.count > 2 else { return 0 }
    let d2 = (1..<(level.count - 1)).map { level[$0 + 1] - 2 * level[$0] + level[$0 - 1] }
    return (d2.map { $0 * $0 }.reduce(0, +) / Double(d2.count)).squareRoot() / 6.0.squareRoot()
}

/// Candidate curves tried here before they earn a place in `DeflickerMethod`.
struct Candidate { var name: String; var curve: any DeflickerCurve }

/// A Gaussian average of log brightness, with a second pass that ignores frames far off the first.
struct GaussianCurve: DeflickerCurve {
    func target(_ level: [Double], window: Int) -> [Double] {
        let half = max(1, window / 2), sigma = Double(half) / 2
        let weights = (-half...half).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        func pass(_ keep: (Int, Int) -> Double) -> [Double] {
            level.indices.map { i in
                var sw = 0.0, sy = 0.0
                for j in max(0, i - half)...min(level.count - 1, i + half) {
                    let w = weights[j - i + half] * keep(i, j); sw += w; sy += w * level[j]
                }
                return sw > 1e-9 ? sy / sw : level[i]
            }
        }
        let first = pass { _, _ in 1 }
        let off = level.indices.map { abs(level[$0] - first[$0]) }
        let scale = max(0.02, 6 * off.sorted()[off.count / 2])
        return pass { _, j in let r = off[j] / scale; return r < 1 ? pow(1 - r * r, 2) : 0 }
    }
}

func corrections(_ luminance: [Double], _ curve: any DeflickerCurve, strength: Double, window: Int) -> [Double] {
    let level = luminance.map { log2(max($0, 1e-5)) }
    return zip(curve.target(level, window: window), level).map { min(4, max(-4, ($0 - $1) * strength)) }
}

/// A made-up sunset with known flicker: how far, in EV RMS, the corrected sequence ends up from the true trend.
func trendError(_ curve: any DeflickerCurve, window: Int) -> Double {
    var seed: UInt64 = 42
    func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
    let n = 320
    let truth = (0..<n).map { i -> Double in let x = Double(i - 160) / 18; return -3 - 3.5 / (1 + exp(-x)) + 0.6 * max(0, Double(i - 260) / 60) }
    let flicker = (0..<n).map { _ in (random() - 0.5) * 0.3 + (random() < 0.05 ? 0.4 : 0) }
    let lum = zip(truth, flicker).map { exp2($0 + $1) }
    let after = zip(lum, corrections(lum, curve, strength: 1, window: window)).map { log2($0) + $1 }
    return (zip(after, truth).map { ($0 - $1) * ($0 - $1) }.reduce(0, +) / Double(n)).squareRoot()
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

func table(_ luminance: [Double]) {
    let level = luminance.map { log2(max($0, 1e-5)) }
    let before = SequenceCheck.brightnessJumps(luminance)
    let candidates = DeflickerMethod.allCases.map { Candidate(name: $0.rawValue, curve: $0.curve) } + [Candidate(name: "gaussian*", curve: GaussianCurve())]
    print(String(format: "Frames %d, brightness %.2f to %.2f EV. * not in the app.", level.count, level.min()!, level.max()!))
    print("| method | strength | window | jitter EV | visible jumps | trend error EV |")
    print("|---|---|---|---|---|---|")
    print(String(format: "| off | - | - | %.4f | %d | - |", jitter(level), before.count))
    for c in candidates {
        for strength in [0.8, 1.0] {
            for window in [9, 15, 25, 41] {
                let fix = corrections(luminance, c.curve, strength: strength, window: window)
                let jumps = SequenceCheck.brightnessJumps(luminance, adding: fix)
                print(String(format: "| %@ | %.1f | %d | %.4f | %d | %.3f |", c.name, strength, window, jitter(zip(level, fix).map(+)), jumps.count,
                             trendError(c.curve, window: window)))
            }
        }
    }
}

func curve(_ scan: ScanResult, _ luminance: [String: Double], _ csv: String) throws {
    let lum = scan.frames.map { luminance[$0.name] ?? 0 }
    let level = lum.map { log2(max($0, 1e-5)) }
    let methods = DeflickerMethod.allCases
    let fixes = methods.map { Deflicker.corrections(luminance: lum, settings: DeflickerSettings(method: $0, strength: 1, window: 25)) }
    var out = "frame,name,measured," + methods.map(\.rawValue).joined(separator: ",") + "\n"
    for i in level.indices {
        out += "\(i),\(scan.frames[i].name),\(level[i])," + fixes.map { String(level[i] + $0[i]) }.joined(separator: ",") + "\n"
    }
    try out.write(toFile: csv, atomically: true, encoding: .utf8)
}

do {
    switch args.first {
    case "table" where args.count >= 2:
        let (scan, lum) = try load(args[1], args.count > 2 ? args[2] : nil)
        table(scan.frames.compactMap { lum[$0.name] })
    case "curve" where args.count >= 3:
        let (scan, lum) = try load(args[1], args.count > 3 ? args[3] : nil)
        try curve(scan, lum, args[2])
    case "export" where args.count >= 4:
        let (scan, lum) = try load(args[1], args.count > 4 ? args[4] : nil)
        var s = ProjectSettings()
        s.codec = .h264; s.output = OutputSize.all[0]; s.fps = 30
        if let strength = Double(args[3]) { s.deflicker.strength = strength } else { s.deflicker.enabled = false }
        let t = Timeline(frames: scan.frames, luminance: lum, settings: s)
        try Exporter(timeline: t, destination: URL(filePath: args[2])).run()
    default:
        fail("usage: timelapse-eval table <folder> [cache]\n       timelapse-eval curve <folder> <csv> [cache]\n       timelapse-eval export <folder> <movie> off|<strength> [cache]")
    }
} catch { fail(error.localizedDescription) }
