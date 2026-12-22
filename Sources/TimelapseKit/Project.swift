import Foundation

/// How brightness is evened out between frames.
public struct DeflickerSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var method = DeflickerMethod.trendLine
    /// 0 leaves the flicker, 1 follows the smooth curve exactly.
    public var strength = 1.0
    /// How many frames the smooth curve looks across.
    public var window = 25

    public init(enabled: Bool = true, method: DeflickerMethod = .trendLine, strength: Double = 1.0, window: Int = 25) {
        self.enabled = enabled; self.method = method; self.strength = strength; self.window = window
    }

    /// Missing or unknown values keep their defaults, so projects from older versions still open.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? enabled
        method = (try? c.decodeIfPresent(DeflickerMethod.self, forKey: .method)) ?? method
        strength = (try? c.decodeIfPresent(Double.self, forKey: .strength)) ?? strength
        window = (try? c.decodeIfPresent(Int.self, forKey: .window)) ?? window
    }
}

/// How exposure blends from one keyframe to the next.
public enum RampCurve: String, Codable, CaseIterable, Sendable { case linear, ease, smooth }

/// Exposure and white balance pinned to one photo. `curve` shapes the blend to the next keyframe.
public struct Keyframe: Codable, Equatable, Identifiable, Sendable {
    public static let neutralTemperature = 6500.0
    public var id = UUID()
    public var frame: String
    public var exposure: Double
    public var temperature: Double
    public var tint: Double
    public var curve: RampCurve
    public init(frame: String, exposure: Double = 0, temperature: Double = Keyframe.neutralTemperature, tint: Double = 0, curve: RampCurve = .smooth) {
        self.frame = frame; self.exposure = exposure; self.temperature = temperature; self.tint = tint; self.curve = curve
    }
}

/// How a slow pan speeds up and slows down.
public enum PanEasing: String, Codable, CaseIterable, Sendable { case linear, easeIn, easeOut, easeInOut }

/// A slow move or zoom from one crop to another across the shot.
public struct PanSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var start = CropRect(x: 0, y: 0, width: 1)
    public var end = CropRect(x: 0.1, y: 0.1, width: 0.8)
    public var easing = PanEasing.easeInOut
    public init() {}
    public init(enabled: Bool, start: CropRect, end: CropRect, easing: PanEasing) {
        self.enabled = enabled; self.start = start; self.end = end; self.easing = easing
    }
}

/// Everything the user can change in a project. Saved as JSON.
public struct ProjectSettings: Codable, Equatable, Sendable {
    public var deflicker = DeflickerSettings()
    public var keyframes: [Keyframe] = []
    public var pan = PanSettings()
    public var output = OutputSize.uhd
    public var codec = Codec.hevc10
    public var fps = 24
    /// Photos the user chose to leave out, by file name.
    public var excluded: Set<String> = []
    public var trimIn: String?
    public var trimOut: String?

    public init() {}

    /// Anything missing or unknown falls back to its default, so old and newer projects still open.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        deflicker = read(.deflicker, deflicker)
        keyframes = read(.keyframes, keyframes)
        pan = read(.pan, pan)
        output = read(.output, output)
        codec = read(.codec, codec)
        fps = read(.fps, fps)
        excluded = read(.excluded, excluded)
        trimIn = read(.trimIn, nil as String?)
        trimOut = read(.trimOut, nil as String?)
    }
}
