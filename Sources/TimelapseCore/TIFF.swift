import Accelerate
import CoreImage
import Foundation

/// The first page's layout in a TIFF file.
struct TIFFLayout {
    var width = 0, height = 0, samples = 1, bits = 1, compression = 1, photometric = 0, planar = 1
    var littleEndian = true
    /// Strips or tiles, in order.
    var offsets: [Int] = [], lengths: [Int] = []
    var tiled = false

    /// nil when the file is cut short or isn't a classic TIFF.
    init?(_ file: Data) {
        guard file.count >= 8 else { return nil }
        let little = file[file.startIndex] == 0x49
        func int(_ offset: Int, _ size: Int) -> Int? {
            guard offset >= 0, offset + size <= file.count else { return nil }
            return (0..<size).reduce(0) { sum, k in
                sum << 8 | Int(file[file.startIndex + offset + (little ? size - 1 - k : k)])
            }
        }
        guard int(2, 2) == 42, let ifd = int(4, 4), let count = int(ifd, 2) else { return nil }
        littleEndian = little
        for e in 0..<count {
            let at = ifd + 2 + e * 12
            guard let tag = int(at, 2), let type = int(at + 2, 2), let n = int(at + 4, 4) else { return nil }
            guard [256, 257, 258, 259, 262, 273, 277, 279, 284, 324, 325].contains(tag) else { continue }
            let size = type == 3 ? 2 : 4
            guard let start = n * size <= 4 ? at + 8 : int(at + 8, 4), start + n * size <= file.count else { return nil }
            let values = (0..<n).compactMap { int(start + $0 * size, size) }
            guard values.count == n, let first = values.first else { return nil }
            switch tag {
            case 256: width = first
            case 257: height = first
            case 258: bits = Set(values).count == 1 ? first : 0
            case 259: compression = first
            case 262: photometric = first
            case 277: samples = first
            case 284: planar = first
            case 273: offsets = values
            case 279: lengths = values
            case 324: offsets = values; tiled = true
            case 325: lengths = values; tiled = true
            default: break
            }
        }
        guard !offsets.isEmpty, offsets.count == lengths.count,
              zip(offsets, lengths).allSatisfy({ $0 + $1 <= file.count }) else { return nil }
    }

    /// True when the pixels sit in the file as one plain block of RGB.
    var isPlainRGB: Bool {
        compression == 1 && photometric == 2 && planar == 1 && samples == 3 && (bits == 8 || bits == 16) && !tiled
            && zip(offsets.dropFirst(), zip(offsets, lengths)).allSatisfy { $0 == $1.0 + $1.1 }
            && lengths.reduce(0, +) == width * height * 3 * bits / 8
    }
}

enum TIFFReader {
    /// Lightroom's uncompressed TIFFs are raw pixels, so they can skip the image decoder.
    /// Returns nil for anything else.
    static func image(_ file: Data, colorSpace: CGColorSpace) -> CIImage? {
        guard let t = TIFFLayout(file), t.isPlainRGB else { return nil }
        let rowIn = t.width * 3 * t.bits / 8, rowOut = t.width * 4 * t.bits / 8
        guard let pixels = malloc(rowOut * t.height) else { return nil }
        let w = vImagePixelCount(t.width), h = vImagePixelCount(t.height)
        var out = vImage_Buffer(data: pixels, height: h, width: w, rowBytes: rowOut)
        let error: vImage_Error = file.withUnsafeBytes { raw in
            var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: raw.baseAddress! + t.offsets[0]), height: h, width: w, rowBytes: rowIn)
            let flags = vImage_Flags(kvImageDoNotTile) // frames already run in parallel
            if t.bits == 8 { return vImageConvert_RGB888toRGBA8888(&src, nil, 255, &out, false, flags) }
            let e = vImageConvert_RGB16UtoRGBA16U(&src, nil, .max, &out, false, flags)
            guard e == kvImageNoError, !t.littleEndian else { return e }
            var planar = vImage_Buffer(data: pixels, height: h, width: w * 4, rowBytes: rowOut)
            return vImageByteSwap_Planar16U(&planar, &planar, flags)
        }
        guard error == kvImageNoError else { free(pixels); return nil }
        return CIImage(bitmapData: Data(bytesNoCopy: pixels, count: rowOut * t.height, deallocator: .free), bytesPerRow: rowOut,
                       size: CGSize(width: t.width, height: t.height), format: t.bits == 8 ? .RGBA8 : .RGBA16, colorSpace: colorSpace)
    }
}

/// Catches photos that are still being written. ImageIO opens a half-written JPEG
/// without complaint and fills the rest with grey, so it has to be checked here.
enum FileIntegrity {
    static func looksComplete(_ url: URL) -> Bool {
        guard let file = try? Data(contentsOf: url, options: .alwaysMapped) else { return false }
        return looksComplete(file)
    }

    static func looksComplete(_ file: Data) -> Bool {
        guard file.count >= 12 else { return false }
        switch (file[0], file[1]) {
        case (0xFF, 0xD8): return file.suffix(4096).range(of: Data([0xFF, 0xD9])) != nil
        case (0x89, 0x50): return file.suffix(12).range(of: Data("IEND".utf8)) != nil
        case (0x49, 0x49) where file[2] == 42, (0x4D, 0x4D) where file[3] == 42: return TIFFLayout(file) != nil
        default: return true // left to the decoder
        }
    }
}
