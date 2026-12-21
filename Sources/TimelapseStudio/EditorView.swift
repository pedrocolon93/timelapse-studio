import SwiftUI
import TimelapseCore

/// The editor: preview with the command bar, the assistant drawer, playback bar and timeline.
struct EditorView: View {
    @Bindable var model: AppModel

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Viewer(model: model).frame(minHeight: 220)
                    .overlay(alignment: .top) { CommandBar() }
                Divider()
                AssistantDrawer(model: model, height: geo.size.height)
                Divider()
                PlaybackBar(model: model)
                Divider()
                TimelineView(model: model).tutorialTarget(.timeline)
            }
        }.background(Color(white: 0.07))
    }
}

/// The preview of the current frame, with the pan frames over the full photo.
private struct Viewer: View {
    @Bindable var model: AppModel

    var body: some View {
        let frame = model.currentFrame
        let output = model.settings.output.aspect
        let photo = frame.map { Double($0.width) / Double($0.height) } ?? 1.5
        ZStack {
            Color.viewer
            MetalPreview(renderer: model.renderer, image: model.picture?.image, parameters: parameters)
                .overlay { if !model.showOutput, !model.isPlaying { CropOverlay(model: model, photoAspect: photo) } }
                .aspectRatio(model.showOutput ? output : photo, contentMode: .fit)
                .padding(16)
                .accessibilityLabel("Preview of \(frame?.name ?? "no photo")")
        }
        .overlay(alignment: .top) {
            if model.showBefore {
                Text("Before").font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6)).padding(22)
            }
        }
        .overlay(alignment: .bottom) { JumpNotice(model: model) }
        .simultaneousGesture(TapGesture().onEnded { HelpUI.shared.dismissPill() })
    }

    /// The current frame's grading, without corrections for Before, and uncropped for the full photo.
    private var parameters: FrameParameters {
        let i = model.picture?.index ?? model.playhead
        var p = model.timeline.parameters(at: i)
        if model.showBefore { p.exposureEV = 0; p.temperature = Keyframe.neutralTemperature; p.tint = 0 }
        if !model.showOutput { p.crop = CGRect(x: 0, y: 0, width: 1, height: 1) }
        return p
    }
}

/// Transport buttons, frame counter, frame rate and view options.
struct PlaybackBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                button("Previous frame", "backward.frame.fill") { model.seek(model.playhead - 1) }
                button(model.isPlaying ? "Pause" : "Play", model.isPlaying ? "pause.fill" : "play.fill", size: 17) { model.togglePlay() }.tutorialTarget(.playButton)
                button("Next frame", "forward.frame.fill") { model.seek(model.playhead + 1) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Frame \((model.playhead + 1).grouped) / \(model.timeline.frames.count.grouped)").font(.callout.weight(.semibold))
                Text("\(timecode)  \(model.currentFrame?.name ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.monospacedDigit().frame(width: 170, alignment: .leading)
            Picker("Frame rate", selection: Binding(get: { model.settings.fps }, set: { model.changeFPS($0) })) {
                ForEach([24, 25, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }.labelsHidden().fixedSize().tutorialTarget(.frameRate)
            Picker("Compare", selection: $model.showBefore) { Text("Before").tag(true); Text("After").tag(false) }
                .pickerStyle(.segmented).labelsHidden().fixedSize().help("Compare with the original photos (B)").tutorialTarget(.compare)
            Picker("View", selection: $model.showOutput) { Text("Full photo").tag(false); Text("Video frame").tag(true) }
                .pickerStyle(.segmented).labelsHidden().fixedSize().help("Show the whole photo, or just what the video will show").tutorialTarget(.viewMode)
            Spacer(minLength: 0)
            if model.isPlaying {
                let smooth = model.shownFPS >= model.settings.fps - 1
                Label("\(model.shownFPS) fps", systemImage: "circle.fill").font(.caption).monospacedDigit().labelStyle(Dot(color: smooth ? .green : .yellow))
                    .help(smooth ? "Playing in real time" : "Some frames are being skipped to keep time")
            }
        }
        .padding(.horizontal, 14).frame(height: 48)
    }

    /// Minutes, seconds and frames into the video.
    private var timecode: String {
        let fps = model.settings.fps, i = max(0, model.playhead - model.timeline.range.lowerBound)
        return String(format: "%02d:%02d:%02d", i / fps / 60, i / fps % 60, i % fps)
    }

    private func button(_ label: String, _ icon: String, size: CGFloat = 13, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    /// A small coloured dot before a label.
    private struct Dot: LabelStyle {
        let color: Color
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) { configuration.icon.font(.system(size: 7)).foregroundStyle(color); configuration.title.foregroundStyle(.secondary) }
        }
    }
}
