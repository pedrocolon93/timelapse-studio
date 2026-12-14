import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation

/// Applies one frame's parameters. All math happens in linear light on the GPU.
public final class FrameRenderer: @unchecked Sendable {
    /// Rec. 709 as Apple's players read it. `itur_709` assumes a different curve, which makes movies look lighter than the photos.
    public static let rec709 = CGColorSpace(name: CGColorSpace.coreMedia709)!

    public let context: CIContext

    public init() {
        context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false, // every frame is different, so caching only costs memory
        ])
    }

    /// Exposure and white balance, with no crop.
    public func graded(_ image: CIImage, _ p: FrameParameters) -> CIImage {
        var out = image
        if abs(p.temperature - Keyframe.neutralTemperature) > 0.5 || abs(p.tint) > 0.05 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = out
            f.neutral = CIVector(x: p.temperature, y: p.tint)
            f.targetNeutral = CIVector(x: Keyframe.neutralTemperature, y: 0)
            out = f.outputImage ?? out
        }
        if abs(p.exposureEV) > 1e-5 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = out
            f.ev = Float(p.exposureEV)
            out = f.outputImage ?? out
        }
        return out
    }

    /// The finished frame at `size`, with its origin at zero.
    public func output(_ image: CIImage, _ p: FrameParameters, size: CGSize) -> CIImage {
        let photo = image.extent
        let crop = CGRect(x: photo.minX + p.crop.minX * photo.width,
                          y: photo.minY + (1 - p.crop.maxY) * photo.height, // Core Image counts y from the bottom
                          width: p.crop.width * photo.width, height: p.crop.height * photo.height)
        // Positions stay fractional. Rounding them to whole pixels makes a slow pan judder.
        let move = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / crop.width, y: size.height / crop.height))
        let scaled = image.clampedToExtent().transformed(by: move, highQualityDownsample: true)
            .cropped(to: CGRect(origin: .zero, size: size))
        return graded(scaled, p)
    }

    public func render(_ image: CIImage, to buffer: CVPixelBuffer) throws {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        let target = CIRenderDestination(pixelBuffer: buffer)
        target.colorSpace = FrameRenderer.rec709
        target.isDithered = true // keeps smooth skies from showing bands
        _ = try context.startTask(toRender: image, from: CGRect(x: 0, y: 0, width: target.width, height: target.height),
                                  to: target, at: .zero).waitUntilCompleted()
    }
}
