import SwiftUI
import TimelapseCore

/// The Start and End frames of the slow pan, drawn over the full photo.
struct CropOverlay: View {
    @Bindable var model: AppModel
    let photoAspect: Double
    @State private var dragged: CropRect?

    private var outputAspect: Double { model.settings.output.aspect }

    var body: some View {
        GeometryReader { geo in
            let pan = model.settings.pan, size = geo.size
            let now = scale(model.timeline.parameters(at: model.playhead).crop, size)
            ZStack(alignment: .topLeading) {
                // Dim what this frame of the video leaves out.
                Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(now) }.fill(.black.opacity(0.4), style: FillStyle(eoFill: true))
                Path(now).stroke(.white.opacity(pan.enabled ? 0.5 : 0.85), lineWidth: 1)
                if pan.enabled {
                    let a = rect(pan.start, size), b = rect(pan.end, size)
                    Path { p in p.move(to: CGPoint(x: a.midX, y: a.midY)); p.addLine(to: CGPoint(x: b.midX, y: b.midY)) }
                        .stroke(Color.amber, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    handle("Start", \.start, a, .white, size)
                    handle("End", \.end, b, .amber, size)
                }
            }
        }
    }

    private func clamped(_ c: CropRect) -> CropRect { c.clamped(photoAspect: photoAspect, outputAspect: outputAspect) }
    private func rect(_ c: CropRect, _ size: CGSize) -> CGRect { scale(clamped(c).rect(photoAspect: photoAspect, outputAspect: outputAspect), size) }
    private func scale(_ r: CGRect, _ s: CGSize) -> CGRect { CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height) }

    @ViewBuilder private func handle(_ title: String, _ path: WritableKeyPath<PanSettings, CropRect>, _ r: CGRect, _ color: Color, _ size: CGSize) -> some View {
        Rectangle().strokeBorder(color, lineWidth: 2)
            .frame(width: r.width, height: r.height)
            // Only the border and title can be grabbed, so overlapping frames stay reachable.
            .contentShape(FrameEdge(inset: 12), eoFill: true)
            .gesture(drag(title, path) { c, t in c.x += t.width / size.width; c.y += t.height / size.height })
            .offset(x: r.minX, y: r.minY)
            .accessibilityLabel("\(title) of the pan")
        Text(title).font(.caption.bold()).foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 3)
            .background(color, in: RoundedRectangle(cornerRadius: 3))
            .gesture(drag(title, path) { c, t in c.x += t.width / size.width; c.y += t.height / size.height })
            .offset(x: r.minX + (title == "End" ? 52 : 6), y: r.minY + 6)
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 12)
            .padding(8).contentShape(Rectangle())
            .gesture(drag(title, path) { c, t in c.width += t.width / size.width })
            .offset(x: r.maxX - 15, y: r.maxY - 15)
            .accessibilityLabel("Resize \(title)")
    }

    /// Moves or resizes a pan crop by the drag, as one undo step per drag.
    private func drag(_ title: String, _ path: WritableKeyPath<PanSettings, CropRect>, _ change: @escaping (inout CropRect, CGSize) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let from = dragged ?? clamped(model.settings.pan[keyPath: path])
                dragged = from
                var c = from
                change(&c, g.translation)
                model.edit("crop" + title) { $0.pan[keyPath: path] = clamped(c) }
            }
            .onEnded { _ in dragged = nil; model.endEdit() }
    }

    /// A band around a rectangle's edge, used as a hit area.
    private struct FrameEdge: Shape {
        let inset: CGFloat
        func path(in r: CGRect) -> Path {
            var p = Path(r.insetBy(dx: -4, dy: -4))
            if r.width > inset * 2, r.height > inset * 2 { p.addRect(r.insetBy(dx: inset, dy: inset)) }
            return p
        }
    }
}
