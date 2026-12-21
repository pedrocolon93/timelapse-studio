import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// One line of the help conversation.
struct ChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant, note }
    let id = UUID()
    var role: Role
    var text: String
    /// Buttons under an answer.
    var actions: [HelpAction] = []
    /// Actions already clicked, by id.
    var done: Set<String> = []
    /// An answer to "Tell me more", which doesn't offer more again.
    var isDetail = false
    /// Typed in the command bar; the drawer tags it "From ⌘K".
    var fromBar = false
    /// Changes made for this request, as cards with Undo.
    var cards: [ActionCard] = []
    /// An export or leave-out waiting for Confirm.
    var confirm: ConfirmCard?
    /// The bar moved this answer to the drawer.
    var handedOff = false
    /// The model wasn't available; offers the guide.
    var offersGuide = false
}

/// The help conversation, shared by the command bar and the drawer. Commands (`HelpCommand`) and common questions
/// (`HelpRouter`) are worked out in code first; the on-device model phrases those and answers the rest. Answers stream in.
@MainActor @Observable final class HelpChat {
    /// Changed only by HelpChat and its extensions.
    var messages: [ChatMessage] = []
    private(set) var isResponding = false
    private(set) var availability = HelpAvailability.current

    @ObservationIgnored let tools: AssistantTools
    @ObservationIgnored private let sink = HelpActionSink()
    /// The model session, kept as AnyObject because its type needs macOS 26.
    @ObservationIgnored private var session: AnyObject?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Changes the model proposes are made straight away as cards: for requests typed in the bar that aren't questions.
    @ObservationIgnored private var applyChanges = false
    /// Called with the answer when a request is finished.
    @ObservationIgnored var onFinish: ((ChatMessage) -> Void)?

    init(tools: AssistantTools) { self.tools = tools }

    /// Checks again, for when Apple Intelligence was turned on meanwhile.
    func refreshAvailability() { availability = HelpAvailability.current }

    /// What the app shows now.
    var state: HelpState { HelpState.read(tools.model, tools.job) }

    /// Starts a new conversation.
    func clear() {
        stop()
        messages = []
        session = nil
    }

    func stop() { task?.cancel(); task = nil; isResponding = false }

