import SwiftUI
import TimelapseCore

/// Where each registered control is, so a tip can sit next to it.
struct TutorialAnchors: PreferenceKey {
    static let defaultValue: [TutorialTarget: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TutorialTarget: Anchor<CGRect>], nextValue: () -> [TutorialTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Registers a control so the tutorial and the help assistant can point at it.
    func tutorialTarget(_ target: TutorialTarget) -> some View { modifier(TutorialTargetModifier(target: target)) }

    /// Adds tips and progress tracking over a screen, and the Getting started card where `card` says (nil: none).
    func tutorialLayer(model: AppModel, job: ExportJob, card: Alignment?) -> some View {
        modifier(TutorialLayer(model: model, job: job, cardAlignment: card))
    }
}

private struct TutorialTargetModifier: ViewModifier {
    let target: TutorialTarget

    func body(content: Content) -> some View {
        content
            // Transform, not set, so controls inside another target (like Keyframe in the timeline) keep their anchors.
            .transformAnchorPreference(key: TutorialAnchors.self, value: .bounds) { $0[target] = $1 }
            // The help assistant's readScreen maps this id back to the control's name.
            .accessibilityIdentifier("tutorial." + target.rawValue)
            .overlay { if Tutorial.shared.highlighted == target { HighlightRing() } }
    }
}

/// An amber ring that pulses gently, or stays still with Reduce Motion.
private struct HighlightRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(Color.amber, lineWidth: 2)
            .shadow(color: Color.amber.opacity(bright ? 0.9 : 0.4), radius: bright ? 8 : 3)
            .padding(-5)
            .opacity(reduceMotion || bright ? 1 : 0.55)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}

private struct TutorialLayer: ViewModifier {
    let model: AppModel
    let job: ExportJob
    let cardAlignment: Alignment?

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(TutorialAnchors.self) { anchors in
                GeometryReader { geo in TipLayer(anchors: anchors, geo: geo) }
                    .background { Color.clear.onChange(of: Set(anchors.keys), initial: true) { _, on in Tutorial.shared.visibleTargets = on } }
            }
            .overlay(alignment: cardAlignment ?? .bottomTrailing) { if cardAlignment != nil { GettingStartedCard(model: model, job: job).padding(16) } }
            .background { TutorialWatcher(model: model, job: job) }
    }
}

/// Reads what the user has done from the app's state and ticks off steps.
private struct TutorialWatcher: View {
    let model: AppModel
    let job: ExportJob

    var body: some View {
        Color.clear.onChange(of: signals, initial: true) { _, s in Tutorial.shared.update(s) }
    }

    private var signals: TutorialSignals {
        let s = model.settings, open = model.project != nil
        var exported = false
        if case .done = job.state { exported = true }
        return TutorialSignals(hasProject: open, isPlaying: model.isPlaying,
                               triedDeflicker: open && (s.deflicker != DeflickerSettings() || (s.deflicker.enabled && model.showBefore)),
                               hasKeyframe: open && !s.keyframes.isEmpty, panEnabled: open && s.pan.enabled, exported: exported)
    }
}

/// The tip bubble, placed beside its control.
private struct TipLayer: View {
    let anchors: [TutorialTarget: Anchor<CGRect>]
    let geo: GeometryProxy
    @State private var height = 120.0
    private let width = 280.0

    var body: some View {
        if let callout = Tutorial.shared.callout {
            let target = callout.target
            if let anchor = anchors[target] {
                let place = placement(geo[anchor], target.tipEdge)
                TipBubble(callout: callout).frame(width: width)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
                    .offset(x: place.x, y: place.y)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            } else {
                // Toolbar buttons sit just above this layer, at the right. Other controls aren't on this screen.
                TipBubble(callout: callout).frame(width: width).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: [.exportButton, .undo].contains(target) ? .topTrailing : .top)
            }
        }
    }

    /// Top-left corner of the bubble, kept inside the window.
    private func placement(_ r: CGRect, _ edge: TutorialTarget.Edge) -> CGPoint {
        let size = geo.size, gap = 12.0
        var x = r.midX - width / 2, y: Double
        switch edge {
        case .below: y = r.maxY + gap; if y + height > size.height { y = r.minY - gap - height }
        case .above: y = r.minY - gap - height; if y < 0 { y = r.maxY + gap }
        case .leading: x = r.minX - gap - width; y = r.midY - height / 2
        }
        x = max(8, min(size.width - width - 8, x))
        y = max(8, min(size.height - height - 8, y))
        return CGPoint(x: x, y: y)
    }
}

/// A tip: what to do, with Skip, or OK for a note from the help assistant.
private struct TipBubble: View {
    let callout: Callout

