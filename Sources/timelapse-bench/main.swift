import CoreImage
import Foundation
import ImageIO
import TimelapseCore
import UniformTypeIdentifiers

// Makes realistic test sequences and times exports.
//   timelapse-bench make <folder> <count> <width>x<height> jpg|tif
//   timelapse-bench export <folder> <movie> [hevc10|h264|proRes422HQ|proRes4444] [4k|1080|8k]

let args = Array(CommandLine.arguments.dropFirst())

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

/// A mountain sunset with sensor noise, exposure flicker and a drifting sun.
func make(_ folder: URL, _ count: Int, _ w: Int, _ h: Int, _ ext: String) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, .workingFormat: CIFormat.RGBAh])
    let size = CGRect(x: 0, y: 0, width: w, height: h), tiff = ext == "tif"
    let ridge = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for layer in 0..<3 {
        let l = Double(layer), path = CGMutablePath()
        path.move(to: .zero)
        for x in stride(from: 0, through: w, by: max(1, w / 800)) {
            let u = Double(x) / Double(w)
            let y = 0.42 - 0.11 * l + 0.08 * sin(u * 9 + l * 2) + 0.05 * abs(sin(u * 23 + l)) + 0.01 * sin(u * 140 + l)
            path.addLine(to: CGPoint(x: Double(x), y: y * Double(h)))
        }
        path.addLine(to: CGPoint(x: w, y: 0)); path.closeSubpath()
        ridge.addPath(path)
        ridge.setFillColor(CGColor(srgbRed: 0.34 - 0.12 * l, green: 0.38 - 0.13 * l, blue: 0.48 - 0.15 * l, alpha: 1)); ridge.fillPath()
    }
    let mountains = CIImage(cgImage: ridge.makeImage()!)
    let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
        .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.03, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.03, z: 0, w: 0),
                                                      "inputBVector": CIVector(x: 0, y: 0, z: 0.03, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                      "inputBiasVector": CIVector(x: -0.015, y: -0.015, z: -0.015, w: 0)])
    func mix(_ a: [Double], _ b: [Double], _ t: Double) -> CIColor { CIColor(red: a[0] + (b[0] - a[0]) * t, green: a[1] + (b[1] - a[1]) * t, blue: a[2] + (b[2] - a[2]) * t) }
    let start = Date(timeIntervalSince1970: 1_790_000_000)
    let stamp = DateFormatter(); stamp.dateFormat = "yyyy:MM:dd HH:mm:ss"; stamp.locale = Locale(identifier: "en_US_POSIX")
    DispatchQueue.concurrentPerform(iterations: count) { i in autoreleasepool {
        let t = Double(i) / Double(max(1, count - 1)), dusk = max(0, min(1, (t - 0.25) / 0.55))
        let sky = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: Double(h)), "inputPoint1": CIVector(x: 0, y: Double(h) * 0.3),
            "inputColor0": mix([0.25, 0.48, 0.85], [0.02, 0.03, 0.10], dusk), "inputColor1": mix([0.75, 0.85, 0.95], [0.35, 0.14, 0.16], dusk)])!.outputImage!
        let sun = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: Double(w) * (0.55 + 0.2 * t), y: Double(h) * (0.85 - 0.9 * t)), "inputRadius0": Double(w) * 0.012, "inputRadius1": Double(w) * 0.25,
            "inputColor0": CIColor(red: 1, green: 0.9, blue: 0.7, alpha: 1), "inputColor1": CIColor(red: 1, green: 0.5, blue: 0.2, alpha: 0)])!.outputImage!
        let flicker = 0.12 * sin(Double(i) * 12.9898) * cos(Double(i) * 78.233)
        var image = mountains.applyingFilter("CIExposureAdjust", parameters: ["inputEV": -2.5 * dusk]).composited(over: sun.composited(over: sky))
        image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": flicker])
            .applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": noise.transformed(by: CGAffineTransform(translationX: Double(-i % 97), y: Double(-i % 89)))])
            .cropped(to: size)
        let cg = context.createCGImage(image, from: size, format: tiff ? .RGBA16 : .RGBA8, colorSpace: CGColorSpace(name: tiff ? CGColorSpace.rommrgb : CGColorSpace.sRGB)!)!
        // Like Lightroom, write TIFFs without an alpha channel.
        let opaque = CGImage(width: w, height: h, bitsPerComponent: cg.bitsPerComponent, bitsPerPixel: cg.bitsPerPixel, bytesPerRow: cg.bytesPerRow,
                             space: cg.colorSpace!, bitmapInfo: CGBitmapInfo(rawValue: cg.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue),
                             provider: cg.dataProvider!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let url = folder.appending(path: String(format: "DSC_%04d.%@", i + 1, ext))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, (tiff ? UTType.tiff : .jpeg).identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, opaque, [kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: stamp.string(from: start.addingTimeInterval(Double(i) * 8))]] as CFDictionary)
        if !CGImageDestinationFinalize(dest) { fail("Could not write \(url.path)") }
    } }
}

func export(_ folder: URL, _ movie: URL, _ codec: Codec, _ size: OutputSize) throws {
    func timed<T>(_ label: String, _ count: (T) -> Int, _ body: () throws -> T) rethrows -> T {
        let clock = ContinuousClock(), start = clock.now
        let value = try body()
        let d = clock.now - start, s = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18, n = count(value)
        print(String(format: "%@: %d photos in %.2f s, %.0f per second", label, n, s, Double(n) / s))
        return value
    }
    let scan = try timed("Scan", { $0.frames.count }) { try FolderScanner.scan(folder) }
    let cache = FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: cache) }
    let analysis = timed("Analyze", { $0.decoded }) { Analyzer(cacheDirectory: cache).analyze(scan.frames) }
    var s = ProjectSettings()
    s.codec = codec; s.output = size
    s.pan = PanSettings(enabled: true, start: CropRect(x: 0, y: 0, width: 1), end: CropRect(x: 0.15, y: 0.2, width: 0.7), easing: .easeInOut)
    s.keyframes = [Keyframe(frame: scan.frames.first!.name), Keyframe(frame: scan.frames.last!.name, exposure: 0.8, temperature: 5200)]
    let t = Timeline(frames: scan.frames, luminance: analysis.luminance, settings: s)
    _ = try timed("Export \(codec.name) \(size.width)x\(size.height)", { $0 }) { try Exporter(timeline: t, destination: movie).run(); return t.range.count }
    // Not ru_maxrss, which also counts freed pages the system has not taken back yet.
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
    print("Peak memory: \(info.ri_lifetime_max_phys_footprint / 1_048_576) MB")
}

do {
    switch args.first {
    case "make" where args.count == 5:
        let wh = args[3].split(separator: "x").compactMap { Int($0) }
        guard let n = Int(args[2]), wh.count == 2 else { fail("Bad count or size") }
        try make(URL(filePath: args[1]), n, wh[0], wh[1], args[4])
    case "export" where args.count >= 3:
        let sizes = ["4k": OutputSize.uhd, "1080": OutputSize.all[0], "8k": OutputSize.all[4]]
        try export(URL(filePath: args[1]), URL(filePath: args[2]), args.count > 3 ? Codec(rawValue: args[3]) ?? .hevc10 : .hevc10, sizes[args.count > 4 ? args[4] : "4k"] ?? .uhd)
    default: fail("usage: timelapse-bench make <folder> <count> <w>x<h> jpg|tif\n       timelapse-bench export <folder> <movie> [codec] [4k|1080|8k]")
    }
} catch { fail(error.localizedDescription) }
