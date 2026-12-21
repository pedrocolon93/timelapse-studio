import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether Apple's on-device model can answer questions, and if not, why.
enum HelpAvailability: Equatable {
    case available, needsNewerMacOS, deviceNotEligible, appleIntelligenceOff, modelNotReady, unavailable

    /// One sentence for the help panel.
    var message: String {
        switch self {
        case .available: "Answers come from Apple’s on-device model. Nothing leaves your Mac."
        case .needsNewerMacOS: "Asking questions needs macOS 26 or later, so here is the guide instead."
        case .deviceNotEligible: "This Mac can’t run Apple Intelligence, so here is the guide instead."
        case .appleIntelligenceOff: "Turn on Apple Intelligence in System Settings to ask questions; until then, here is the guide."
        case .modelNotReady: "Apple Intelligence is still getting ready on this Mac, so try again later; here is the guide meanwhile."
        case .unavailable: "Apple’s on-device model isn’t available right now, so here is the guide instead."
        }
    }

    /// The current state of the system model.
    @MainActor static var current: HelpAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.deviceNotEligible): return .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceOff
            case .unavailable(.modelNotReady): return .modelNotReady
            case .unavailable: return .unavailable
            }
        }
        #endif
        return .needsNewerMacOS
    }
}

/// Short rules for the help model. The guide sections, app state and facts come with each question.
enum HelpInstructions {
    static let text = """
        You are the help assistant inside Timelapse Studio, a Mac app that turns a folder of photos exported from Lightroom into a timelapse video.
        Be brief: at most three short sentences, or at most three numbered steps. Mention a keyboard shortcut only if the guide lists it; never invent one.
        Use only the guide, the app state, the facts and your tools. Look things up with searchHelp; if nothing covers it, say so.
        For the user's project call getProjectStatus or checkSequence. For what is on screen, like "this switch" or "greyed out", call readScreen.
        When you tell the user to use a control, call showMe. When a setting change would help, call proposeChange: it adds a button the user can click.
        You can't change anything yourself. Never say you changed a setting.
        Write for a photographer, in plain words. Your tools, the app state and the guide are private: never name a tool, never mention "app state", "facts" or "guide excerpts", and never describe what you looked up. Just give the answer.
        Name controls the way the app shows them, such as "the Strength slider under Deflicker". To point at a button under your answer, say "click Show me" or the button's own words.
        """

    /// Added to a request typed in the command bar, whose proposals are made straight away.
    static let applies = "This is a request to change something. Changes you propose with proposeChange are made right away and shown with an Undo button, so say in one short sentence what changed. If no setting does it, say so."

    /// The prompt for one question: the app's state, the matching guide sections, then the question.
    static func prompt(for question: String, context: String = "", more: String? = nil) -> String {
        if let more {
            return "App state:\n\(context)\n\nThe user wants more detail on your last answer: “\(more)”. Explain it in plain words, in up to six sentences or steps, adding anything not said before. Don't repeat the last answer, don't name tools or say what you looked up, and only mention a button that is really shown under your answer."
        }
        let guide = HelpGuide.relevant(to: question).map(\.text).joined(separator: "\n\n")
        return (context.isEmpty ? "" : "App state:\n\(context)\n\n") + "Guide excerpts:\n\(guide)\n\nQuestion: \(question)"
    }

    /// The prompt for a question the app already worked out: the model only puts the facts into words.
    static func routed(_ question: String, facts: String, buttons: [String]) -> String {
        """
        Facts the app found just now (don't call tools; use only these):
        \(facts)
        \(buttons.isEmpty ? "" : "Buttons shown under your answer: \(buttons.joined(separator: "; ")). Refer to them; don't repeat their effect as done.")

        Question: \(question)
        Answer in at most three short sentences, in plain words. Don't mention these facts or how they were found; just tell the user.
        """
    }
}

/// Removes tool talk that the small model sometimes writes anyway, such as "readScreen lists…" or "ProposeChange: …".
enum HelpAnswerCleaner {
    static let toolNames = ["getProjectStatus", "checkSequence", "showMe", "searchHelp", "readScreen", "proposeChange"]

