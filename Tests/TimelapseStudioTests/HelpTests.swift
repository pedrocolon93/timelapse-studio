import Foundation
import Testing
import TimelapseCore
@testable import TimelapseStudio

@Suite struct TutorialProgressTests {
    @Test func tappingTheCircleTicksAndUnticksAStep() {
        var p = TutorialProgress()
        p.toggle(.deflicker)
        #expect(p.isDone(.deflicker) && p.current == .openFolder && p.count == 1)
        p.toggle(.deflicker)
        #expect(!p.isDone(.deflicker) && p.count == 0)
    }

    @Test func startsAtOpeningAFolder() {
        let p = TutorialProgress()
        #expect(p.current == .openFolder && p.count == 0 && p.total == 6 && !p.isComplete)
    }

    @Test func ticksOffWhatTheUserDid() {
        var p = TutorialProgress()
        #expect(p.update(TutorialSignals(hasProject: true)) == [.openFolder])
        #expect(p.current == .play)
        // Steps can be done out of order, and stay done when the state goes back.
        #expect(p.update(TutorialSignals(hasProject: true, hasKeyframe: true)) == [.keyframe])
        #expect(p.update(TutorialSignals()) == [])
        #expect(p.isDone(.keyframe) && p.current == .play && p.count == 2)
        p.update(TutorialSignals(isPlaying: true, triedDeflicker: true, panEnabled: true, exported: true))
        #expect(p.isComplete && p.current == nil && p.count == 6)
    }

    @Test func savesAsRawValuesInOrder() {
        let p = TutorialProgress(done: [.pan, .openFolder])
        #expect(p.saved == ["openFolder", "pan"])
        #expect(TutorialProgress(saved: ["pan", "openFolder", "somethingNew"]) == p)
    }

    @Test func everyStepPointsAtAControl() {
        for step in TutorialStep.allCases { #expect(!step.tip.isEmpty && !step.title.isEmpty && TutorialSignals().shows(step) == false) }
        #expect(TutorialStep.export.target == .exportButton && TutorialStep.keyframe.shortcut == "K")
    }

    @Test func findsControlsByName() {
        #expect(TutorialTarget(name: "deflicker") == .deflicker)
        #expect(TutorialTarget(name: "Remove flicker") == .deflicker)
        #expect(TutorialTarget(name: "export button") == .exportButton && TutorialTarget(name: "brightness graph") == nil)
        #expect(TutorialTarget(name: "exportButton") == .exportButton)
        #expect(TutorialTarget(name: "Slow Pan") == .panToggle)
    }
}

@MainActor @Suite struct TutorialTests {
    let defaults = UserDefaults(suiteName: "tutorial-\(UUID().uuidString)")!

    @Test func pointsAtTheDropAreaOnTheStartScreen() {
        let t = Tutorial(defaults: defaults)
        t.update(TutorialSignals())
        #expect(t.callout?.step == .openFolder && t.highlighted == .openFolder)
        t.closeTip() // Skip closes it and it stays closed
        t.update(TutorialSignals())
        #expect(t.callout == nil && !t.isHidden)
    }

    @Test func movesTheTipOnWhenAStepIsDone() {
        let t = Tutorial(defaults: defaults)
        t.update(TutorialSignals())
        t.update(TutorialSignals(hasProject: true))
        #expect(t.callout?.step == .play && t.progress.count == 1)
        // A tip the user didn't ask for doesn't appear when some other step is done.
        t.closeTip()
        t.update(TutorialSignals(hasProject: true, panEnabled: true))
        #expect(t.callout == nil && t.progress.count == 2)
        #expect(Tutorial(defaults: defaults).progress.count == 2) // saved
    }

    @Test func stepsGoForwardAndBackWithinBounds() {
        #expect(TutorialStep.openFolder.previous == nil && TutorialStep.openFolder.next == .play)
        #expect(TutorialStep.export.next == nil && TutorialStep.export.previous == .pan && TutorialStep.deflicker.number == 3)
    }

