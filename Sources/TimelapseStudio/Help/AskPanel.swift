import AppKit
import SwiftUI

/// The floating "Ask Timelapse Studio" panel beside the main window.
@MainActor @Observable final class AskPanel {
    static let shared = AskPanel()
    /// Whether the panel is on screen, for the toolbar button.
    private(set) var isOpen = false
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var chat: HelpChat?
    @ObservationIgnored private var app: (model: AppModel, job: ExportJob)?
    @ObservationIgnored private let page = PanelPage()

    /// Which page the panel shows.
    @MainActor @Observable final class PanelPage { var showGuide = false }

    /// Remembers the app's model, so buttons anywhere can open the panel.
    func configure(model: AppModel, job: ExportJob) { app = (model, job) }

    /// Opens the panel, or brings it forward. `guide` opens the guide instead of the chat.
    func show(model: AppModel, job: ExportJob, guide: Bool = false) {
        configure(model: model, job: job)
        let chat = self.chat ?? HelpChat(tools: AssistantTools(model: model, job: job))
        self.chat = chat
        chat.refreshAvailability()
        page.showGuide = guide
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 560), styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
            p.title = "Ask Timelapse Studio"
            p.isFloatingPanel = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            p.minSize = NSSize(width: 320, height: 380)
            p.identifier = NSUserInterfaceItemIdentifier("AskPanel")
            p.contentView = NSHostingView(rootView: AskView(chat: chat, page: page, model: model, job: job).preferredColorScheme(.dark).tint(.amber))
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated { AskPanel.shared.isOpen = false }
            }
            place(p)
            panel = p
        }
        NSApp.activate()
        panel?.makeKeyAndOrderFront(nil)
        isOpen = true
    }

    /// The toolbar button: opens the panel, or closes it if it is open.
    func toggle() {
        if let panel, panel.isVisible { panel.close(); isOpen = false; return }
        guard let app else { return }
        show(model: app.model, job: app.job)
    }

    /// Opens the panel and asks a question straight away, as the ? buttons do.
    func ask(_ question: String) {
        guard let app else { return }
        show(model: app.model, job: app.job)
        guard let chat, chat.availability == .available else { return }
        if chat.isResponding { chat.stop() }
        chat.ask(question)
    }

    /// Next to the main window's right edge if there is room, otherwise inside it.
    private func place(_ p: NSPanel) {
        guard let main = NSApp.windows.first(where: { $0 !== p && $0.isVisible && $0.canBecomeMain }),
              let screen = main.screen?.visibleFrame else { p.center(); return }
        var origin = NSPoint(x: main.frame.maxX + 8, y: main.frame.maxY - p.frame.height)
        if origin.x + p.frame.width > screen.maxX { origin.x = main.frame.maxX - p.frame.width - 24; origin.y -= 60 }
        p.setFrameOrigin(origin)
    }
}

/// A small ? button that opens the help panel with a question already asked.
struct AskButton: View {
    let question: String
    var body: some View {
        Button { AskPanel.shared.ask(question) } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).focusable(false)
        .help(question).accessibilityLabel("Ask: \(question)")
    }
}

