import Foundation
import Testing
import TimelapseCore
@testable import TimelapseStudio

@Suite struct HelpCommandTests {
    /// A 10-second project at 24 fps, on frame 12, with two jumps left.
    var state: HelpState {
        var s = HelpState()
        s.hasProject = true; s.frameCount = 240; s.fps = 24; s.frame = 12; s.firstFrame = 1; s.lastFrame = 240
        s.strength = 0.8; s.smoothing = 25; s.sizeName = "4K UHD"; s.canExport = true; s.canUndo = true
        s.jumps = [.init(frame: 120, timecode: "0:04", ev: 0.3), .init(frame: 50, timecode: "0:02", ev: 0.2)]
        return s
    }
    func parse(_ text: String, _ change: (inout HelpState) -> Void = { _ in }) -> HelpCommand? {
        var s = state; change(&s)
        return HelpCommand.parse(text, state: s)
    }
    func change(_ text: String, _ edit: (inout HelpState) -> Void = { _ in }) -> HelpProposal.Change? {
        if case .change(let p) = parse(text, edit) { return p.change }
        return nil
    }
    func refuses(_ text: String, _ edit: (inout HelpState) -> Void = { _ in }) -> Bool {
        if case .refuse = parse(text, edit) { return true }
        return false
    }

    @Test func removesFlickerInManyWords() {
        for text in ["remove the flicker", "Fix the flicker.", "Can you remove the flicker?", "please get rid of the flicker", "remove the remaining flicker", "fix the jumps"] {
            #expect(change(text) == .strength(1), "\(text)")
        }
        #expect(change("remove the flicker") { $0.deflickerOn = false } == .removeFlicker(true))
        #expect(change("turn on deflicker") { $0.deflickerOn = false } == .removeFlicker(true))
        for text in ["turn off remove flicker", "disable deflicker", "turn off flicker removal"] {
            #expect(change(text) == .removeFlicker(false), "\(text)")
        }
        #expect(refuses("remove the flicker") { $0.strength = 1; $0.jumps = [] }) // nothing left to do
        #expect(refuses("turn off deflicker") { $0.deflickerOn = false })
    }

    @Test func setsDeflickerValues() {
        #expect(change("set strength to 90%") == .strength(0.9))
        #expect(change("strength 100") == .strength(1))
        #expect(change("full strength") == .strength(1))
        #expect(change("smoothing 15 frames") == .smoothing(15))
        #expect(change("set smoothing to 20") == .smoothing(21)) // always odd
        #expect(change("use the median method") == .method(.median))
        for text in ["strength 150%", "strength 80%", "set smoothing to 500", "smoothing 25", "use trend line"] {
            #expect(refuses(text), "\(text)")
        }
    }

