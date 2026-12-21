import SwiftUI

/// Where the help conversation is shown: the command bar over the preview and the drawer under it.
/// Both show the one shared `HelpChat`.
@MainActor @Observable final class HelpUI {
    static let shared = HelpUI()

    enum Bar { case closed, open, pill }
    enum Tab { case ask, gettingStarted }
    enum Field { case bar, drawer }
    /// Asks a field to take the cursor; `n` makes each request new.
    struct FocusRequest: Equatable { var field: Field; var n: Int }

    private(set) var chat: HelpChat?
    private(set) var bar = Bar.closed
    var drawerOpen = false
    var tab = Tab.ask
    /// The guide instead of the conversation, in the drawer's Ask tab (or the bar, on the start screen).
    var showGuide = false
    /// The open drawer's height, as a share of the editor's.
    var drawerShare = 0.4
    /// The editor has the drawer. Without it (the start screen) the bar shows whole answers.
    var hasDrawer: Bool { chat?.tools.model.project != nil }
    private(set) var focusRequest: FocusRequest?
    /// What is typed in the bar. Typing keeps the bar open.
    var barDraft = "" { didSet { if barDraft.isEmpty != oldValue.isEmpty { scheduleCollapse() } } }

    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var handedOff = false

    /// Makes the shared conversation. Called once at launch.
    func configure(model: AppModel, job: ExportJob) {
        guard chat == nil else { return }
        let chat = HelpChat(tools: AssistantTools(model: model, job: job))
        chat.onFinish = { [weak self] in self?.finished($0) }
        self.chat = chat
    }

    // MARK: Command bar

    /// ⌘K: opens the bar with the cursor in it.
    func openBar() {
        chat?.refreshAvailability()
        collapseTask?.cancel()
        handedOff = false
        showGuide = false
        bar = .open
        focus(.bar)
    }

    /// The toolbar ?: opens the bar, or shrinks it.
    func toggleBar() { bar == .open ? collapse() : openBar() }

    /// Esc or the timer: the bar shrinks to its pill, or closes when there is nothing to show.
    func collapse() {
        collapseTask?.cancel()
        guard bar != .closed else { return }
        bar = handedOff || barAnswer == nil ? .closed : .pill
        barDraft = ""
        if bar == .pill { later(BarRules.pillLifetime) { ui in if ui.bar == .pill { ui.bar = .closed } } }
    }

    /// The pill goes away when the user clicks elsewhere.
    func dismissPill() { if bar == .pill { collapseTask?.cancel(); bar = .closed } }

    /// The last answer to a request typed in the bar, if it is also the conversation's last.
    var barAnswer: ChatMessage? {
        guard let last = chat?.messages.last(where: { $0.role == .assistant }), last.fromBar else { return nil }
        return last
    }

    /// Restarts the collapse timer, after typing or a click in the bar.
    func interacted() { if bar == .open { scheduleCollapse() } }

    // MARK: Drawer

    /// Opens the drawer on a tab. `guide` shows the guide in the Ask tab.
    func openDrawer(_ tab: Tab = .ask, guide: Bool = false) {
        chat?.refreshAvailability()
        self.tab = tab
        showGuide = guide
        drawerOpen = true
        if bar == .open { collapseTask?.cancel(); bar = .closed; barDraft = "" }
        if tab == .ask, !guide { focus(.drawer) }
    }

    /// Help ▸ Ask: the drawer in the editor, the bar elsewhere.
    func showAsk(guide: Bool = false) {
        if hasDrawer { openDrawer(guide: guide) } else { openBar(); showGuide = guide }
    }

    // MARK: Asking

    /// Sends a question or command from a field. The section ? buttons and the jump notice ask in the drawer.
    func ask(_ text: String, from field: Field) {
        guard let chat else { return }
        if chat.isResponding { chat.stop() }
        if field == .drawer, hasDrawer { openDrawer() } else { collapseTask?.cancel(); handedOff = false; bar = .open }
        showGuide = false
        chat.ask(text, fromBar: field == .bar || !hasDrawer)
        // Questions go to the drawer straight away; the answer streams in there.
        if field == .bar, hasDrawer, HelpCommand.isQuestion(text), let answer = chat.messages.last { handOff(answer) }
    }

    /// After a bar answer: hand it to the drawer if it is long, then close the bar after a while.
    private func finished(_ answer: ChatMessage) {
        guard answer.fromBar, bar == .open, let chat else { return }
        let request = chat.messages.last { $0.role == .user }?.text ?? ""
        if hasDrawer, !answer.handedOff, answer.confirm == nil, BarRules.handsOff(request: request, reply: answer.text) { handOff(answer) }
        scheduleCollapse()
    }

    /// "Continued in the drawer ↓": the drawer opens on the answer and takes the cursor.
    private func handOff(_ answer: ChatMessage) {
        chat?.markHandedOff(answer.id)
        handedOff = true
        tab = .ask; showGuide = false; drawerOpen = true
        focus(.drawer)
    }

    private func scheduleCollapse() {
        collapseTask?.cancel()
        guard bar == .open, let chat, let answer = barAnswer else { return }
        // On the start screen, long answers stay until the user closes the bar.
        if !hasDrawer, BarRules.handsOff(request: chat.messages.last { $0.role == .user }?.text ?? "", reply: answer.text) { return }
        let waiting = answer.confirm?.status == .waiting || chat.tools.job.isRunning
        guard let delay = BarRules.collapseDelay(handedOff: handedOff, waiting: waiting, responding: chat.isResponding, typing: !barDraft.isEmpty) else { return }
        later(delay) { ui in
            guard ui.bar == .open, ui.barAnswer?.confirm?.status != .waiting else { return }
            if ui.handedOff { ui.bar = .closed; ui.barDraft = "" } else { ui.collapse() }
        }
    }

    private func later(_ delay: Duration, _ then: @escaping (HelpUI) -> Void) {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled, let self { then(self) }
        }
    }

    private func focus(_ field: Field) { focusRequest = FocusRequest(field: field, n: (focusRequest?.n ?? 0) + 1) }
}

/// A small ? button that asks about something in the drawer.
struct AskButton: View {
    let question: String
    /// Runs first, like closing a sheet that would hide the answer.
    var before: (() -> Void)?
    var body: some View {
        Button { before?(); HelpUI.shared.ask(question, from: .drawer) } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).focusable(false)
        .help(question).accessibilityLabel("Ask: \(question)")
    }
}
