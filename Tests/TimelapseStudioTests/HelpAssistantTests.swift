import Foundation
import Testing
import TimelapseCore
@testable import TimelapseStudio

@Suite struct HelpRouterTests {
    @Test func recognisesCommonQuestions() {
        #expect(HelpRouter.route("Check my sequence. Are there any problems?") == .checkSequence)
        #expect(HelpRouter.route("Why does the video jump around 0:26?") == .checkSequence)
        #expect(HelpRouter.route("Why does my video jump?") == .checkSequence)
        #expect(HelpRouter.route("How do I fix flicker?") == .fixFlicker)
        #expect(HelpRouter.route("Remove the remaining flicker") == .fixFlicker)
        #expect(HelpRouter.route("Where is the slow pan setting?") == .showMe(.panToggle))
        #expect(HelpRouter.route("Where do I add a slow pan?") == .showMe(.panToggle))
        #expect(HelpRouter.route("Show me the export button") == .showMe(.exportButton))
        #expect(HelpRouter.route("I can't find the frame rate") == .showMe(.frameRate))
        #expect(HelpRouter.route("How do I start?") == .start)
        #expect(HelpRouter.route("How do I export?") == .export)
        #expect(HelpRouter.route("What are the keyboard shortcuts?") == .shortcuts)
        #expect(HelpRouter.route("Show me the keyboard shortcuts") == .shortcuts)
    }

    @Test func leavesOtherQuestionsToTheModel() {
        for q in ["What do Strength and Smoothing do?", "How do I make it smoother?", "Why is Export greyed out?", "What does this switch do?",
                  "What is flicker?", "Where is the moon?", "Tell me a joke"] {
            #expect(HelpRouter.route(q) == nil, "\(q)")
        }
    }

    @Test func findsControlsByEverydayNames() {
        #expect(TutorialTarget.named(in: "the keyframe button") == .addKeyframe)
        #expect(TutorialTarget.named(in: "Pan & Zoom") == .panToggle)
        #expect(TutorialTarget.named(in: "smoothing slider") == .deflicker)
        #expect(TutorialTarget.named(in: "what resolution") == .videoSize)
        #expect(TutorialTarget.named(in: "display settings") == nil) // "play" inside a word doesn't count
    }

    @Test func readsTimesInQuestions() {
        #expect(HelpRoutes.askedTime("jump around 0:26?") == 26 && HelpRoutes.askedTime("at 1:05") == 65 && HelpRoutes.askedTime("frame 26") == nil)
    }
}

@Suite struct HelpProposalTests {
    var state: HelpState {
        var s = HelpState(); s.hasProject = true; s.frameCount = 100; s.frame = 12; s.strength = 0.8; s.smoothing = 25; s.fps = 24; s.panEasing = .linear
        return s
    }

    @Test func acceptsValuesInTheAllowedRanges() throws {
        #expect(try HelpProposal.make(setting: "strength", value: "100%", state: state).change == .strength(1))
        #expect(try HelpProposal.make(setting: "strength", value: "1.0", state: state).change == .strength(1))
        #expect(try HelpProposal.make(setting: "strength", value: "90", state: state).title == "Set strength to 90%")
        #expect(try HelpProposal.make(setting: "smoothing", value: "20 frames", state: state).change == .smoothing(21)) // always odd
        #expect(try HelpProposal.make(setting: "method", value: "Median", state: state).change == .method(.median))
        #expect(try HelpProposal.make(setting: "slowPan", value: "on", state: state).title == "Turn on Slow pan")
        #expect(try HelpProposal.make(setting: "keyframe", value: "here", state: state).change == .keyframe(frame: 12, exposure: nil))
        #expect(try HelpProposal.make(setting: "keyframe", value: "+0.5 EV", frame: 40, state: state).change == .keyframe(frame: 40, exposure: 0.5))
        #expect(try HelpProposal.make(setting: "frameRate", value: "30", state: state).change == .frameRate(30))
        #expect(try HelpProposal.make(setting: "panEasing", value: "ease in and out", state: state).change == .panEasing(.easeInOut))
    }

