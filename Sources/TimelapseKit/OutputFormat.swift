import Foundation

/// A video size offered in the export settings.
public struct OutputSize: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var width: Int
    public var height: Int
    public var id: String { "\(width)x\(height)" }
    public var aspect: Double { Double(width) / Double(height) }

    public init(name: String, width: Int, height: Int) { self.name = name; self.width = width; self.height = height }

    public static let uhd = OutputSize(name: "4K UHD", width: 3840, height: 2160)
    public static let all: [OutputSize] = [
        OutputSize(name: "1080p", width: 1920, height: 1080), uhd,
        OutputSize(name: "5K", width: 5120, height: 2880),
        OutputSize(name: "6K", width: 6016, height: 3384),
        OutputSize(name: "8K UHD", width: 7680, height: 4320),
        OutputSize(name: "DCI 4K", width: 4096, height: 2160),
        OutputSize(name: "Vertical 1080", width: 1080, height: 1920),
        OutputSize(name: "Vertical 4K", width: 2160, height: 3840),
        OutputSize(name: "Portrait 4:5", width: 2160, height: 2700),
        OutputSize(name: "Square", width: 2160, height: 2160),
    ]
}

/// A video format. Each maps to an Apple encoder on the Mac.
public enum Codec: String, Codable, CaseIterable, Sendable {
    case proRes422HQ, proRes4444, hevc10, h264

    public var name: String {
        switch self {
        case .proRes422HQ: "ProRes 422 HQ"
        case .proRes4444: "ProRes 4444"
        case .hevc10: "HEVC 10-bit"
        case .h264: "H.264"
        }
    }
    public var fileExtension: String { self == .proRes422HQ || self == .proRes4444 ? "mov" : "mp4" }
    /// The hardware H.264 encoder stops at 4096 pixels.
    public func supports(_ size: OutputSize) -> Bool { self != .h264 || max(size.width, size.height) <= 4096 }

    /// Typical ProRes rates, and the rates requested from the HEVC and H.264 encoders.
    public var bitsPerPixel: Double {
        switch self {
        case .proRes422HQ: 3.55
        case .proRes4444: 5.3
        case .hevc10: 0.3
        case .h264: 0.4
        }
    }
    public func bitRate(_ size: OutputSize, fps: Int) -> Double { Double(size.width * size.height * fps) * bitsPerPixel }
}
