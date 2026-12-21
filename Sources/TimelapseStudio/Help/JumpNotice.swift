import SwiftUI
import TimelapseCore

/// A small note over the preview when measuring finds brightness jumps the video will show.
/// It never takes focus, and once closed it stays closed for that project.
struct JumpNotice: View {
    let model: AppModel
    @AppStorage("help.closedJumpNotices") private var closed = ""

    var body: some View {
        if let id = model.project?.id.uuidString, model.analysis == nil, !closed.contains(id), !model.isPlaying {
            let jumps = HelpState.jumps(in: model.timeline)
            if let first = jumps.first {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(Color.amber).accessibilityHidden(true)
                    Text(Self.text(jumps.count))
                    Button("Ask about it") { HelpUI.shared.ask("Why does the video jump around \(first.timecode)?", from: .drawer) }
                        .buttonStyle(.borderless).foregroundStyle(Color.amber).fontWeight(.medium)
                    Button { closed += id + " " } label: { Image(systemName: "xmark").font(.caption.bold()) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Dismiss").accessibilityLabel("Dismiss")
                }
                .font(.callout)
                .focusable(false)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                .padding(22)
                .transition(.opacity)
                .accessibilityElement(children: .contain)
            }
        }
    }

    static func text(_ count: Int) -> String {
        count == 1 ? "1 brightness jump found." : "\(count) brightness jumps found."
    }
}
