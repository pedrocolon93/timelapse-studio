import SwiftUI

/// The drawer between the preview and the playback bar: a slim "Ask or tell…" bar that opens upwards
/// into the conversation (Ask) or the Getting started checklist.
struct AssistantDrawer: View {
    let model: AppModel
    /// The editor's height; the open drawer takes a share of it.
    let height: Double
    @Bindable private var ui = HelpUI.shared
    @State private var draft = ""
    @State private var dragStart: Double?
    @FocusState private var typing: Bool

    var body: some View {
        if let chat = ui.chat {
            VStack(spacing: 0) {
                if ui.drawerOpen {
                    handle
                    Group {
                        switch ui.tab {
                        case .ask: AskTab(chat: chat)
                        case .gettingStarted: GettingStartedList(model: model)
                        }
                    }
                    .frame(height: max(140, min(height * 0.7, height * ui.drawerShare)))
                    Divider()
                }
                slimBar(chat)
            }
            .background(Color(white: 0.1))
            .onChange(of: ui.focusRequest) { _, r in if r?.field == .drawer { typing = true } }
        }
    }

    /// Drag to make the open drawer taller or shorter.
    private var handle: some View {
        Capsule().fill(.secondary.opacity(0.5)).frame(width: 36, height: 4)
            .frame(maxWidth: .infinity).frame(height: 10).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                let start = dragStart ?? ui.drawerShare
                dragStart = start
                ui.drawerShare = max(0.2, min(0.7, start - g.translation.height / max(1, height)))
            }.onEnded { _ in dragStart = nil })
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .accessibilityHidden(true)
    }

    private func slimBar(_ chat: HelpChat) -> some View {
        let p = Tutorial.shared.progress
        return HStack(spacing: 10) {
            Picker("Drawer", selection: Binding(get: { ui.drawerOpen ? ui.tab : nil }, set: { if let t = $0 { ui.openDrawer(t) } })) {
                Text("Ask").tag(HelpUI.Tab?.some(.ask))
                Text("Getting started \(p.count)/\(p.total)").tag(HelpUI.Tab?.some(.gettingStarted))
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            HStack(spacing: 6) {
                TextField("Ask or tell Timelapse Studio…", text: $draft).textFieldStyle(.plain).focused($typing)
                    .onSubmit(send).accessibilityLabel("Ask or tell Timelapse Studio")
                if chat.isResponding {
                    Button("Stop", systemImage: "stop.circle.fill") { chat.stop() }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill", action: send).labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.amber)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.leading, 10).padding(.trailing, 4).frame(height: 30)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(typing ? Color.amber.opacity(0.8) : Color.white.opacity(0.1)))
            Button { ui.drawerOpen.toggle() } label: { Image(systemName: ui.drawerOpen ? "chevron.down" : "chevron.up").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .help(ui.drawerOpen ? "Hide the drawer" : "Show the drawer")
                .accessibilityLabel(ui.drawerOpen ? "Hide the drawer" : "Show the drawer")
        }
        .padding(.horizontal, 12).frame(height: 44)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, ui.chat?.isResponding != true else { return }
        ui.ask(text, from: .drawer)
        draft = ""
    }
}

/// The drawer's Ask tab: the conversation, or the guide.
private struct AskTab: View {
    let chat: HelpChat
    @Bindable private var ui = HelpUI.shared

    var body: some View {
        let unavailable = chat.availability != .available
        ZStack(alignment: .topTrailing) {
            if ui.showGuide || (unavailable && chat.messages.isEmpty) {
                GuideView(note: unavailable ? chat.availability.message : nil)
            } else {
                conversation
            }
            HStack(spacing: 4) {
                if !chat.messages.isEmpty || !unavailable {
                    Button(ui.showGuide ? "Conversation" : "Guide", systemImage: ui.showGuide ? "bubble.left.and.bubble.right" : "book") { ui.showGuide.toggle() }
                        .help(ui.showGuide ? "Back to the conversation" : "Read the Timelapse Studio guide")
                }
                if !ui.showGuide, !chat.messages.isEmpty {
                    Button("New Chat", systemImage: "square.and.pencil") { chat.clear() }.help("Start a new conversation")
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).padding(8)
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(chat.messages) { MessageView(message: $0, chat: chat).id($0.id) }
                    if !chat.messages.isEmpty, !chat.isResponding {
                        SuggestionChips(items: HelpSuggestions.make(HelpState.read(chat.tools.model, chat.tools.job, frame: false))) { ui.ask($0, from: .drawer) }
                    }
                }
                .frame(maxWidth: 720).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity)
            }
            .onChange(of: chat.messages.last?.text) { if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            .onChange(of: chat.messages.count) { if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ask about Timelapse Studio, or tell it what to change.").font(.headline)
            Text("Changes show up as cards you can undo. \(HelpAvailability.available.message)").font(.callout).foregroundStyle(.secondary)
            SuggestionChips(items: HelpSuggestions.commands(chat.state) + HelpSuggestions.make(HelpState.read(chat.tools.model, chat.tools.job, frame: false), limit: 2)) {
                ui.ask($0, from: .drawer)
            }
        }
    }
}

/// The Getting started checklist in the drawer: tick a step, see where it is, or let the app do it.
private struct GettingStartedList: View {
    let model: AppModel

    var body: some View {
        let t = Tutorial.shared, p = t.progress
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(TutorialStep.allCases, id: \.self) { step in
                    row(step, t, p)
                    if step.next != nil { Divider() }
                }
                if p.isComplete { Text("All done. Your timelapse is ready to share.").font(.callout).foregroundStyle(.secondary).padding(.top, 10) }
            }
            .frame(maxWidth: 720).padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity)
        }
    }

    private func row(_ step: TutorialStep, _ t: Tutorial, _ p: TutorialProgress) -> some View {
        let done = p.isDone(step), current = p.current == step, selected = t.callout?.step == step
        return HStack(spacing: 8) {
            Button { t.toggleDone(step) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Color.amber : .secondary)
                    .frame(width: 22, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(done ? "Mark as not done" : "Mark as done")
            .accessibilityLabel(done ? "Mark \(step.title) as not done" : "Mark \(step.title) as done")
            Button { selected ? t.closeTip() : t.showTip(step) } label: {
                HStack {
                    Text(step.title).fontWeight(current ? .semibold : .regular).strikethrough(done, color: .secondary).foregroundStyle(done ? .secondary : .primary)
                    if let key = step.shortcut { Text(key).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(step.title)\(done ? ", done" : current ? ", next step" : "")").accessibilityHint("Shows where to do this")
            if !done, let action = action(step) {
                Button(action.title, action: action.run).buttonStyle(ActionButton(prominent: current))
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 4)
        .background(selected ? Color.amber.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }

    /// Each step's one button: Open… / Play / Fix it / Show me / Add it / Export.
    private func action(_ step: TutorialStep) -> (title: String, run: () -> Void)? {
        let ui = HelpUI.shared
        switch step {
        case .openFolder: return ("Open…", { chooseFolder(model) })
        case .play: return ("Play", { model.togglePlay() })
        case .deflicker: return ("Fix it", { ui.ask("Remove the flicker", from: .drawer) })
        case .keyframe: return ("Show me", { Tutorial.shared.showTip(.keyframe) })
        case .pan: return ("Add it", { ui.ask("Add a slow pan", from: .drawer) })
        case .export: return ("Export", { ui.ask("Export", from: .drawer) })
        }
    }
}
