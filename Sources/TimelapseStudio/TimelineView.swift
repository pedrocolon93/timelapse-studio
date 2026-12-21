import SwiftUI
import TimelapseCore

/// The zoomable timeline: time ruler, filmstrip, brightness graph and keyframes, with trim handles.
struct TimelineView: View {
    @Bindable var model: AppModel
    @State private var zoom = 1.0
    @State private var scroll = ScrollPosition()
    @State private var offset = 0.0
    @State private var grab: Grab?
    @State private var pressedAt: Double?

    private static let ruler = 22.0, film = 50.0, graph = 78.0, keys = 32.0
    private static let height = ruler + film + graph + keys

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    label("Time", Self.ruler); label("Photos", Self.film); label("Brightness", Self.graph); label("Keyframes", Self.keys)
                }.frame(width: 84)
                Divider()
                GeometryReader { geo in
                    let width = max(1, geo.size.width * zoom)
                    ScrollView(.horizontal) { lanes(width, height: Self.height).frame(width: width, height: Self.height, alignment: .topLeading) }
                        .scrollPosition($scroll)
                        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.x } action: { offset = $1 }
                        .onChange(of: zoom) { old, new in // zoom around the playhead
                            let x = x(model.playhead, geo.size.width)
                            scroll.scrollTo(x: max(0, min(width - geo.size.width, offset + x * (new - old))))
                        }
                        .onChange(of: model.playhead) { follow(geo.size.width, width) }
                }
            }.frame(height: Self.height)
        }.background(Color.lane)
    }

    /// Scrolls to keep the playhead visible when zoomed in.
    private func follow(_ view: Double, _ width: Double) {
        let at = x(model.playhead, width)
        if zoom > 1, at < offset || at > offset + view { scroll.scrollTo(x: max(0, min(width - view, at - view * 0.1))) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Timeline").font(.callout.weight(.semibold))
            key(.gray, "Original")
            key(.amber, "Deflickered").opacity(model.settings.deflicker.enabled ? 1 : 0.35)
            if let a = model.analysis {
                ProgressView(value: Double(a.done), total: Double(max(1, a.total))).frame(width: 110).controlSize(.small)
                Text("Measuring brightness, \(a.done.grouped) of \(a.total.grouped)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if model.settings.trimIn != nil || model.settings.trimOut != nil {
                Button("Use all frames") { model.edit { $0.trimIn = nil; $0.trimOut = nil } }.controlSize(.small)
            }
            Button { model.addKeyframe() } label: { Label("Keyframe", systemImage: "plus") }.controlSize(.small).help("Add a keyframe at the playhead (K)").tutorialTarget(.addKeyframe)
            HStack(spacing: 6) {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $zoom, in: 1...16).frame(width: 110).controlSize(.mini).tint(.gray).accessibilityLabel("Timeline zoom")
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 14).frame(height: 36)
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Capsule().fill(color).frame(width: 14, height: 3); Text(text).font(.caption).foregroundStyle(.secondary) }
    }

    private func label(_ text: String, _ height: Double) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.leading, 14).frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
    }

    // MARK: Lanes

    private var count: Int { model.timeline.frames.count }
    /// The centre of frame `i`, in points across the lanes.
    private func x(_ i: Int, _ width: Double) -> Double { (Double(i) + 0.5) / Double(max(1, count)) * width }
    /// The frame under `x`.
    private func index(_ x: Double, _ width: Double) -> Int { max(0, min(count - 1, Int(x / width * Double(count)))) }

    private func lanes(_ width: Double, height: Double) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Ruler(count: count, fps: model.settings.fps, first: model.timeline.range.lowerBound).frame(height: Self.ruler)
                    Filmstrip(model: model, width: width, height: Self.film)
                    Brightness(timeline: model.timeline, gaps: model.scan.gaps).frame(height: Self.graph)
                }
                RampLine(timeline: model.timeline).frame(height: Self.keys)
            }
            trim(width)
            Rectangle().fill(Color.amber).frame(width: 1.5, height: height).offset(x: x(model.playhead, width) - 0.75).allowsHitTesting(false)
            ForEach(model.keyframes, id: \.key.id) { item in diamond(item.index, item.key, width) }
        }
        .overlay { MouseSurface { press($0, width) } moved: { dragged(to: $0.x, width) } ended: { release() } }
    }

    // MARK: Mouse

    /// What a mouse drag is moving.
    private enum Grab { case playhead, keyframe(UUID), trimStart, trimEnd }

    /// Decides what a press grabs: a keyframe, a trim handle, or the playhead. Double-click in the keyframe lane adds one.
    private func press(_ m: MouseSurface.Press, _ width: Double) {
        let p = m.location, i = index(p.x, width), range = model.timeline.range
        if p.y >= Self.height - Self.keys {
            let near = model.keyframes.min { abs(x($0.index, width) - p.x) < abs(x($1.index, width) - p.x) }
            if let near, abs(x(near.index, width) - p.x) <= 11 {
                model.selectedKeyframe = near.key.id
                model.seek(near.index)
                (grab, pressedAt) = (.keyframe(near.key.id), p.x)
            } else if m.clicks == 2 {
                model.seek(i); model.addKeyframe(); grab = nil
            } else { model.selectedKeyframe = nil; grab = nil }
            return
        }
        pressedAt = nil
        let unit = width / Double(max(1, count))
        if p.y >= Self.ruler, p.y <= Self.ruler + Self.film {
            let start = p.x - Double(range.lowerBound) * unit, end = Double(range.upperBound) * unit - p.x
            if (-4...12).contains(start) { grab = .trimStart; return }
            if (-4...12).contains(end) { grab = .trimEnd; return }
        }
        grab = .playhead
        model.seek(i)
    }

    private func dragged(to x: Double, _ width: Double) {
        let i = index(x, width)
        switch grab {
        case .playhead: model.seek(i)
        case .trimStart: model.setTrim(start: i, key: "trimIn")
        case .trimEnd: model.setTrim(end: i, key: "trimOut")
        case .keyframe(let id):
            // A few points of slack, so a click never nudges a keyframe.
            if let from = pressedAt, abs(x - from) < 4 { return }
            pressedAt = nil
            model.moveKeyframe(id, to: i)
            if let k = model.selected, let at = model.timeline.keyframeIndex(k) { model.seek(at) }
        case nil: break
        }
    }

    private func release() { if grab != nil { model.endEdit() }; grab = nil }

    private func diamond(_ i: Int, _ key: Keyframe, _ width: Double) -> some View {
        let isSelected = key.id == model.selectedKeyframe
        return Rectangle().fill(isSelected ? Color.amber : Color(white: 0.75))
            .frame(width: 10, height: 10).rotationEffect(.degrees(45))
            .shadow(color: isSelected ? .amber.opacity(0.7) : .clear, radius: 5)
            .frame(width: 22, height: Self.keys).contentShape(Rectangle())
            .offset(x: x(i, width) - 11, y: Self.height - Self.keys)
            .accessibilityLabel("Keyframe at frame \(i + 1)").accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selectedKeyframe = key.id; model.seek(i) }
    }

    /// Darkens frames outside the trimmed range and draws its handles.
    @ViewBuilder private func trim(_ width: Double) -> some View {
        let r = model.timeline.range, n = Double(max(1, count))
        let a = Double(r.lowerBound) / n * width, b = Double(r.upperBound) / n * width
        Group {
            Color.black.opacity(0.62).frame(width: a)
            Color.black.opacity(0.62).frame(width: max(0, width - b)).offset(x: b)
        }.frame(height: Self.height, alignment: .leading).allowsHitTesting(false)
        grip("Start of the video", a, 0)
        grip("End of the video", b, -8)
    }

    private func grip(_ name: String, _ x: Double, _ dx: Double) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.8)).frame(width: 8, height: Self.film)
            .overlay { Capsule().fill(.black.opacity(0.5)).frame(width: 2, height: 16) }
            .offset(x: x + dx, y: Self.ruler)
            .accessibilityLabel(name)
    }
}