    @Test func refusesOutOfRangeAndNoOpChanges() {
        let bad: [(String, String, Int?)] = [("strength", "150%", nil), ("strength", "-1", nil), ("strength", "80%", nil), ("smoothing", "500", nil),
                                             ("smoothing", "25", nil), ("method", "magic", nil), ("removeFlicker", "on", nil), ("slowPan", "maybe", nil),
                                             ("keyframe", "+9", nil), ("keyframe", "here", 101), ("frameRate", "29.97", nil), ("frameRate", "24", nil),
                                             ("exportVideo", "now", nil), ("strength", "lots", nil)]
        for (setting, value, frame) in bad {
            #expect(throws: HelpProposal.Invalid.self, "\(setting) \(value)") { try HelpProposal.make(setting: setting, value: value, frame: frame, state: state) }
        }
        #expect(throws: HelpProposal.Invalid.self) { try HelpProposal.make(setting: "strength", value: "100%", state: HelpState()) } // no project
    }

    @Test func findsChangesAnAnswerNames() {
        let found = HelpProposal.mentioned(in: "Click **Set strength to 100%** and turn on **Slow pan**. Smoothing to 500 frames.", state: state)
        #expect(found.map(\.change) == [.strength(1), .slowPan(true)]) // 500 frames is out of range
        #expect(HelpProposal.mentioned(in: "Strength is at 80% now.", state: state).isEmpty) // already set
    }

    @Test func mapsToTheAssistantToolsCalls() {
        let (tool, a) = HelpProposal(change: .strength(1)).call
        #expect(tool == "update_settings" && (a["deflicker"] as? [String: Any])?["strength"] as? Double == 1)
        let (k, ka) = HelpProposal(change: .keyframe(frame: 5, exposure: -1)).call
        #expect(k == "set_keyframe" && ka["frame"] as? Int == 5 && ka["exposure"] as? Double == -1)
    }

    @Test func keepsOneShowMeAndNoRepeats() {
        let set = HelpAction.change(HelpProposal(change: .strength(1)))
        let merged = HelpAction.merge([set, .showMe(.deflicker)], [set, .showMe(.panToggle), .goTo(frame: 3, timecode: "0:00")])
        #expect(merged.map(\.title) == ["Set strength to 100%", "Show me", "Go to 0:00"])
    }
}

@Suite struct HelpSuggestionTests {
    @Test func changeWithTheAppsState() {
        #expect(HelpSuggestions.make(HelpState()).first == "How do I start?")
        var s = HelpState(); s.hasProject = true; s.keyframeCount = 2; s.strength = 0.8
        #expect(!HelpSuggestions.make(s).contains { $0.contains("jump") || $0.contains("flicker") })
        s.jumps = [.init(frame: 640, timecode: "0:26", ev: 0.2), .init(frame: 10, timecode: "0:00", ev: 0.1)]
        let withJumps = HelpSuggestions.make(s)
        #expect(withJumps.prefix(2) == ["Why does the video jump around 0:26?", "Remove the remaining flicker"])
        s.strength = 1
        #expect(!HelpSuggestions.make(s).contains("Remove the remaining flicker"))
        s.exported = true
        #expect(HelpSuggestions.make(s).contains("How do I make it smoother?") && HelpSuggestions.make(s).count <= 4)
        s.deflickerOn = false
        #expect(HelpSuggestions.make(s).contains("Should I turn on Remove flicker?"))
    }

    @Test func formatsTimesIntoTheVideo() {
        #expect(HelpState.clock(0, fps: 24) == "0:00" && HelpState.clock(624, fps: 24) == "0:26" && HelpState.clock(1500, fps: 25) == "1:00")
    }
}

/// A made-up accessibility tree.
struct FakeNode: ScreenNode {
    var role: String
    var subrole: String? = nil
    var label: String? = nil
    var value: Any? = nil
    var identifier: String? = nil
    var isEnabled = true
    var children: [ScreenNode] = []
}

