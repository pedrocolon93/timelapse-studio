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
}

/// The help conversation with the on-device model. Answers stream in as they are written.
@MainActor @Observable final class HelpChat {
    private(set) var messages: [ChatMessage] = []
    private(set) var isResponding = false
    private(set) var availability = HelpAvailability.current

    @ObservationIgnored private let tools: AssistantTools
    /// The model session, kept as AnyObject because its type needs macOS 26.
    @ObservationIgnored private var session: AnyObject?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(tools: AssistantTools) { self.tools = tools }

    /// Checks again, for when Apple Intelligence was turned on meanwhile.
    func refreshAvailability() { availability = HelpAvailability.current }

    /// Starts a new conversation.
    func clear() {
        stop()
        messages = []
        session = nil
    }

    func stop() { task?.cancel(); task = nil; isResponding = false }

    /// Asks a question and streams the answer into a new message.
    func ask(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isResponding else { return }
        messages.append(ChatMessage(role: .user, text: q))
        messages.append(ChatMessage(role: .assistant, text: ""))
        isResponding = true
        task = Task { [weak self] in
            await self?.answer(q)
            self?.isResponding = false
        }
    }

    private func answer(_ q: String) async {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            defer { pointAtNamedControl() }
            do { try await stream(q) } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                // The conversation outgrew the model's memory: start over with just this question.
                session = nil
                messages.insert(ChatMessage(role: .note, text: "Started a fresh conversation to make room."), at: messages.count - 1)
                do { try await stream(q) } catch { fail(error) }
            } catch { fail(error) }
            return
        }
        #endif
        setReply(availability.message)
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private func stream(_ q: String) async throws {
        let s = (session as? LanguageModelSession) ?? LanguageModelSession(
            tools: [ProjectStatusTool(tools: tools), CheckSequenceTool(tools: tools), ShowMeTool()], instructions: HelpInstructions.text)
        session = s
        for try await snapshot in s.streamResponse(to: HelpInstructions.prompt(for: q)) {
            if Task.isCancelled { return }
            setReply(snapshot.content)
        }
    }

    @available(macOS 26, *)
    private func fail(_ error: Error) {
        if Task.isCancelled { return }
        let text: String
        switch error {
        case LanguageModelSession.GenerationError.guardrailViolation, LanguageModelSession.GenerationError.refusal:
            text = "I can’t answer that one. Try asking about the app."
        case LanguageModelSession.GenerationError.unsupportedLanguageOrLocale:
            text = "The on-device model doesn’t support this language yet."
        default:
            text = "Something went wrong: \(error.localizedDescription)"
        }
        session = nil
        setReply(text)
    }
    #endif

    /// The small model often names a control without calling showMe, so point at the one the answer names.
    private func pointAtNamedControl() {
        guard !Task.isCancelled, Tutorial.shared.highlighted == nil, let answer = messages.last(where: { $0.role == .assistant })?.text,
              let target = TutorialTarget.mentioned(in: answer) else { return }
        Tutorial.shared.highlight(target)
    }

    private func setReply(_ text: String) {
        guard let i = messages.lastIndex(where: { $0.role == .assistant }) else { return }
        messages[i].text = text
    }
}