    var body: some View {
        let tutorial = Tutorial.shared
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: callout.step == nil ? "hand.point.right" : "lightbulb").foregroundStyle(Color.amber).accessibilityHidden(true)
                Text(callout.title).font(.headline)
                Spacer(minLength: 0)
                if let step = callout.step, let key = step.shortcut {
                    Text(key).font(.caption.monospaced()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4)).accessibilityLabel("Shortcut \(key)")
                }
                if callout.step != nil {
                    Button("Skip") { tutorial.closeTip() }.buttonStyle(.borderless).foregroundStyle(.secondary).font(.caption)
                        .accessibilityHint("Closes this tip. The checklist stays.")
                }
            }
            if !callout.text.isEmpty { Text(callout.text).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 6) {
                if let step = callout.step {
                    Text("\(step.number) of \(TutorialStep.allCases.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .accessibilityLabel("Step \(step.number) of \(TutorialStep.allCases.count)")
                    Spacer()
                    Button("Previous") { tutorial.previous() }.buttonStyle(TipNavButton(prominent: false))
                        .disabled(step.previous == nil).accessibilityHint("Shows the previous step")
                    Button(step.next == nil ? "Done" : "Next") { tutorial.next() }.buttonStyle(TipNavButton(prominent: true))
                        .accessibilityHint(step.next == nil ? "Closes this tip" : "Shows the next step")
                } else {
                    Spacer()
                    Button("OK") { tutorial.closeTip() }.accessibilityHint("Closes this note")
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.amber.opacity(0.6), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tip: \(callout.title)")
    }
}

/// The small "Getting started 2/6" card that opens into the checklist, on the start screen. The editor has it in the drawer.
private struct GettingStartedCard: View {
    let model: AppModel
    let job: ExportJob

    var body: some View {
        let tutorial = Tutorial.shared, p = tutorial.progress
        if !tutorial.isHidden {
            Group {
                if tutorial.isExpanded { checklist(tutorial, p) } else { pill(tutorial, p) }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
            .animation(.easeOut(duration: 0.18), value: tutorial.isExpanded)
        }
    }

    private func pill(_ t: Tutorial, _ p: TutorialProgress) -> some View {
        Button { t.isExpanded = true } label: {
            HStack(spacing: 8) {
                ProgressRing(fraction: Double(p.count) / Double(p.total))
                Text("Getting started").fontWeight(.medium)
                Text("\(p.count)/\(p.total)").foregroundStyle(.secondary).monospacedDigit()
            }.padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Getting started, \(p.count) of \(p.total) done")
        .accessibilityHint("Shows the checklist")
    }

    private func checklist(_ t: Tutorial, _ p: TutorialProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressRing(fraction: Double(p.count) / Double(p.total))
                Text("Getting started").font(.headline)
                Text("\(p.count)/\(p.total)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { t.isExpanded = false } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).help("Collapse").accessibilityLabel("Collapse the checklist")
                Button { t.hide() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Hide Getting Started").accessibilityLabel("Hide Getting Started")
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(TutorialStep.allCases, id: \.self) { row($0, t, p) }
            }
            if p.isComplete {
                Text("All done. Your timelapse is ready to share.").font(.callout).foregroundStyle(.secondary)
            }
            Button { HelpUI.shared.openBar() } label: { Label("Ask a question…", systemImage: "questionmark.bubble") }
                .buttonStyle(.borderless).font(.callout)
        }
        .padding(14)
        .frame(width: 270)
    }

    private func row(_ step: TutorialStep, _ t: Tutorial, _ p: TutorialProgress) -> some View {
        let done = p.isDone(step), current = p.current == step, selected = t.callout?.step == step
        return HStack(spacing: 2) {
            Button { t.toggleDone(step) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? Color.amber : .secondary)
                    .frame(width: 22, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(done ? "Mark as not done" : "Mark as done")
            .accessibilityLabel(done ? "Mark \(step.title) as not done" : "Mark \(step.title) as done")
            Button { selected ? t.closeTip() : t.showTip(step) } label: {
                HStack(spacing: 8) {
                    Text(step.title).fontWeight(current ? .semibold : .regular).strikethrough(done, color: .secondary)
                        .foregroundStyle(done ? .secondary : .primary)
                    Spacer()
                    if let key = step.shortcut { Text(key).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 5).padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(step.title)\(done ? ", done" : current ? ", next step" : "")")
            .accessibilityHint("Shows where to do this")
        }
        .padding(.leading, 2)
        .background(selected ? Color.amber.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// A small circle that fills as steps are done.
private struct ProgressRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.35), lineWidth: 2.5)
            Circle().trim(from: 0, to: fraction).stroke(Color.amber, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// Previous and Next in a tip: the same size, with Next filled in amber.
struct TipNavButton: ButtonStyle {
    var prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.medium).foregroundStyle(prominent ? Color.black : Color.primary)
            .frame(width: 76, height: 28)
            .background(prominent ? Color.amber.opacity(configuration.isPressed ? 0.75 : 1) : Color.white.opacity(configuration.isPressed ? 0.2 : 0.12),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.4)
    }
}