@Suite struct ScreenReaderTests {
    let tree = FakeNode(role: "AXWindow", label: "Sunset", children: [
        FakeNode(role: "AXToolbar", children: [
            FakeNode(role: "AXButton", label: "Undo", isEnabled: false),
            FakeNode(role: "AXButton", label: "Export", identifier: "tutorial.exportButton", isEnabled: false),
        ]),
        FakeNode(role: "AXGroup", children: [
            FakeNode(role: "AXStaticText", value: "Frame 1 / 323"),
            FakeNode(role: "AXStaticText", value: "Frame 1 / 323"), // repeats are dropped
            FakeNode(role: "AXCheckBox", subrole: "AXSwitch", label: "Slow pan", value: NSNumber(value: 0), identifier: "tutorial.panToggle"),
            FakeNode(role: "AXSlider", label: "Strength", value: "80%"),
            FakeNode(role: "AXCheckBox", subrole: "AXSwitch", value: NSNumber(value: 1), identifier: "tutorial.deflicker"), // no label: named from its id
            FakeNode(role: "AXImage", label: "decoration"),
            FakeNode(role: "AXGroup"),
            FakeNode(role: "AXPopUpButton", label: "Method", value: "Trend line"),
            FakeNode(role: "AXRadioButton", label: "After", value: NSNumber(value: 1)),
        ]),
    ])

