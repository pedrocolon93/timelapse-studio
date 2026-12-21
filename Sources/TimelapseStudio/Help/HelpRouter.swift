import Foundation
import TimelapseCore

/// Common questions the app answers itself, before the model is asked.
enum HelpIntent: Equatable {
    case checkSequence
    case fixFlicker
    case showMe(TutorialTarget)
    case start
    case export
    case shortcuts
}

/// Recognises common questions from their words. Anything else goes to the model with its tools.
enum HelpRouter {
    static func route(_ question: String) -> HelpIntent? {
        let q = " " + question.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        func has(_ words: String...) -> Bool { words.contains { q.contains($0) } }

        if has("shortcut", "keyboard", "hotkey", "key command", "which keys") { return .shortcuts }
        if has("how do i start", "how to start", "get started", "getting started", "where do i begin", "how do i begin", "first step", "where do i start") { return .start }
        if has("flicker"), has("fix", "remove", "reduce", "get rid", "less ", "stop", "still", "remaining", "left", "too much", "eliminate", "more ", "worse", "better") {
            return .fixFlicker
        }
        if has(" jump", "shak", "stutter", "any problem", "what's wrong", "whats wrong", "glitch")
            || (has("check") && has("sequence", "video", "project", "photos", "problem", "timelapse")) { return .checkSequence }
        if has("where is", "where's", "where are", "where do i", "where can i", "show me", "how do i find", "can't find", "cannot find", "find the"),
           let target = TutorialTarget.named(in: question) { return .showMe(target) }
        if has("export", "save the video", "save my video", "render", "make the video", "make a video"), has("how", "where", "can i", "save") { return .export }
        return nil
    }
}

extension TutorialTarget {
    /// Words people use for each control, beyond its names.
    var keywords: [String] {
        switch self {
        case .openFolder: ["choose folder", "open folder", "open a folder", "drop area"]
        case .playButton: ["play button", "play", "playback"]
        case .compare: ["before and after", "before/after", "compare", "original"]
        case .viewMode: ["full photo", "video frame", "view mode"]
        case .frameRate: ["frame rate", "fps"]
        case .timeline: ["timeline", "trim handle", "brightness graph"]
        case .addKeyframe: ["add keyframe", "keyframe button", "keyframe"]
        case .deflicker: ["remove flicker", "deflicker", "strength", "smoothing", "flicker setting", "flicker"]
        case .exposureRamp: ["exposure ramp", "ramp", "exposure slider", "temp", "tint"]
        case .panToggle: ["slow pan", "pan & zoom", "pan and zoom", "pan", "zoom", "ken burns"]
        case .videoSize: ["video size", "resolution", "output size", "4k", "1080"]
        case .exportButton: ["export button", "export"]
        case .undo: ["undo"]
        }
    }

    /// The control a question asks about: the longest matching name wins, so "keyframe button" beats "keyframe".
    static func named(in text: String) -> TutorialTarget? {
        let t = " " + text.lowercased().filter { $0.isLetter || $0.isNumber || " &/".contains($0) } + " "
        var best: (TutorialTarget, Int)?
        for target in allCases {
            for word in target.keywords + [target.title.lowercased()] where t.contains(" " + word + " ") || t.contains(" " + word + "s ") {
                if word.count > best?.1 ?? 0 { best = (target, word.count) }
            }
        }
        return best?.0
    }
}

/// What the app worked out for a recognised question: facts for the model to phrase, and buttons.
struct RoutedAnswer {
    /// Facts the model must stick to.
    var facts: String
    /// Shown as is when the model can't phrase it, or for lists that need no phrasing.
    var fallback: String
    var actions: [HelpAction] = []
    var highlight: TutorialTarget?
    /// Show `fallback` without asking the model.
    var direct = false
}

/// Runs a recognised question in code: the check, the highlight and the proposals.
@MainActor enum HelpRoutes {
    static func run(_ intent: HelpIntent, question: String, state s: HelpState, tools: AssistantTools) async -> RoutedAnswer {
        switch intent {
        case .shortcuts:
            let list = section("Keyboard shortcuts")
            return RoutedAnswer(facts: list, fallback: list, direct: true)
        case .start:
            if !s.hasProject {
                let facts = section("Open a folder")
                return RoutedAnswer(facts: facts, fallback: "Export your edited photos from Lightroom to a folder, then drop the folder on the window or click **Choose Folder** (⌘O).",
                                    actions: [.showMe(.openFolder)], highlight: .openFolder)
            }
            let step = Tutorial.shared.progress.current
            let next = step.map { "The next Getting started step is “\($0.title)”: \($0.tip)" } ?? "All Getting started steps are done."
            return RoutedAnswer(facts: "A project is open.\n\(next)\n\(section("Getting started"))", fallback: next,
                                actions: step.map { [.showMe($0.target)] } ?? [], highlight: step?.target)
        case .export:
            let facts = section("Export the video") + (s.canExport ? "" : "\nExport is greyed out now: \(s.hasProject ? "the trimmed range has no frames" : "no folder is open").")
            return RoutedAnswer(facts: facts, fallback: "Click **Export** in the toolbar (⌘E), pick a format and size, then the name and folder.",
                                actions: [.showMe(.exportButton)], highlight: s.hasProject ? .exportButton : nil)
        case .showMe(let target):
            let facts = "The \(target.title) control is \(target.place)\(target.inspectorSection != nil ? ", in the \(sectionName(target)) section" : ""). It is highlighted now.\n"
                + (HelpGuide.relevant(to: target.title, limit: 1).first?.text ?? "")
            let onScreen = s.hasProject || target == .openFolder
            return RoutedAnswer(facts: onScreen ? facts : "No project is open, so the \(target.title) control isn't on screen yet. Open a folder first.",
                                fallback: onScreen ? "**\(target.title)** is \(target.place). It’s highlighted now." : "Open a folder first; **\(target.title)** appears in the editor.",
                                actions: onScreen ? [.showMe(target)] : [.showMe(.openFolder)], highlight: onScreen ? target : .openFolder)
        case .checkSequence:
            guard s.hasProject else { return noProject() }
            return await check(question, s, tools)
        case .fixFlicker:
            guard s.hasProject else { return noProject() }
            return fixFlicker(s)
        }
    }

