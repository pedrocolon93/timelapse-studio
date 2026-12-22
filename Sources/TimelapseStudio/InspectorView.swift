import SwiftUI
import TimelapseCore

/// The right-hand panel: deflicker, exposure ramp, and pan and zoom controls.
struct InspectorView: View {
    @Bindable var model: AppModel
    @AppStorage("open.deflicker") private var openDeflicker = true
    @AppStorage("open.ramp") private var openRamp = true
    @AppStorage("open.pan") private var openPan = true

    var body: some View {
        ScrollView { sections }.background(Color(white: 0.14))
    }

    private var sections: some View {
        VStack(spacing: 0) {
            section("Deflicker", model.settings.deflicker.enabled ? "On" : "Off", $openDeflicker, ask: "What do Strength and Smoothing do?") { deflicker }
            section("Exposure Ramp", countText, $openRamp, ask: "How do exposure keyframes work?") { ramp }.tutorialTarget(.exposureRamp)
            section("Pan & Zoom", model.settings.pan.enabled ? "On" : "Off", $openPan, ask: "How do I set up a slow pan and pick the video size?") { pan }
        }
    }

    private var countText: String { let n = model.keyframes.count; return n == 1 ? "1 keyframe" : "\(n) keyframes" }

    /// A collapsible section with a title and a short status on the right.
    /// `ask` is the question the ? next to the title asks the help assistant.
    private func section<C: View>(_ title: String, _ detail: String, _ open: Binding<Bool>, ask: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { open.wrappedValue.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.caption2.bold()).rotationEffect(.degrees(open.wrappedValue ? 90 : 0)).foregroundStyle(.secondary)
                        Text(title).font(.headline)
                        Spacer()
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                AskButton(question: ask)
            }
            if open.wrappedValue { content() }
        }.padding(16).overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
    }

    /// A binding to a project setting. Changes with the same `key` undo together, as in one slider drag.
    private func bind<T: Equatable>(_ path: WritableKeyPath<ProjectSettings, T>, _ key: String? = nil) -> Binding<T> {
        Binding(get: { model.settings[keyPath: path] }, set: { v in model.edit(key) { $0[keyPath: path] = v } })
    }

    private func help(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.caption).foregroundStyle(warning ? Color.yellow : .secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
    }

    // MARK: Deflicker

    @ViewBuilder private var deflicker: some View {
        toggle("Remove flicker", bind(\.deflicker.enabled)).tutorialTarget(.deflicker)
        Group {
            Picker("Method", selection: bind(\.deflicker.method)) { ForEach(DeflickerMethod.allCases, id: \.self) { Text($0.name).tag($0) } }
                .pickerStyle(.menu)
            SliderRow(title: "Strength", value: bind(\.deflicker.strength, "strength"), range: 0...1, reset: 1.0, done: model.endEdit) { "\(Int(($0 * 100).rounded()))%" }
            SliderRow(title: "Smoothing", value: Binding(get: { Double(model.settings.deflicker.window) }, set: { v in model.edit("window") { $0.deflicker.window = Int(v.rounded()) | 1 } }),
                      range: 3...151, reset: 25, done: model.endEdit) { "\(Int($0)) frames" }
        }.disabled(!model.settings.deflicker.enabled)
        if let a = model.analysis {
            ProgressView(value: Double(a.done), total: Double(max(1, a.total))) { Text("Measuring brightness…").font(.caption) }
        } else {
            help("More smoothing removes slower flicker. Too much can flatten real changes in the light.")
        }
    }

    // MARK: Ramp

    @ViewBuilder private var ramp: some View {
        if let key = model.selected, let i = model.timeline.keyframeIndex(key) {
            HStack(spacing: 4) {
                Image(systemName: "diamond.fill").foregroundStyle(Color.amber).font(.caption)
                Text("Frame \((i + 1).grouped)").fontWeight(.medium).monospacedDigit()
                Spacer()
                Button("Previous keyframe", systemImage: "chevron.left") { model.stepKeyframe(-1) }
                Button("Next keyframe", systemImage: "chevron.right") { model.stepKeyframe(1) }
            }.labelStyle(.iconOnly).buttonStyle(.borderless)
            SliderRow(title: "Exposure", value: keyBind(\.exposure, "ev"), range: -4...4, reset: 0, done: model.endEdit) { String(format: "%+.2f", abs($0) < 0.005 ? 0 : $0) }
            SliderRow(title: "Temp", value: keyBind(\.temperature, "temp"), range: 3000...10000, reset: Keyframe.neutralTemperature, done: model.endEdit) { "\(Int($0 / 50) * 50) K" }
            SliderRow(title: "Tint", value: keyBind(\.tint, "tint"), range: -50...50, reset: 0, done: model.endEdit) { String(format: "%+.0f", abs($0) < 0.5 ? 0 : $0) }
            Picker("To next", selection: keyBind(\.curve)) { ForEach(RampCurve.allCases, id: \.self) { Text($0.label).tag($0) } }
            HStack {
                help("\(Int(Keyframe.neutralTemperature)) K keeps Lightroom’s colour.")
                Spacer()
                Button("Delete", role: .destructive) { model.deleteKeyframe() }.controlSize(.small)
            }
        } else {
            help(model.keyframes.isEmpty
                ? "Set the exposure at a few points, such as day, sunset and night. The app blends smoothly between them."
                : "Select a keyframe in the timeline to change it.")
            Button { model.addKeyframe() } label: { Label("Add keyframe here", systemImage: "plus") }
        }
    }

    /// A binding to a field of the selected keyframe.
    private func keyBind<T>(_ path: WritableKeyPath<Keyframe, T>, _ key: String? = nil) -> Binding<T> {
        Binding(get: { (model.selected ?? Keyframe(frame: ""))[keyPath: path] }, set: { v in model.editKeyframe(key) { $0[keyPath: path] = v } })
    }

    // MARK: Pan

    @ViewBuilder private var pan: some View {
        toggle("Slow pan", Binding(get: { model.settings.pan.enabled }, set: { on in
            model.edit {
                if on, $0.pan.start == PanSettings().start, $0.pan.end == PanSettings().end { // first use: start from what the video shows now
                    $0.pan.start = .full(photoAspect: aspects.photo, outputAspect: aspects.output)
                }
                $0.pan.enabled = on
            }
            if on { model.showOutput = false } // so the Start and End frames are visible
        })).tutorialTarget(.panToggle)
        if model.settings.pan.enabled {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow { Text(""); Text("X %"); Text("Y %"); Text("Width %") }.font(.caption2).foregroundStyle(.secondary)
                cropRow("Start", \.start)
                cropRow("End", \.end)
            }
            HStack {
                Button("Swap") { model.edit { swap(&$0.pan.start, &$0.pan.end) } }
                Button("Hold still") { model.edit { $0.pan.end = $0.pan.start } }.help("Use the Start frame for the whole video")
            }.controlSize(.small)
            Picker("Easing", selection: bind(\.pan.easing)) { ForEach(PanEasing.allCases, id: \.self) { Text($0.label).tag($0) } }
        }
        Picker("Video size", selection: bind(\.output)) { ForEach(OutputSize.all) { Text($0.label).tag($0) } }.tutorialTarget(.videoSize)
        let tight = model.timeline.tightestCropWidth, wanted = model.settings.output.width
        if tight > 0 {
            if tight < wanted {
                help("The tightest view is only \(tight.grouped) pixels wide, so it will look soft at \(wanted.grouped). Use a wider frame or a smaller video.", warning: true)
            } else { help("Sharp throughout: the tightest view is \(tight.grouped) pixels wide.") }
        }
    }

    /// X, Y and width fields for the pan's start or end crop, in percent.
    private func cropRow(_ title: String, _ path: WritableKeyPath<PanSettings, CropRect>) -> some View {
        GridRow {
            Text(title)
            ForEach([\CropRect.x, \CropRect.y, \CropRect.width], id: \.self) { field in
                TextField("", value: Binding(
                    get: { (shown(path)[keyPath: field] * 1000).rounded() / 10 },
                    set: { v in
                        var c = shown(path)
                        c[keyPath: field] = v / 100
                        let a = aspects
                        c = c.clamped(photoAspect: a.photo, outputAspect: a.output)
                        model.edit { $0.pan[keyPath: path] = c }
                    }), format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).monospacedDigit().accessibilityLabel(title)
            }
        }
    }
    /// Aspect ratios of the current photo and the video.
    private var aspects: (photo: Double, output: Double) {
        (model.currentFrame.map { Double($0.width) / Double($0.height) } ?? 1.5, model.settings.output.aspect)
    }
    /// A pan crop as the video will actually use it, after clamping to the photo.
    private func shown(_ path: WritableKeyPath<PanSettings, CropRect>) -> CropRect {
        model.settings.pan[keyPath: path].clamped(photoAspect: aspects.photo, outputAspect: aspects.output)
    }
}

/// A labelled slider with its value. Double-click the label to reset; `done` ends the undo group.
private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let reset: Double
    let done: () -> Void
    let format: (Double) -> String

    var body: some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 70, alignment: .leading)
                .onTapGesture(count: 2) { value = reset; done() }.help("Double-click to reset")
            Slider(value: $value, in: range) { editing in if !editing { done() } }.controlSize(.small).accessibilityLabel(title).accessibilityValue(format(value))
            Text(format(value)).monospacedDigit().frame(width: 66, alignment: .trailing)
        }
    }
}
