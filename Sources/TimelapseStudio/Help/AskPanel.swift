import AppKit
import SwiftUI

/// The floating "Ask Timelapse Studio" panel beside the main window.
@MainActor final class AskPanel {
    static let shared = AskPanel()
    private var panel: NSPanel?
    private var chat: HelpChat?
    private let page = PanelPage()

    /// Which page the panel shows.
    @MainActor @Observable final class PanelPage { var showGuide = false }

    /// Opens the panel, or brings it forward. `guide` opens the guide instead of the chat.
    func show(model: AppModel, job: ExportJob, guide: Bool = false) {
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
            p.contentView = NSHostingView(rootView: AskView(chat: chat, page: page).preferredColorScheme(.dark).tint(.amber))
            place(p)
            panel = p
        }
        NSApp.activate()
        panel?.makeKeyAndOrderFront(nil)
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

/// The chat, or the guide when the model isn't available.
struct AskView: View {
    let chat: HelpChat
    @Bindable var page: AskPanel.PanelPage
    @State private var question = ""
    @FocusState private var typing: Bool

    private let suggestions = ["How do I fix flicker?", "Why does my video jump?", "Check my sequence for problems", "Where do I add a slow pan?"]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if page.showGuide || chat.availability != .available { GuideView(note: chat.availability == .available ? nil : chat.availability.message) }
            else { conversation; Divider(); inputBar }
        }
        .frame(minWidth: 320, minHeight: 380)
        .onAppear { typing = true }
    }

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

    @ViewBuilder private func bubble(_ m: ChatMessage) -> some View {
        switch m.role {
        case .user:
            Text(m.text).padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.amber.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You asked: \(m.text)")
        case .assistant:
            Group {
                if m.text.isEmpty { ProgressView().controlSize(.small).accessibilityLabel("Thinking") }
                else { Text(Self.markdown(m.text)).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Text(m.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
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