    @Test func nextAndPreviousMoveTheTipWithoutTickingSteps() {
        let t = Tutorial(defaults: defaults)
        t.update(TutorialSignals(hasProject: true))
        t.showTip(.deflicker)
        t.next()
        #expect(t.callout?.step == .keyframe && t.highlighted == .addKeyframe && !t.progress.isDone(.deflicker))
        t.previous(); t.previous()
        #expect(t.callout?.step == .play && t.highlighted == .playButton)
        t.previous(); t.previous() // stays on the first step
        #expect(t.callout?.step == .openFolder)
        t.showTip(.export)
        t.next() // Done on the last step closes the tip
        #expect(t.callout == nil && t.progress.count == 1)
        t.next(); t.previous() // nothing to move without a tip
        #expect(t.callout == nil)
    }

    @Test func hidingLastsUntilShownAgain() {
        let t = Tutorial(defaults: defaults)
        t.update(TutorialSignals(hasProject: true))
        t.showTip(.deflicker)
        t.hide()
        #expect(t.isHidden && t.callout == nil)
        t.update(TutorialSignals())
        #expect(t.callout == nil)
        #expect(Tutorial(defaults: defaults).isHidden)
        t.show(reset: true)
        #expect(!t.isHidden && t.isExpanded && t.progress.count == 0 && !Tutorial(defaults: defaults).isHidden)
    }

    @Test func highlightingOpensTheAdjustmentsPanel() async throws {
        defaults.set(false, forKey: "showInspector"); defaults.set(false, forKey: "open.pan")
        let t = Tutorial(defaults: defaults)
        t.highlight(.videoSize, seconds: 0.05)
        #expect(t.highlighted == .videoSize && t.callout?.step == nil)
        #expect(defaults.bool(forKey: "showInspector") && defaults.bool(forKey: "open.pan"))
        for _ in 0..<60 where t.highlighted != nil { try await Task.sleep(for: .seconds(0.05)) }
        #expect(t.highlighted == nil) // notes close by themselves
    }
}

@MainActor @Suite struct HelpTests {
    @Test func embeddedGuideMatchesTheDocs() throws {
        let docs = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/HELP.md")
        let text = try String(contentsOf: docs, encoding: .utf8)
        #expect(text.trimmingCharacters(in: .newlines) == HelpGuide.markdown.trimmingCharacters(in: .newlines),
                "Run scripts/make-help-guide.sh after editing docs/HELP.md")
    }

    @Test func splitsTheGuideIntoSections() {
        let s = HelpGuide.parse("# Title\nIntro.\n## One\nFirst.\n\n## Two\n- a\n- b\n")
        #expect(s == [.init(title: "About", body: "Intro."), .init(title: "One", body: "First."), .init(title: "Two", body: "- a\n- b")])
        let titles = HelpGuide.sections.map(\.title)
        #expect(titles.contains("Remove flicker") && titles.contains("Common problems") && titles.contains("Keyboard shortcuts"))
    }

    @Test func picksSectionsThatMatchTheQuestion() {
        #expect(HelpGuide.relevant(to: "How do I fix flicker?").map(\.title).contains("Remove flicker"))
        #expect(HelpGuide.relevant(to: "Why does my video jump?").map(\.title).contains("Common problems"))
        #expect(HelpGuide.relevant(to: "How do I export to ProRes?").first?.title == "Export the video")
        #expect(HelpGuide.relevant(to: "zzz qqq").map(\.title) == ["Common problems"])
        #expect(HelpGuide.relevant(to: "keyframe", limit: 1).count == 1)
    }

    @Test func promptCarriesTheGuideAndQuestion() {
        let p = HelpInstructions.prompt(for: "How do I fix flicker?")
        #expect(p.hasSuffix("Question: How do I fix flicker?") && p.contains("## Remove flicker"))
        #expect(p.count < 4000) // the on-device model has a small context
    }