    private static func noProject() -> RoutedAnswer {
        RoutedAnswer(facts: "No project is open. The user should drop a folder of exported photos on the window first.",
                     fallback: "Open a folder of exported photos first (⌘O), then ask again.", actions: [.showMe(.openFolder)], highlight: .openFolder)
    }

    private static func section(_ title: String) -> String { HelpGuide.sections.first { $0.title == title }?.text ?? "" }
    private static func sectionName(_ t: TutorialTarget) -> String {
        switch t.inspectorSection { case "open.deflicker": "Deflicker"; case "open.ramp": "Exposure Ramp"; default: "Pan & Zoom" }
    }

    /// The deflicker change most likely to help next.
    nonisolated static func flickerProposals(_ s: HelpState) -> [HelpProposal] {
        if !s.deflickerOn { return [HelpProposal(change: .removeFlicker(true))] }
        var out: [HelpProposal] = []
        if s.strength < 0.995 { out.append(HelpProposal(change: .strength(1))) }
        else if s.flickerLeft, s.method == .trendLine { out.append(HelpProposal(change: .method(.median))) }
        if s.flickerLeft, s.smoothing > 25 { out.append(HelpProposal(change: .smoothing(21))) }
        return out
    }

    private static func fixFlicker(_ s: HelpState) -> RoutedAnswer {
        let proposals = flickerProposals(s)
        var facts = [s.deflickerOn ? "Deflicker is on: \(s.method.name), strength \(Int((s.strength * 100).rounded()))%, smoothing \(s.smoothing) frames." : "Deflicker is off."]
        if s.measuring { facts.append("Brightness is still being measured.") }
        else { facts.append(s.jumps.isEmpty ? "No visible brightness jumps are left after the corrections." : "\(s.jumps.count) visible brightness jumps are left; the biggest is at \(s.jumps[0].timecode) (frame \(s.jumps[0].frame)).") }
        facts.append(proposals.isEmpty ? "No setting change is proposed; any remaining flicker comes from the photos themselves (different edits or Auto settings in Lightroom)." :
                        "Proposed, as buttons the user can click: " + proposals.map(\.title).joined(separator: "; ") + ".")
        facts.append(section("Remove flicker"))
        var actions = proposals.map(HelpAction.change)
        if let j = s.jumps.first { actions.append(.goTo(frame: j.frame, timecode: j.timecode)) }
        actions.append(.showMe(.deflicker))
        let fallback = proposals.first.map { "Click **\($0.title)** below. Press B to compare before and after." }
            ?? "Deflicker is already at full strength. Flicker that is left comes from the photos: sync the same settings in Lightroom and export again."
        return RoutedAnswer(facts: facts.joined(separator: "\n"), fallback: fallback, actions: actions, highlight: .deflicker)
    }

    private static func check(_ question: String, _ s: HelpState, _ tools: AssistantTools) async -> RoutedAnswer {

        let report: [String: Any]
        do { report = try await tools.check() } catch {
            return RoutedAnswer(facts: error.localizedDescription, fallback: error.localizedDescription)
        }
        let t2 = tools.model.timeline
        var facts = HelpFacts.check(report) { HelpState.clock($0 - 1, t2) }
        let state = HelpState.read(tools.model, tools.job) // measured now
        var actions: [HelpAction] = []
        var near: HelpState.Jump?
        if let asked = askedTime(question) {
            near = state.jumps.min { abs(seconds($0.timecode) - asked) < abs(seconds($1.timecode) - asked) }
            if let n = near, abs(seconds(n.timecode) - asked) <= 2 {
                facts += "\nAt \(n.timecode), the user's time: a brightness jump of \(String(format: "%+.2f", n.ev)) EV at frame \(n.frame) (\(t2.frames.indices.contains(n.frame - 1) ? t2.frames[n.frame - 1].name : ""))."
            } else {
                facts += "\nNo visible brightness jump within 2 seconds of the time the user asked about."
                near = nil
            }
        }
        if let j = near ?? state.jumps.first { actions.append(.goTo(frame: j.frame, timecode: j.timecode)) }
        let proposals = state.jumps.isEmpty ? [] : flickerProposals(state)
        actions += proposals.map(HelpAction.change)
        if !proposals.isEmpty { facts += "\nProposed, as buttons the user can click: " + proposals.map(\.title).joined(separator: "; ") + "." }
        let fallback = state.jumps.isEmpty ? "No visible brightness jumps are left in the video."
            : "\(state.jumps.count) brightness jumps are left; the biggest is at \(state.jumps[0].timecode). " + (proposals.first.map { "Try **\($0.title)**." } ?? "Check those photos in Lightroom.")
        return RoutedAnswer(facts: facts, fallback: fallback, actions: actions)
    }

    /// A time like 0:26 or 1:02:10 in the question, in seconds.
    nonisolated static func askedTime(_ q: String) -> Int? {
        guard let m = q.firstMatch(of: #/(\d{1,2}):(\d{2})/#) else { return nil }
        return Int(m.output.1)! * 60 + Int(m.output.2)!
    }
    private static func seconds(_ clock: String) -> Int { askedTime(clock) ?? 0 }
}