    @Test func setsPanAndFrameRate() {
        for text in ["turn on slow pan", "add a slow pan", "add a slow zoom", "slow pan"] { #expect(change(text) == .slowPan(true), "\(text)") }
        #expect(change("turn off the pan") { $0.panOn = true } == .slowPan(false))
        #expect(refuses("turn off slow pan"))
        #expect(change("ease in") == .panEasing(.easeIn))
        #expect(change("linear easing") == .panEasing(.linear))
        #expect(refuses("easing ease in and out")) // already set
        #expect(change("30 fps") == .frameRate(30))
        #expect(change("set the frame rate to 25") == .frameRate(25))
        #expect(refuses("50 fps") && refuses("24 fps"))
    }

    @Test func addsKeyframes() {
        #expect(change("add a keyframe here") == .keyframe(frame: 12, exposure: nil))
        #expect(change("keyframe at frame 40 +1 EV") == .keyframe(frame: 40, exposure: 1))
        #expect(change("add a keyframe at frame 40, -0.5 ev") == .keyframe(frame: 40, exposure: -0.5))
        #expect(refuses("add a keyframe at frame 400") && refuses("keyframe at frame 40 +9 ev"))
        #expect(parse("delete this keyframe") == nil) // not a command; the model explains
    }

    @Test func trimsByTimeOrFrame() {
        #expect(change("start the video at 0:05") == .startAt(frame: 121, clock: "0:05"))
        #expect(change("Start at 5 seconds") == .startAt(frame: 121, clock: "0:05"))
        #expect(change("start at frame 40") == .startAt(frame: 40, clock: "0:01"))
        #expect(change("start here") == .startAt(frame: 12, clock: "0:00"))
        #expect(change("end the video at frame 200") == .endAt(frame: 200, clock: "0:08"))
        #expect(change("end at 0:09") == .endAt(frame: 217, clock: "0:09"))
        #expect(refuses("start at 0:30")) // the sequence is 10 seconds
        #expect(refuses("start at frame 1")) // already starts there
        #expect(refuses("end at frame 30") { $0.firstFrame = 50 }) // before the start
        #expect(parse("start over") == nil)
    }

    @Test func picksExistingOutputSizes() {
        #expect(change("1080p") == .outputSize("1080p"))
        #expect(change("make it 1080p") == .outputSize("1080p"))
        #expect(change("for Instagram") == .outputSize("Portrait 4:5"))
        #expect(change("make it vertical") == .outputSize("Vertical 1080"))
        #expect(change("for TikTok") == .outputSize("Vertical 1080"))
        #expect(change("for reels") == .outputSize("Vertical 1080"))
        #expect(change("vertical 4k") == .outputSize("Vertical 4K"))
        #expect(change("square") == .outputSize("Square"))
        #expect(change("4K") { $0.sizeName = "1080p" } == .outputSize("4K UHD"))
        #expect(refuses("make it 4K")) // already 4K UHD
        let names = Set(OutputSize.all.map(\.name))
        for text in ["1080p", "4k", "for instagram", "vertical", "vertical 4k", "square", "8k", "5k", "6k", "dci 4k", "full hd", "for tiktok"] {
            if case .outputSize(let n) = change(text) { #expect(names.contains(n), "\(text)") }
        }
    }

    @Test func exportAndLeavingOutNeedConfirm() throws {
        #expect(parse("export") == .export(size: nil))
        #expect(parse("Export for Instagram") == .export(size: "Portrait 4:5"))
        #expect(parse("export 4K") == .export(size: nil)) // already the size
        #expect(parse("export the video at 1080p") == .export(size: "1080p"))
        #expect(parse("export")?.needsConfirm == true)
        #expect(refuses("export") { $0.exporting = true } && refuses("export") { $0.canExport = false })
        #expect(parse("leave out the jump frames") == .leaveOut(frames: [50, 120]))
        #expect(parse("skip the jumpy photos") == .leaveOut(frames: [50, 120]))
        #expect(parse("leave out the jump frames")?.needsConfirm == true)
        #expect(refuses("leave out the jump frames") { $0.jumps = [] } && refuses("leave out the jump frames") { $0.measuring = true })
        #expect(HelpCommand.change(HelpProposal(change: .strength(1))).needsConfirm == false)
        #expect(HelpCommand.undo.needsConfirm == false)
    }

    @Test func undoAndRedo() {
        #expect(parse("undo") == .undo && parse("Undo that.") == .undo)
        #expect(refuses("redo"))
        #expect(parse("redo") { $0.canRedo = true } == .redo)
        #expect(refuses("undo") { $0.canUndo = false })
    }

    @Test func leavesQuestionsAndOtherTextToTheModel() {
        for text in ["How do I remove flicker?", "What does strength do?", "Why does the video jump around 0:26?", "How do I export?",
                     "tell me a joke", "make the sky warmer", "Is 4K too big for Instagram?", "", "   "] {
            #expect(parse(text) == nil, "\(text)")
        }
        #expect(HelpCommand.isQuestion("how does deflicker work") && HelpCommand.isQuestion("Is it done?"))
        #expect(!HelpCommand.isQuestion("Can you remove the flicker?") && !HelpCommand.isQuestion("remove the flicker"))
    }

    @Test func needsAProject() {
        let none = HelpState()
        for text in ["remove the flicker", "export", "start at 0:05", "4k", "add a keyframe here"] {
            guard case .refuse(let why) = HelpCommand.parse(text, state: none) else { Issue.record("\(text)"); continue }
            #expect(why.contains("Open a folder"), "\(text)")
        }
    }

    @Test func suggestedCommandsParse() {
        var s = state; s.deflickerOn = false
        for text in HelpSuggestions.commands(s) { #expect(HelpCommand.parse(text, state: s) != nil, "\(text)") }
        #expect(HelpSuggestions.commands(HelpState()).isEmpty)
    }
}

@Suite struct AssistantBarRuleTests {
    @Test func handsQuestionsAndLongRepliesToTheDrawer() {
        #expect(!BarRules.handsOff(request: "remove the flicker", reply: "Done."))
        #expect(!BarRules.handsOff(request: "remove the flicker", reply: "Remove flicker is already at full strength. Flicker that is left comes from the photos themselves."))
        #expect(BarRules.handsOff(request: "how does deflicker work?", reply: "It evens out brightness."))
        #expect(BarRules.handsOff(request: "make it nicer", reply: "Which part? The flicker or the pan?")) // a question back
        #expect(BarRules.handsOff(request: "make it nicer", reply: "1. Turn on Slow pan.\n2. Drag the frames."))
        #expect(BarRules.handsOff(request: "make it nicer", reply: String(repeating: "word ", count: 30)))
    }

    @Test func collapsesOnlyWhenNothingIsWaiting() {
        #expect(BarRules.collapseDelay(handedOff: false, waiting: false, responding: false, typing: false) == .seconds(4))
        #expect(BarRules.collapseDelay(handedOff: true, waiting: false, responding: false, typing: false) == .seconds(3))
        #expect(BarRules.collapseDelay(handedOff: false, waiting: true, responding: false, typing: false) == nil)
        #expect(BarRules.collapseDelay(handedOff: false, waiting: false, responding: true, typing: false) == nil)
        #expect(BarRules.collapseDelay(handedOff: false, waiting: false, responding: false, typing: true) == nil)
        #expect(BarRules.pillLifetime == .seconds(8))
    }

    @Test func cardUndoOnlyForTheNewestChange() {
        let card = ActionCard(title: "Set strength to 100%", target: .deflicker, revision: 7)
        #expect(card.button(current: 7) == .undo)
        #expect(card.button(current: 8) == .disabled) // something else was edited since
        var undone = card; undone.undone = true; undone.revision = 8
        #expect(undone.button(current: 8) == .redo && undone.button(current: 9) == .disabled)
        #expect(ActionCard.disabledHelp == "Use Edit ▸ Undo (⌘Z)")
    }
}