/// Reports presses the instant they happen. SwiftUI gestures inside a scroll view drop plain clicks.
private struct MouseSurface: NSViewRepresentable {
    /// Where a press happened, and whether it was a double-click.
    struct Press { var location: CGPoint, clicks: Int }
    var pressed: (Press) -> Void
    var moved: (CGPoint) -> Void
    var ended: () -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.actions = self }

    /// The AppKit view that receives the mouse events.
    final class Surface: NSView {
        var actions: MouseSurface?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { false }
        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(nil) // leaves any text field, so the keys work again
            actions?.pressed(Press(location: point(e), clicks: e.clickCount))
        }
        override func mouseDragged(with e: NSEvent) { actions?.moved(point(e)) }
        override func mouseUp(with e: NSEvent) { actions?.ended() }
    }
}

/// Video time marks, at a spacing that stays readable.
private struct Ruler: View {
    let count: Int, fps: Int, first: Int
    var body: some View {
        Canvas { ctx, size in
            guard count > 0 else { return }
            let perSecond = size.width / Double(count) * Double(fps)
            let step = [1, 2, 5, 10, 15, 30, 60, 120, 300].first { Double($0) * perSecond > 64 } ?? 600
            let seconds = count / fps
            for s in stride(from: 0, through: seconds, by: step) {
                let x = Double(s) * perSecond
                ctx.fill(Path(CGRect(x: x, y: size.height - 6, width: 1, height: 6)), with: .color(.white.opacity(0.25)))
                ctx.draw(Text(String(format: "%d:%02d", s / 60, s % 60)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary), at: CGPoint(x: x + 4, y: size.height / 2), anchor: .leading)
            }
        }.overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
    }
}

