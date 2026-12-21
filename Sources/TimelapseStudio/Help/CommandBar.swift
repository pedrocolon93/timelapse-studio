import SwiftUI

/// The ⌘K command bar at the top of the preview: a field for quick commands, the answer and its cards.
/// It shrinks to a pill ("2 changes · Undo all · Open in drawer"), and long answers continue in the drawer.
struct CommandBar: View {
    @Bindable private var ui = HelpUI.shared
    @FocusState private var typing: Bool

    var body: some View {
        if let chat = ui.chat {
            Group {
                switch ui.bar {
                case .closed: EmptyView()
                case .pill: pill(chat)
                case .open: panel(chat)
                }
            }
            .padding(.top, 14)
            .animation(.easeOut(duration: 0.16), value: ui.bar)
        }
    }

    // MARK: Open

    private func panel(_ chat: HelpChat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Ask or tell Timelapse Studio…", text: $ui.barDraft)
                    .textFieldStyle(.plain).font(.title3).focused($typing)
                    .onSubmit { send(chat, ui.barDraft) }
                    .accessibilityLabel("Ask or tell Timelapse Studio")
                if chat.isResponding {
                    Button("Stop", systemImage: "stop.circle.fill") { chat.stop() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                Text("esc").font(.caption.monospaced()).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5))).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).frame(height: 48)
            content(chat)
        }
        .frame(maxWidth: 600)
        .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, 16)
        .onExitCommand { ui.collapse() }
        .onChange(of: chat.tools.job.isRunning) { ui.interacted() } // an export from the bar finished
        .onChange(of: ui.focusRequest, initial: true) { _, r in if r?.field == .bar { typing = true } }
        .onAppear { typing = true }
        .accessibilityElement(children: .contain).accessibilityLabel("Command bar")
    }

    /// The last bar answer, the hand-off note, the guide, or suggestions.
    @ViewBuilder private func content(_ chat: HelpChat) -> some View {
        if ui.showGuide, !ui.hasDrawer {
            Divider()
            GuideView(note: chat.availability == .available ? nil : chat.availability.message).frame(height: 360)
        } else if let answer = ui.barAnswer {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let asked = chat.messages.last(where: { $0.role == .user })?.text {
                    Text(asked).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                if answer.handedOff {
                    Button { ui.openDrawer() } label: {
                        Text("Continued in the drawer ↓").fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.amber)
                } else if ui.hasDrawer {
                    MessageView(message: answer, chat: chat, inBar: true)
                } else {
                    ScrollView { MessageView(message: answer, chat: chat, inBar: true) }.frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .onHover { _ in ui.interacted() }
        } else {
            let items = HelpSuggestions.commands(chat.state)
            if !items.isEmpty {
                Divider()
                SuggestionChips(items: items) { send(chat, $0) }.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    private func send(_ chat: HelpChat, _ text: String) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !chat.isResponding else { return }
        ui.ask(text, from: .bar)
        ui.barDraft = ""
    }

    // MARK: Pill

    private func pill(_ chat: HelpChat) -> some View {
        let answer = ui.barAnswer
        let live = answer?.cards.filter { !$0.undone }.count ?? 0
        let text = live > 0 ? "\(live) \(live == 1 ? "change" : "changes")"
            : answer?.confirm?.status == .waiting ? "Waiting for your OK" : "Ask or tell Timelapse Studio…"
        return HStack(spacing: 0) {
            Button { ui.openBar() } label: {
                HStack(spacing: 8) {
                    Image(systemName: live > 0 ? "checkmark.circle.fill" : "magnifyingglass").foregroundStyle(live > 0 ? Color.amber : .secondary)
                    Text(text)
                    Text("⌘K").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 14).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open the command bar (⌘K)")
            if let answer, chat.canUndoAll(answer.id) {
                Divider()
                Button("Undo all") { chat.undoAll(answer.id) }.buttonStyle(.plain).foregroundStyle(Color.amber).fontWeight(.medium).padding(.horizontal, 12)
            }
            if ui.hasDrawer {
                Divider()
                Button("Open in drawer") { ui.openDrawer() }.buttonStyle(.plain).foregroundStyle(Color.amber).fontWeight(.medium).padding(.horizontal, 12)
            }
        }
        .frame(height: 34)
        .background(Color(white: 0.14).opacity(0.97), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
        .accessibilityElement(children: .contain).accessibilityLabel("Assistant: \(text)")
    }
}