    @Test func explainsWhyTheModelIsUnavailable() {
        let all: [HelpAvailability] = [.available, .needsNewerMacOS, .deviceNotEligible, .appleIntelligenceOff, .modelNotReady, .unavailable]
        #expect(Set(all.map(\.message)).count == all.count)
        #expect(HelpAvailability.appleIntelligenceOff.message.contains("System Settings"))
        _ = HelpAvailability.current // doesn't crash on any macOS
    }

    @Test func findsTheControlAnAnswerNames() {
        #expect(TutorialTarget.mentioned(in: "Use the **Remove flicker** option.") == .deflicker)
        #expect(TutorialTarget.mentioned(in: "Press **Export** in the toolbar.") == .exportButton)
        #expect(TutorialTarget.mentioned(in: "The setting is in **Pan & Zoom**, next to Deflicker.") == .panToggle)
        #expect(TutorialTarget.mentioned(in: "Export your photos again, then raise Deflicker strength.") == .deflicker)
        #expect(TutorialTarget.mentioned(in: "Turn on slow pan, then check the video size.") == .panToggle)
        #expect(TutorialTarget.mentioned(in: "Export your photos from Lightroom and play them.") == nil)
    }

    @Test func showMeHighlightsKnownControlsOnly() {
        let t = Tutorial(defaults: UserDefaults(suiteName: "help-\(UUID().uuidString)")!)
        #expect(HelpFacts.showMe("the moon", tutorial: t).hasPrefix("There is no control") && t.highlighted == nil)
        #expect(HelpFacts.showMe("deflicker", tutorial: t).contains("Adjustments panel") && t.highlighted == .deflicker)
    }

    @Test func summarisesTheProjectForTheModel() async throws {
        let base = AppModelTests()
        let m = base.model(), tools = AssistantTools(model: m, job: ExportJob())
        #expect(HelpFacts.projectStatus(tools).hasPrefix("No project is open"))
        let opened = try await base.opened()
        let t2 = AssistantTools(model: opened, job: ExportJob())
        opened.seek(3); opened.addKeyframe()
        let status = HelpFacts.projectStatus(t2)
        #expect(status.contains("10 photos") && status.contains("Deflicker: on, Trend line, strength 100%"))
        #expect(status.contains("Exposure keyframes: 1 (frame 4") && status.contains("Slow pan: off") && status.contains("Folder problems: none"))
        let check = await HelpFacts.sequenceCheck(t2)
        #expect(check.hasPrefix("Checked 10 frames.") && check.contains("Colour jumps: none"))
    }
}

/// Asks the real on-device model a few questions. Run with HELP_MODEL_LIVE=1 scripts/test.sh --filter LiveHelp
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["HELP_MODEL_LIVE"] != nil)) struct LiveHelpTests {
    @Test func answersQuestions() async throws {
        print("Availability: \(HelpAvailability.current)")
        try #require(HelpAvailability.current == .available)
        let m = try await HelpActionTests().stepped()
        m.edit { $0.deflicker.strength = 0.4 }
        m.seek(5)
        let chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        func ask(_ q: String?) async throws {
            let clock = ContinuousClock.now
            if let q { chat.ask(q) } else { chat.tellMeMore() }
            while chat.isResponding { try await Task.sleep(for: .milliseconds(100)) }
            let a = chat.messages.last
            print("Q: \(q ?? "Tell me more")  [\(HelpRouter.route(q ?? "").map { "routed: \($0)" } ?? "model + tools"), \(ContinuousClock.now - clock)]\nA: \(a?.text ?? "")\nButtons: \(a?.actions.map(\.title) ?? [])\nHighlighted: \(String(describing: Tutorial.shared.highlighted))\n")
            #expect((a?.text.count ?? 0) > 0)
            Tutorial.shared.closeTip()
        }
        for q in ["How do I fix flicker?", "Why does the video jump around 0:00?", "What do Strength and Smoothing do?",
                  "Where is the slow pan setting?", "Should I add a keyframe on this frame?", "How do I make it smoother?"] {
            try await ask(q)
        }
        try await ask(nil)
        #expect(m.settings.deflicker.strength == 0.4) // the model only proposes
    }
}