    /// Asks a question or gives a command, and streams the answer into a new message.
    func ask(_ question: String, fromBar: Bool = false) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isResponding else { return }
        cancelWaiting()
        applyChanges = fromBar && !HelpCommand.isQuestion(q)
        start(shown: q, fromBar: fromBar) { await $0.answer(q) }
    }

    /// Asks for a longer version of the last answer.
    func tellMeMore() {
        guard !isResponding, let last = messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else { return }
        applyChanges = false
        start(shown: "Tell me more", detail: true) { await $0.explainMore(last.text) }
    }

    private func start(shown: String, detail: Bool = false, fromBar: Bool = false, _ work: @escaping (HelpChat) async -> Void) {
        messages.append(ChatMessage(role: .user, text: shown, fromBar: fromBar))
        messages.append(ChatMessage(role: .assistant, text: "", isDetail: detail, fromBar: fromBar))
        isResponding = true
        _ = sink.take()
        task = Task { [weak self] in
            guard let self else { return }
            await work(self)
            if !Task.isCancelled { self.addActions(self.sink.take()) }
            self.isResponding = false
            if !Task.isCancelled, let last = self.messages.last(where: { $0.role == .assistant }) { self.onFinish?(last) }
        }
    }

    // MARK: Answering

    private func answer(_ q: String) async {
        let state = self.state
        if let command = HelpCommand.parse(q, state: state) { run(command); return }
        if let intent = HelpRouter.route(q) {
            let routed = await HelpRoutes.run(intent, question: q, state: state, tools: tools)
            guard !Task.isCancelled else { return }
            addActions(routed.actions)
            if let h = routed.highlight { Tutorial.shared.highlight(h) }
            if routed.direct || availability != .available { setReply(routed.fallback); return }
            await generate(HelpInstructions.routed(q, facts: routed.facts, buttons: messages.last?.actions.map(\.title) ?? []), fallback: routed.fallback)
            return
        }
        guard availability == .available else { offerGuide(); return }
        await generate(HelpInstructions.prompt(for: q, context: state.contextText) + (applyChanges ? "\n\n" + HelpInstructions.applies : ""), fallback: nil)
        offerNamedChanges()
        pointAtNamedControl()
    }

    private func explainMore(_ answer: String) async {
        guard availability == .available else { offerGuide(); return }
        await generate(HelpInstructions.prompt(for: "", context: state.contextText, more: String(answer.prefix(500))), fallback: nil)
        offerNamedChanges()
    }

    /// Streams the model's answer. On failure shows `fallback` if there is one, or why it failed.
    private func generate(_ prompt: String, fallback: String?) async {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            do { try await stream(prompt) } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                // The conversation outgrew the model's memory: start over with just this question.
                session = nil
                messages.insert(ChatMessage(role: .note, text: "Started a fresh conversation to make room."), at: messages.count - 1)
                do { try await stream(prompt) } catch { fail(error, fallback) }
            } catch { fail(error, fallback) }
            return
        }
        #endif
        setReply(fallback ?? availability.message)
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private func stream(_ prompt: String) async throws {
        let model = tools.model, job = tools.job
        let s = (session as? LanguageModelSession) ?? LanguageModelSession(
            tools: [ProjectStatusTool(tools: tools), CheckSequenceTool(tools: tools), ShowMeTool(sink: sink), SearchHelpTool(), ReadScreenTool(state: { HelpState.read(model, job) }),
                    ProposeChangeTool(sink: sink, state: { HelpState.read(model, job) })],
            instructions: HelpInstructions.text)
        session = s
        for try await snapshot in s.streamResponse(to: prompt) {
            if Task.isCancelled { return }
            setReply(snapshot.content)
            addActions(sink.take())
        }
    }

    @available(macOS 26, *)
    private func fail(_ error: Error, _ fallback: String?) {
        if Task.isCancelled { return }
        session = nil
        if let fallback { setReply(fallback); return }
        switch error {
        case LanguageModelSession.GenerationError.guardrailViolation, LanguageModelSession.GenerationError.refusal:
            setReply("I can’t answer that one. Try asking about the app.")
        case LanguageModelSession.GenerationError.unsupportedLanguageOrLocale:
            setReply("The on-device model doesn’t support this language yet.")
        default:
            setReply("Something went wrong: \(error.localizedDescription)")
        }
    }
    #endif

    /// Turns a change the answer names into a button, as if the model had called proposeChange.
    private func offerNamedChanges() {
        guard !Task.isCancelled, let answer = messages.last(where: { $0.role == .assistant })?.text else { return }
        addActions(sink.take() + HelpProposal.mentioned(in: answer, state: state).map(HelpAction.change))
    }

    /// The small model often names a control without calling showMe, so point at the one the answer names.
    private func pointAtNamedControl() {
        guard !Task.isCancelled, Tutorial.shared.highlighted == nil, let answer = messages.last(where: { $0.role == .assistant })?.text,
              let target = TutorialTarget.mentioned(in: answer) else { return }
        Tutorial.shared.highlight(target)
        addActions([.showMe(target)])
    }

    func setReply(_ text: String) {
        guard let i = messages.lastIndex(where: { $0.role == .assistant }) else { return }
        messages[i].text = HelpAnswerCleaner.clean(text)
    }

    /// Says why the model can't answer and offers the guide.
    private func offerGuide() {
        setReply(availability.message)
        if let i = messages.lastIndex(where: { $0.role == .assistant }) { messages[i].offersGuide = true }
    }

    /// Adds buttons under the answer. For bar requests, proposed changes are made now as cards instead.
    private func addActions(_ more: [HelpAction]) {
        guard !more.isEmpty, let i = messages.lastIndex(where: { $0.role == .assistant }) else { return }
        var buttons = more
        if applyChanges {
            buttons = more.filter { if case .change(let p) = $0 { makeChange(p, in: i); return false } else { return true } }
        }
        messages[i].actions = HelpAction.merge(messages[i].actions, buttons)
    }

    // MARK: Buttons

    /// Carries out a button under an answer. Changes happen here, on the user's click, as one undo step each.
    func perform(_ action: HelpAction, in message: ChatMessage.ID) {
        guard let i = messages.firstIndex(where: { $0.id == message }) else { return }
        switch action {
        case .change(let p):
            guard !messages[i].done.contains(action.id) else { return }
            do {
                try tools.apply(p)
                messages[i].done.insert(action.id)
                Tutorial.shared.highlight(p.target, title: "Changed", text: "\(p.title). Press ⌘Z to undo.", seconds: 6)
            } catch {
                messages.append(ChatMessage(role: .note, text: error.localizedDescription))
            }
        case .showMe(let t): Tutorial.shared.highlight(t)
        case .goTo(let frame, _):
            tools.model.seek(frame - 1)
            Tutorial.shared.highlight(.timeline, title: "Frame \(frame)", text: "The playhead is on the jump. Press ← and → to step through it.", seconds: 6)
        }
    }
}