/// The chat, or the guide when the model isn't available.
struct AskView: View {
    let chat: HelpChat
    @Bindable var page: AskPanel.PanelPage
    let model: AppModel
    let job: ExportJob
    @State private var question = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if page.showGuide || chat.availability != .available { GuideView(note: chat.availability == .available ? nil : chat.availability.message) }
            else { conversation; Divider(); suggestionBar; inputBar }
        }
        .frame(minWidth: 320, minHeight: 380)
        .onAppear { typing = true }
    }

    /// Questions that fit what the user is doing now.
    private var suggestions: [String] { HelpSuggestions.make(HelpState.read(model, job, frame: false)) }

    private var header: some View {
        HStack {
            if chat.availability == .available {
                Picker("Show", selection: $page.showGuide) { Text("Ask").tag(false); Text("Guide").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            } else {
                Text("Guide").font(.headline)
            }
            Spacer()
            if chat.availability == .available, !page.showGuide {
                Button("New Chat", systemImage: "square.and.pencil") { chat.clear() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Start a new conversation").disabled(chat.messages.isEmpty)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(chat.messages) { bubble($0).id($0.id) }
                }.padding(12)
            }
            .onChange(of: chat.messages.last?.text) { if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            .onChange(of: chat.messages.last?.actions.count) { if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask about Timelapse Studio or your project.").font(.headline)
            Text(HelpAvailability.available.message).font(.callout).foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { s in
                Button(s) { chat.ask(s) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    /// Suggestions stay available under the conversation, as small chips.
    @ViewBuilder private var suggestionBar: some View {
        if !chat.messages.isEmpty, !chat.isResponding {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestions, id: \.self) { s in
                        Button(s) { chat.ask(s) }.buttonStyle(.bordered).controlSize(.small).font(.caption)
                    }
                }.padding(.horizontal, 10).padding(.top, 8)
            }
        }
    }

    @ViewBuilder private func bubble(_ m: ChatMessage) -> some View {
        switch m.role {
        case .user:
            Text(m.text).padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.amber.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You asked: \(m.text)")
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if m.text.isEmpty { ProgressView().controlSize(.small).accessibilityLabel("Thinking") }
                else { Text(Self.markdown(m.text)).textSelection(.enabled) }
                if !m.actions.isEmpty || canTellMore(m) { actions(m) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Text(m.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

    private func canTellMore(_ m: ChatMessage) -> Bool {
        !m.isDetail && !m.text.isEmpty && !chat.isResponding && m.id == chat.messages.last(where: { $0.role == .assistant })?.id
    }

    /// Buttons under an answer: changes in amber, then Show me and Tell me more.
    private func actions(_ m: ChatMessage) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(m.actions) { a in
                let done = m.done.contains(a.id)
                Button { chat.perform(a, in: m.id) } label: {
                    if case .change = a { Label(a.title, systemImage: done ? "checkmark" : "wand.and.stars") } else { Text(a.title) }
                }
                .buttonStyle(ActionButton(prominent: { if case .change = a { true } else { false } }()))
                .disabled(done || chat.isResponding)
                .help(done ? "Done. Press ⌘Z to undo." : { if case .change = a { "Makes this change. You can undo it with ⌘Z." } else { a.title } }())
            }
            if canTellMore(m) {
                Button("Tell me more") { chat.tellMeMore() }.buttonStyle(ActionButton(prominent: false))
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask a question", text: $question, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...4).focused($typing)
                .onSubmit(send)
            if chat.isResponding {
                Button("Stop", systemImage: "stop.circle.fill") { chat.stop() }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
            } else {
                Button("Send", systemImage: "arrow.up.circle.fill", action: send).labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }.padding(10)
    }

    private func send() {
        guard !chat.isResponding else { return }
        chat.ask(question)
        question = ""
    }

    /// Inline markdown such as **bold**, keeping line breaks.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// A button under an answer: amber outline for a change, quiet for the rest.
private struct ActionButton: ButtonStyle {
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

/// The bundled guide, as headings, paragraphs and lists.
struct GuideView: View {
    var note: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let note {
                    Label(note, systemImage: "info.circle").font(.callout).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 6)
                }
                ForEach(Array(HelpGuide.markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in row(line) }
            }.padding(14).textSelection(.enabled)
        }
    }

    @ViewBuilder private func row(_ line: String) -> some View {
        if line.hasPrefix("# ") { Text(line.dropFirst(2)).font(.title2.bold()) }
        else if line.hasPrefix("## ") { Text(line.dropFirst(3)).font(.headline).padding(.top, 8).accessibilityAddTraits(.isHeader) }
        else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(AskView.markdown(String(line.dropFirst(2)))) }
        } else if !line.isEmpty { Text(AskView.markdown(line)).fixedSize(horizontal: false, vertical: true) }
    }
}
