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

/// Short rules for the help model. The guide sections and facts come with each question.
enum HelpInstructions {
    static let text = """
        You are the help assistant inside Timelapse Studio, a Mac app that turns a folder of photos exported from Lightroom into a timelapse video.
        Answer in two to five short sentences or a short list. Use only the guide excerpts and your tools; if they don't cover it, say so.
        For questions about the user's own project, call getProjectStatus or checkSequence first.
        Whenever you tell the user to use a control, also call showMe with that control so it is highlighted in the app.
        You can't change settings or export. Tell the user which control to use instead.
        """

    /// The prompt for one question: the matching guide sections, then the question.
    static func prompt(for question: String) -> String {
        let guide = HelpGuide.relevant(to: question).map(\.text).joined(separator: "\n\n")
        return "Guide excerpts:\n\(guide)\n\nQuestion: \(question)"
    }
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
    func call(arguments: Arguments) async throws -> String { await HelpFacts.showMe(arguments.control) }
}
#endif
