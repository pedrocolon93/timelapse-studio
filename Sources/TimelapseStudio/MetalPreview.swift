import CoreImage
import MetalKit
import SwiftUI
import TimelapseCore

/// Draws one graded frame with the same renderer the export uses.
struct MetalPreview: NSViewRepresentable {
    let renderer: FrameRenderer
    let image: CIImage?
    let parameters: FrameParameters

    func makeNSView(context: Context) -> Surface { Surface(renderer: renderer) }
    func updateNSView(_ view: Surface, context: Context) {
        view.content = (image, parameters)
        view.needsDisplay = true
    }

    /// Redraws only when asked, rather than every display refresh.
    final class Surface: MTKView {
        var content: (image: CIImage?, parameters: FrameParameters) = (nil, FrameParameters())
        private let renderer: FrameRenderer
        private let commands: MTLCommandQueue?

        init(renderer: FrameRenderer) {
            self.renderer = renderer
            let gpu = MTLCreateSystemDefaultDevice()
            commands = gpu?.makeCommandQueue()
            super.init(frame: .zero, device: gpu)
            isPaused = true
            enableSetNeedsDisplay = true
            framebufferOnly = false
            colorPixelFormat = .bgr10a2Unorm
            // Same colour tag as the movie, so the preview matches it in QuickTime.
            (layer as? CAMetalLayer)?.colorspace = FrameRenderer.rec709
        }
        required init(coder: NSCoder) { fatalError("not used") }

        override func draw(_ dirtyRect: NSRect) {
            guard let image = content.image, drawableSize.width > 1, let drawable = currentDrawable, let buffer = commands?.makeCommandBuffer() else { return }
            let target = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
            target.colorSpace = FrameRenderer.rec709
            target.isFlipped = true // Metal counts rows from the top
            let frame = renderer.output(image, content.parameters, size: drawableSize)
            _ = try? renderer.context.startTask(toRender: frame, to: target)
            buffer.present(drawable)
            buffer.commit()
        }
    }
}
