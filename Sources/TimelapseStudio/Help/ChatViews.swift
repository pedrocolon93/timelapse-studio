import AppKit
import SwiftUI

/// One message of the help conversation, as the drawer or the command bar shows it.
struct MessageView: View {
    let message: ChatMessage
    let chat: HelpChat
    /// The bar shows a compact version: no "From ⌘K" tag and no Tell me more.
    var inBar = false

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 2) {
                if message.fromBar, !inBar { Text("From ⌘K").font(.caption2).foregroundStyle(.tertiary) }
                Text(message.text).padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.amber.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityElement(children: .combine).accessibilityLabel("You asked: \(message.text)")
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if message.text.isEmpty, message.cards.isEmpty, message.confirm == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Thinking")
                } else if !message.text.isEmpty {
                    Text(Self.markdown(message.text)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(message.cards) { ActionCardView(card: $0, message: message.id, chat: chat) }
                if let confirm = message.confirm { ConfirmCardView(card: confirm, message: message.id, chat: chat) }
                if message.offersGuide {
                    Button { HelpUI.shared.showGuide = true } label: { Label("Read the guide", systemImage: "book") }
                        .buttonStyle(.borderless).foregroundStyle(Color.amber)
                }
                if !message.actions.isEmpty || canTellMore { actions }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Text(message.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

    private var canTellMore: Bool {
        !inBar && !message.isDetail && !message.text.isEmpty && !chat.isResponding && chat.availability == .available
            && message.id == chat.messages.last(where: { $0.role == .assistant })?.id
    }

    /// Buttons under an answer: changes in amber, then Show me and Tell me more.
    private var actions: some View {
        FlowLayout(spacing: 6) {
            ForEach(message.actions) { a in
                let done = message.done.contains(a.id)
                let change: Bool = if case .change = a { true } else { false }
                Button { chat.perform(a, in: message.id) } label: {
                    if change { Label(a.title, systemImage: done ? "checkmark" : "wand.and.stars") } else { Text(a.title) }
                }
                .buttonStyle(ActionButton(prominent: change))
                .disabled(done || chat.isResponding)
                .help(done ? "Done. Press ⌘Z to undo." : change ? "Makes this change. You can undo it with ⌘Z." : a.title)
            }
            if canTellMore { Button("Tell me more") { chat.tellMeMore() }.buttonStyle(ActionButton(prominent: false)) }
        }
    }

    /// Inline markdown such as **bold**, keeping line breaks.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// "✓ Turned on Remove flicker  [Undo]".
struct ActionCardView: View {
    let card: ActionCard
    let message: ChatMessage.ID
    let chat: HelpChat

    var body: some View {
        let button = card.button(current: chat.tools.model.revision)
        HStack(spacing: 8) {
            Image(systemName: card.undone ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(card.undone ? Color.secondary : Color.amber).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(card.title).strikethrough(card.undone, color: .secondary).foregroundStyle(card.undone ? .secondary : .primary)
                if card.undone { Text("Undone").font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 8)
            Group {
                Button(button == .redo || (button == .disabled && card.undone) ? "Redo" : "Undo") {
                    if button == .redo { chat.redo(card.id, in: message) } else { chat.undo(card.id, in: message) }
                    HelpUI.shared.interacted()
                }
                .buttonStyle(ActionButton(prominent: false))
                .disabled(button == .disabled)
            }
            .help(button == .disabled ? ActionCard.disabledHelp : button == .redo ? "Makes the change again" : "Changes it back")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.1)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.undone ? "\(card.title), undone" : card.title)
    }
}

/// An export or leave-out that waits for Confirm, then shows how it went.
struct ConfirmCardView: View {
    let card: ConfirmCard
    let message: ChatMessage.ID
    let chat: HelpChat

    var body: some View {
        switch card.status {
        case .waiting:
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title).font(.headline)
                ForEach(card.details, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                HStack(spacing: 8) {
                    Button(card.confirmTitle) { Task { await chat.confirm(message); HelpUI.shared.interacted() } }.buttonStyle(AmberButton())
                    Button("Cancel") { chat.cancel(message); HelpUI.shared.interacted() }.buttonStyle(ActionButton(prominent: false))
                }.padding(.top, 6)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.amber.opacity(0.8)))
            .accessibilityElement(children: .contain).accessibilityLabel(card.title)
        case .canceled:
            Text(card.canceledText).font(.callout).foregroundStyle(.secondary)
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
        case .confirmed:
            if case .export = card.kind {
                if card.started { ExportStatusView(job: chat.tools.job) }
                else { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Getting the photos ready…").foregroundStyle(.secondary) } }
            }
        }
    }
}

/// The export started from a confirm card: progress with Stop, then the file.
private struct ExportStatusView: View {
    let job: ExportJob

    var body: some View {
        switch job.state {
        case .running(let p):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Exporting… \(p.total > 0 ? p.completed * 100 / p.total : 0)%").monospacedDigit()
                    Spacer()
                    Button("Stop") { job.cancel() }.buttonStyle(ActionButton(prominent: false))
                }
                ProgressView(value: Double(p.completed), total: Double(max(1, p.total))).tint(.amber)
            }
        case .done(let url, _, _, _):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.amber).accessibilityHidden(true)
                Text("Exported “\(url.lastPathComponent)”.")
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.borderless).foregroundStyle(Color.amber)
            }
        case .failed(let why): Text("The export stopped: \(why)").font(.callout).foregroundStyle(.secondary)
        case .ready: Text("Export stopped. Nothing was saved.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A button under an answer: amber outline for a change, quiet for the rest.
struct ActionButton: ButtonStyle {
    var prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(.medium)).labelStyle(.titleAndIcon)
            .foregroundStyle(prominent ? Color.amber : Color.primary)
            .padding(.horizontal, 10).frame(height: 26)
            .background(prominent ? Color.amber.opacity(configuration.isPressed ? 0.3 : 0.14) : Color.white.opacity(configuration.isPressed ? 0.2 : 0.09),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(prominent ? Color.amber.opacity(0.5) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// Lays buttons out in rows that wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] = []
        var items: [Int] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !items.isEmpty, x + size.width > width {
                rows.append((items, y, x - spacing, h)); y += h + spacing; items = []; x = 0; h = 0
            }
            items.append(i); x += size.width + spacing; h = max(h, size.height)
        }
        if !items.isEmpty { rows.append((items, y, x - spacing, h)) }
        return rows
    }
}

/// Small rounded buttons that ask or tell something.
struct SuggestionChips: View {
    let items: [String]
    let send: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { s in
                    Button(s) { send(s) }.buttonStyle(.bordered).controlSize(.small).buttonBorderShape(.capsule)
                }
            }
        }
    }
}