    static func clean(_ text: String) -> String {
        let names = toolNames.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        var lines: [String] = []
        for raw in text.components(separatedBy: "\n") {
            var line = raw
            // "ProposeChange: Set strength…" keeps what follows the label.
            line = line.replacingOccurrences(of: "^(\\s*(?:[-*•]|\\d+\\.)?\\s*)(?:\(names))\\s*:\\s*", with: "$1", options: [.regularExpression, .caseInsensitive])
            // A line that only reports a lookup, like "readScreen lists Deflicker: …", says nothing to the user.
            if line.range(of: "\\b(?:\(names))\\b", options: [.regularExpression, .caseInsensitive]) != nil {
                let stripped = line.replacingOccurrences(of: "\\s*\\((?:via |using |from )?(?:\(names))\\)", with: "", options: [.regularExpression, .caseInsensitive])
                if stripped.range(of: "\\b(?:\(names))\\b", options: [.regularExpression, .caseInsensitive]) != nil { continue }
                line = stripped
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Collects the buttons the model's tools propose while it answers.
@MainActor final class HelpActionSink {
    private(set) var actions: [HelpAction] = []
    func add(_ a: HelpAction) { actions = HelpAction.merge(actions, [a]) }
    func take() -> [HelpAction] { defer { actions = [] }; return actions }
}

#if canImport(FoundationModels)
/// getProjectStatus: a read-only summary of the open project.
@available(macOS 26, *)
struct ProjectStatusTool: Tool {
    let tools: AssistantTools
    let name = "getProjectStatus"
    let description = "Reads the open project: frame count, deflicker settings, exposure keyframes, pan, video settings and folder problems."
    @Generable struct Arguments {}
    func call(arguments: Arguments) async throws -> String { await HelpFacts.projectStatus(tools) }
}

/// checkSequence: brightness and colour jumps in the open project.
@available(macOS 26, *)
struct CheckSequenceTool: Tool {
    let tools: AssistantTools
    let name = "checkSequence"
    let description = "Looks for brightness and colour jumps between frames, before and after the app's corrections, and missing or damaged photos."
    @Generable struct Arguments {}
    func call(arguments: Arguments) async throws -> String { await HelpFacts.sequenceCheck(tools) }
}

/// showMe: highlights a control in the app. The only thing the help model can do to the app.
@available(macOS 26, *)
struct ShowMeTool: Tool {
    let name = "showMe"
    let description = "Highlights a control in the app so the user can find it. Call it whenever your answer tells the user to use a control."
    @Generable struct Arguments {
        @Guide(description: "The control to highlight.", .anyOf(TutorialTarget.allCases.map(\.title)))
        var control: String
    }
    let sink: HelpActionSink
    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            if let t = TutorialTarget(name: arguments.control) { sink.add(.showMe(t)) }
            return HelpFacts.showMe(arguments.control)
        }
    }
}

/// searchHelp: looks up the bundled guide.
@available(macOS 26, *)
struct SearchHelpTool: Tool {
    let name = "searchHelp"
    let description = "Searches the Timelapse Studio guide and returns the best matching sections."
    @Generable struct Arguments {
        @Guide(description: "A few words to look up, like \"trim\" or \"export ProRes\".")
        var query: String
    }
    func call(arguments: Arguments) async throws -> String { HelpGuide.search(arguments.query) }
}

/// readScreen: what the app's window shows now.
@available(macOS 26, *)
struct ReadScreenTool: Tool {
    let state: @MainActor @Sendable () -> HelpState
    let name = "readScreen"
    let description = "Lists the controls visible in the app window now, with their values and whether they are greyed out."
    @Generable struct Arguments {}
    func call(arguments: Arguments) async throws -> String { await MainActor.run { ScreenReader.read(state()) } }
}

/// proposeChange: records a change as a button under the answer. It never changes anything itself.
@available(macOS 26, *)
struct ProposeChangeTool: Tool {
    let sink: HelpActionSink
    let state: @MainActor @Sendable () -> HelpState
    let name = "proposeChange"
    let description = "Offers the user a button that makes one setting change when clicked. Nothing changes unless the user clicks it."
    @Generable struct Arguments {
        @Guide(description: "The setting to change.", .anyOf(HelpProposal.settings))
        var setting: String
        @Guide(description: "The new value: on or off, a percentage like 100%, a number of frames, a method name, or a keyframe exposure in EV.")
        var value: String
        @Guide(description: "For keyframe: the frame number. Leave out for the current frame.")
        var frame: Int?
    }
    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            do {
                let p = try HelpProposal.make(setting: arguments.setting, value: arguments.value, frame: arguments.frame, state: state())
                sink.add(.change(p))
                return "A button “\(p.title)” is shown under your answer. Nothing has changed; the user decides."
            } catch { return "Not proposed: \(error.localizedDescription)" }
        }
    }
}
#endif
