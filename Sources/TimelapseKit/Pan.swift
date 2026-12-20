#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A crop given as fractions of the photo, measured from the top left.
/// Its height is not stored: it always follows from the output shape, so nothing can be stretched.
public struct CropRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public init(x: Double, y: Double, width: Double) { self.x = x; self.y = y; self.width = width }

    public static let minimumWidth = 0.05

    /// Crop height as a fraction of the photo's height, per unit of crop width.
    static func heightRatio(photo: Double, output: Double) -> Double { photo / output }

    public static func full(photoAspect: Double, outputAspect: Double) -> CropRect {
        let k = heightRatio(photo: photoAspect, output: outputAspect), w = min(1, 1 / k)
        return CropRect(x: (1 - w) / 2, y: (1 - w * k) / 2, width: w)
    }

    /// The nearest crop that fits inside the photo.
    public func clamped(photoAspect: Double, outputAspect: Double) -> CropRect {
        let k = CropRect.heightRatio(photo: photoAspect, output: outputAspect), largest = min(1, 1 / k)
        let w = min(largest, max(min(CropRect.minimumWidth, largest), width.isFinite ? width : 1))
        return CropRect(x: min(1 - w, max(0, x.isFinite ? x : 0)), y: min(1 - w * k, max(0, y.isFinite ? y : 0)), width: w)
    }

    public func rect(photoAspect: Double, outputAspect: Double) -> CGRect {
        CGRect(x: x, y: y, width: width, height: width * CropRect.heightRatio(photo: photoAspect, output: outputAspect))
    }
}

extension PanSettings {
    /// Crop at `progress` (0...1) through the shot.
    public func crop(at progress: Double, photoAspect: Double, outputAspect: Double) -> CropRect {
        guard enabled else { return .full(photoAspect: photoAspect, outputAspect: outputAspect) }
        let a = start.clamped(photoAspect: photoAspect, outputAspect: outputAspect)
        let b = end.clamped(photoAspect: photoAspect, outputAspect: outputAspect)
        let t = easing.apply(min(1, max(0, progress)))
        // A zoom looks steady when the width changes by the same factor every frame. Position
        // follows the width, which keeps the path straight.
        let w = a.width * pow(b.width / a.width, t)
        let u = abs(b.width - a.width) > 1e-6 ? (w - a.width) / (b.width - a.width) : t
        return CropRect(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, width: w)
            .clamped(photoAspect: photoAspect, outputAspect: outputAspect)
    }
}

extension PanEasing {
    func apply(_ t: Double) -> Double {
        switch self {
        case .linear: t
        case .easeIn: t * t
        case .easeOut: 1 - (1 - t) * (1 - t)
        case .easeInOut: t * t * (3 - 2 * t)
        }
    }
}