/// Thumbnails spread evenly across the sequence.
private struct Filmstrip: View {
    let model: AppModel
    let width: Double, height: Double
    var body: some View {
        let frames = model.timeline.frames
        let cells = max(1, Int((width / (height * 1.5)).rounded()))
        LazyHStack(spacing: 0) {
            ForEach(0..<cells, id: \.self) { c in
                if !frames.isEmpty {
                    let f = frames[min(frames.count - 1, (2 * c + 1) * frames.count / (2 * cells))]
                    ThumbView(key: f.cacheKey) { await model.proxies.thumbnail(for: f) }.frame(width: width / Double(cells), height: height)
                }
            }
        }.frame(width: width, height: height, alignment: .leading)
    }
}

/// Measured brightness in grey, corrected brightness in amber. Both in stops.
private struct Brightness: View {
    let timeline: Timeline
    let gaps: [Gap]
    var body: some View {
        Canvas { ctx, size in
            let n = timeline.frames.count
            for k in 1...3 { ctx.fill(Path(CGRect(x: 0, y: size.height * Double(k) / 4, width: size.width, height: 1)), with: .color(.white.opacity(0.05))) }
            let points = timeline.luminance.enumerated().compactMap { i, v in v.map { (i, log2(max($0, 1e-5)), timeline.corrections[i]) } }
            guard n > 0, let low = points.map(\.1).min(), let high = points.map(\.1).max() else { return }
            let pad = max(0.15, (high - low) * 0.12), bottom = low - pad, span = high - low + 2 * pad
            func line(_ value: ((Int, Double, Double)) -> Double) -> Path {
                var p = Path()
                for (k, pt) in points.enumerated() {
                    let c = CGPoint(x: (Double(pt.0) + 0.5) / Double(n) * size.width, y: size.height * (1 - (value(pt) - bottom) / span))
                    if k == 0 { p.move(to: c) } else { p.addLine(to: c) }
                }
                return p
            }
            for gap in gaps {
                guard let i = timeline.index(of: gap.afterFrame) else { continue }
                let x = Double(i + 1) / Double(n) * size.width
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 4)); $0.addLine(to: CGPoint(x: x, y: size.height - 4)) }, with: .color(.yellow.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            ctx.stroke(line { $0.1 }, with: .color(Color(white: 0.55)), lineWidth: 1)
            if timeline.settings.deflicker.enabled { ctx.stroke(line { $0.1 + $0.2 }, with: .color(.amber), lineWidth: 1.8) }
        }
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
        .accessibilityLabel("Brightness of each photo, original and deflickered")
    }
}

/// The exposure ramp from the keyframes, as a line.
private struct RampLine: View {
    let timeline: Timeline
    var body: some View {
        Canvas { ctx, size in
            let n = timeline.frames.count
            guard n > 1, !timeline.settings.keyframes.isEmpty else { return }
            let steps = min(n, 600), v = (0..<steps).map { timeline.rampExposure(at: $0 * (n - 1) / (steps - 1)) }
            let low = v.min()!, span = max(0.5, v.max()! - low)
            var p = Path()
            for k in 0..<steps {
                let c = CGPoint(x: Double(k) / Double(steps - 1) * size.width, y: size.height - 5 - (v[k] - low) / span * (size.height - 10))
                if k == 0 { p.move(to: c) } else { p.addLine(to: c) }
            }
            ctx.stroke(p, with: .color(.amber.opacity(0.45)), lineWidth: 1)
        }
    }
}