    @Test func listsControlsWithTheirValues() {
        let text = ScreenReader.format(ScreenReader.items(tree), title: "Window “Sunset”:")
        #expect(text == """
            Window “Sunset”:
            - Undo button (greyed out)
            - Export button (greyed out)
            - Frame 1 / 323 text
            - Slow pan switch: off
            - Strength slider: 80%
            - Remove flicker switch: on
            - Method menu: Trend line
            - After option: selected
            """)
    }

    @Test func describesTheAppsNamedControls() {
        var s = HelpState(); s.hasProject = true; s.frame = 1; s.frameCount = 323; s.strength = 0.8; s.deflickerOn = true; s.canExport = false
        let lines = ScreenReader.appItems(s, visible: [.deflicker, .panToggle, .exportButton, .playButton]).map(\.line)
        #expect(lines.contains("Strength slider: 80%") && lines.contains("Slow pan switch: off") && lines.contains("Frame 1 / 323 text"))
        #expect(lines.contains("Export button (greyed out)") && !lines.contains { $0.contains("Video size") })
        s.deflickerOn = false
        #expect(ScreenReader.appItems(s, visible: [.deflicker]).map(\.line).contains("Strength slider: 80% (greyed out)"))
    }

    @Test func capsTheListForTheSmallContext() {
        let many = FakeNode(role: "AXGroup", children: (1...500).map { FakeNode(role: "AXButton", label: "Button number \($0)") })
        let items = ScreenReader.items(many)
        #expect(items.count == 500)
        let text = ScreenReader.format(items, maxCharacters: 600)
        #expect(text.count <= 600 && text.hasSuffix("more") && text.contains("Button number 1 button"))
        #expect(ScreenReader.format(items).components(separatedBy: "\n").count <= 61) // at most 60 items and the "more" line
        #expect(ScreenReader.items(many, limit: 10).count == 9) // stops walking big trees
        #expect(ScreenReader.format([]) == "Nothing readable is on screen.")
    }
}

@MainActor @Suite struct HelpActionTests {
    let base = AppModelTests()

    /// A project whose brightness steps up at frame 11 and stays there.
    func stepped() async throws -> AppModel {
        for i in 0..<24 { try base.write("\(String(format: "%02d", i)).jpg", gray: (i < 11 ? 0.3 : 0.5) + 0.004 * CGFloat(i)) }
        let m = base.model()
        await m.openFolder(base.photos)
        await m.createProject()
        await m.analysisTask?.value
        return m
    }

    @Test func clickingAProposalIsOneUndoableEdit() async throws {
        let m = try await base.opened(), tools = AssistantTools(model: m, job: ExportJob())
        let chat = HelpChat(tools: tools)
        try tools.apply(HelpProposal(change: .strength(0.8)))
        #expect(m.settings.deflicker.strength == 0.8)
        m.undo()
        #expect(m.settings.deflicker.strength == 1 && !m.canUndo)
        try tools.apply(HelpProposal(change: .keyframe(frame: 4, exposure: 0.5)))
        #expect(m.settings.keyframes.count == 1 && m.settings.keyframes[0].exposure == 0.5 && m.playhead == 3 && m.selected != nil)
        m.undo()
        #expect(m.settings.keyframes.isEmpty && !m.canUndo)
        _ = chat
    }

    @Test func stateCarriesTheFrameAndKeyframe() async throws {
        let m = try await base.opened()
        m.seek(3); m.addKeyframe()
        let s = HelpState.read(m, ExportJob(), defaults: UserDefaults(suiteName: "h-\(UUID().uuidString)")!)
        #expect(s.frame == 4 && s.frameCount == 10 && s.selectedKeyframe?.hasPrefix("frame 4") == true)
        #expect(s.contextText.contains("Current frame: 4 of 10") && s.contextText.contains("open sections: Deflicker, Exposure Ramp, Pan & Zoom"))
        #expect(HelpState.read(m, ExportJob(), frame: false).frame == 0)
        #expect(HelpState.read(AppModelTests().model(), ExportJob()).contextText.contains("no project is open"))
    }

    @Test func findsJumpsAndProposesFixes() async throws {
        let m = try await stepped(), tools = AssistantTools(model: m, job: ExportJob())
        m.edit { $0.deflicker.enabled = false }
        let s = HelpState.read(m, ExportJob())
        #expect(s.jumps.first?.frame == 12 && s.jumps.first?.timecode == "0:00" && s.flickerLeft)
        #expect(HelpSuggestions.make(s).first == "Why does the video jump around 0:00?")

        let fix = await HelpRoutes.run(.fixFlicker, question: "Remove the flicker", state: s, tools: tools)
        #expect(fix.actions.first == .change(HelpProposal(change: .removeFlicker(true))) && fix.highlight == .deflicker)
        #expect(fix.facts.contains("Deflicker is off") && fix.actions.contains(.goTo(frame: 12, timecode: "0:00")))

        let check = await HelpRoutes.run(.checkSequence, question: "Why does the video jump around 0:00?", state: s, tools: tools)
        #expect(check.facts.contains("At 0:00, the user's time: a brightness jump") && check.facts.contains("frame 12 at 0:00"))
        #expect(check.actions.first == .goTo(frame: 12, timecode: "0:00"))
        #expect(m.settings.deflicker.enabled == false) // routes only propose
    }

    @Test func routesThatNeedNoProjectStillAnswer() async throws {
        let m = base.model(), tools = AssistantTools(model: m, job: ExportJob()), s = HelpState.read(m, ExportJob())
        let keys = await HelpRoutes.run(.shortcuts, question: "shortcuts", state: s, tools: tools)
        #expect(keys.direct && keys.fallback.contains("Space: play or pause"))
        let check = await HelpRoutes.run(.checkSequence, question: "check my sequence", state: s, tools: tools)
        #expect(check.highlight == .openFolder && check.actions == [.showMe(.openFolder)])
        let pan = await HelpRoutes.run(.showMe(.panToggle), question: "where is slow pan", state: s, tools: tools)
        #expect(pan.facts.contains("No project is open"))
    }

    @Test func searchHelpFindsSectionsAndCapsThem() {
        #expect(HelpGuide.search("trim the video").contains("## Trim the video"))
        #expect(HelpGuide.search("export prores", maxCharacters: 200).count <= 200)
        #expect(HelpGuide.search("zzzz qqqq").hasPrefix("Nothing in the guide matches"))
    }

    @Test func promptsStayShort() {
        var s = HelpState(); s.hasProject = true; s.projectName = "Sunset"; s.frameCount = 3000; s.frame = 12; s.timecode = "0:00"; s.fileName = "IMG_0012.jpg"
        let p = HelpInstructions.prompt(for: "What do Strength and Smoothing do?", context: s.contextText)
        #expect(p.contains("Current frame: 12 of 3000") && p.contains("## Remove flicker") && p.count < 3000)
        #expect(HelpInstructions.routed("q", facts: "f", buttons: ["Set strength to 100%"]).contains("Buttons shown under your answer: Set strength to 100%"))
        #expect(HelpInstructions.text.contains("at most three") && HelpInstructions.text.contains("never invent"))
    }
}

@Suite struct HelpAnswerCleanerTests {
    @Test func hidesToolTalk() {
        let raw = """
        readScreen lists Deflicker: Strength 80%, Smoothing 25 frames.
        ProposeChange: Set strength to 100% to eliminate flicker more fully.
        Strength removes pulses between frames (via checkSequence).
        Smoothing reduces slower flicker.
        """
        #expect(HelpAnswerCleaner.clean(raw) == """
        Set strength to 100% to eliminate flicker more fully.
        Strength removes pulses between frames.
        Smoothing reduces slower flicker.
        """)
    }

    @Test func leavesPlainAnswersAlone() {
        let plain = "1. Click Show me to find the Strength slider.\n2. Drag it to 100%."
        #expect(HelpAnswerCleaner.clean(plain) == plain)
    }
}
