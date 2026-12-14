import CoreImage
import Foundation
import Testing
@testable import TimelapseCore

@Suite struct FrameRendererTests {
    let r = FrameRenderer()

    /// Linear sRGB at a pixel, y down.
    func pixel(_ image: CIImage, _ x: Int, _ y: Int) -> [Double] {
        var px = [Float](repeating: 0, count: 4)
        r.context.render(image, toBitmap: &px, rowBytes: 16,
                         bounds: CGRect(x: image.extent.minX + CGFloat(x), y: image.extent.maxY - CGFloat(y) - 1, width: 1, height: 1),
                         format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
        return px.map(Double.init)
    }
    func ci(_ c: @escaping (Double, Double) -> Fixture.RGB, _ w: Int = 96, _ h: Int = 64) -> CIImage { CIImage(cgImage: Fixture.image(w, h, c)) }
    func params(_ change: (inout FrameParameters) -> Void) -> FrameParameters { var p = FrameParameters(); change(&p); return p }

    @Test func exposureIsLinearLight() {
        let out = r.graded(ci { _, _ in (0.1, 0.2, 0.05) }, params { $0.exposureEV = 1 })
        for (a, b) in zip(pixel(out, 10, 10), [0.2, 0.4, 0.1]) { #expect(abs(a - b) < 0.002) }
    }

    @Test func neutralChangesNothing() {
        let src = ci { x, y in (x, y, 0.5) }
        let out = r.output(src, FrameParameters(), size: CGSize(width: 96, height: 64))
        for (x, y) in [(0, 0), (40, 20), (95, 63)] {
            for (a, b) in zip(pixel(out, x, y), pixel(src, x, y)) { #expect(abs(a - b) < 0.004) }
        }
    }

    @Test func whiteBalanceFollowsLightroomsDirection() {
        let src = ci { _, _ in (0.2, 0.2, 0.2) }
        func grade(_ t: Double, _ tint: Double) -> [Double] { pixel(r.graded(src, params { $0.temperature = t; $0.tint = tint }), 5, 5) }
        let cool = grade(4800, 0), warm = grade(9000, 0), magenta = grade(6500, 30)
        #expect(cool[2] > cool[0] * 1.1)
        #expect(warm[0] > warm[2] * 1.1)
        #expect(magenta[1] < (magenta[0] + magenta[2]) / 2 * 0.97)
        // Changing colour should not visibly change brightness.
        for c in [cool, warm, magenta] { #expect(abs(log2(0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) - log2(0.2)) < 0.15) }
    }

    @Test func cropUsesTopLeftOrigin() {
        let src = ci { x, y in (x < 0.5 && y < 0.5 ? 1 : 0, 0, x > 0.5 && y > 0.5 ? 1 : 0) }
        let size = CGSize(width: 48, height: 32)
        let top = r.output(src, params { $0.crop = CGRect(x: 0, y: 0, width: 0.5, height: 0.5) }, size: size)
        let bottom = r.output(src, params { $0.crop = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5) }, size: size)
        #expect(pixel(top, 20, 15)[0] > 0.95)
        #expect(pixel(bottom, 20, 15)[2] > 0.95)
    }

    @Test(arguments: [1.0, 2.0]) func slowPanMovesByFractionsOfAPixel(scale: Double) {
        let w = Int(200 * scale)
        let src = ci({ x, _ in let v = min(1, max(0, (x - 0.4) / 0.2)); return (v, v, v) }, w, 40)
        let size = CGSize(width: 100, height: 20 / scale)
        func edge(_ offset: Double) -> Double { // where the ramp crosses, as total brightness
            let p = params { $0.crop = CGRect(x: 0.25 + offset * 0.5 / 100, y: 0, width: 0.5, height: 0.5 / scale * 2 * scale / 2) }
            let img = r.output(src, p, size: size)
            return (0..<100).reduce(0) { $0 + pixel(img, $1, 5)[0] }
        }
        let base = edge(0)
        for d in [0.25, 0.5, 0.75, 1.0] { #expect(abs(edge(d) - base - d) < 0.05, "offset \(d) moved \(edge(d) - base)") }
    }

    @Test func noBordersAtThePhotosEdge() {
        let src = ci({ _, _ in (0.5, 0.5, 0.5) }, 301, 201)
        let out = r.output(src, FrameParameters(), size: CGSize(width: 128, height: 72))
        for (x, y) in [(0, 0), (127, 0), (0, 71), (127, 71), (64, 0)] {
            let p = pixel(out, x, y)
            #expect(abs(p[0] - 0.5) < 0.005 && abs(p[3] - 1) < 0.005)
        }
    }

    @Test func fineDetailAveragesInsteadOfShimmering() {
        let src = ci({ x, _ in let v = Int(x * 600) % 2 == 0 ? 1.0 : 0.0; return (v, v, v) }, 600, 400)
        let out = r.output(src, FrameParameters(), size: CGSize(width: 250, height: 166))
        let v = (40..<60).map { pixel(out, $0, 80)[0] }
        #expect(v.max()! - v.min()! < 0.35, "range \(v.max()! - v.min()!)")
    }
}
