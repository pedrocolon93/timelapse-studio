import Foundation
import TimelapseCore

/// What the app shows and the project holds, for suggested questions, the jump notice and each question to the model.
struct HelpState: Equatable {
    /// A brightness jump left in the video after the app's corrections.
    struct Jump: Equatable {
        /// From 1, as the frame counter shows it.
        var frame: Int
        var timecode: String
        var ev: Double
    }

    var hasProject = false
    var projectName = ""
    var measuring = false
    var frameCount = 0
    var fps = 24
    /// The trimmed video's first and last frames, from 1.
    var firstFrame = 0, lastFrame = 0
    /// The playhead, from 1. Zero when it wasn't read.
    var frame = 0
    var timecode = ""
    var fileName = ""
    /// The selected keyframe, in words.
    var selectedKeyframe: String?
    var keyframeCount = 0
    var inspectorShown = true
    var openSections: [String] = []
    var deflickerOn = true
    var method = DeflickerMethod.trendLine
    var strength = 0.8
    var smoothing = 25
    var panOn = false
    var panEasing = PanEasing.easeInOut
    /// The video size preset's name, like "4K UHD".
    var sizeName = ""
    var canUndo = false, canRedo = false
    var canExport = false
    var exporting = false
    var exported = false
    /// Visible brightness jumps after corrections, biggest first.
    var jumps: [Jump] = []

    /// Reads the app. `frame` adds the playhead, which changes many times a second while playing.
    @MainActor static func read(_ model: AppModel, _ job: ExportJob, frame: Bool = true, defaults: UserDefaults = .standard) -> HelpState {
        var s = HelpState()
        if case .done = job.last { s.exported = true }
        s.exporting = job.isRunning
        guard let project = model.project else { return s }
        let set = model.settings, t = model.timeline
        s.hasProject = true
        s.projectName = project.name
        s.measuring = model.analysis != nil
        s.frameCount = t.frames.count
        s.fps = set.fps
        s.keyframeCount = model.keyframes.count
        s.deflickerOn = set.deflicker.enabled
        s.method = set.deflicker.method
        s.strength = set.deflicker.strength
        s.smoothing = set.deflicker.window
        s.panOn = set.pan.enabled
        s.panEasing = set.pan.easing
        s.sizeName = set.output.name
        s.firstFrame = t.range.lowerBound + 1
        s.lastFrame = t.range.upperBound
        s.canUndo = model.canUndo
        s.canRedo = model.canRedo
        s.canExport = !t.range.isEmpty
        func on(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
        s.inspectorShown = on("showInspector")
        s.openSections = [("open.deflicker", "Deflicker"), ("open.ramp", "Exposure Ramp"), ("open.pan", "Pan & Zoom")].filter { on($0.0) }.map(\.1)
        if !s.measuring { s.jumps = jumps(in: t) }
        if frame {
            s.frame = model.playhead + 1
            s.timecode = clock(model.playhead, t)
            s.fileName = model.currentFrame?.name ?? ""
            if let k = model.selected, let i = t.keyframeIndex(k) {
                s.selectedKeyframe = "frame \(i + 1) (\(clock(i, t))), exposure \(String(format: "%+.2f", k.exposure)) EV, \(Int(k.temperature)) K, tint \(Int(k.tint))"
            }
        }
        return s
    }

    /// Brightness jumps a viewer would see in the trimmed video, biggest first.
    static func jumps(in t: Timeline) -> [Jump] {
        guard t.luminance.contains(where: { $0 != nil }) else { return [] }
        let extra = t.frames.indices.map { t.corrections[$0] + t.rampExposure(at: $0) }
        return SequenceCheck.brightnessJumps(t.luminance, adding: extra)
            .filter { t.range.contains($0.index) }
            .sorted { abs($0.size) > abs($1.size) }
            .map { Jump(frame: $0.index + 1, timecode: clock($0.index, t), ev: $0.size) }
    }

    /// Minutes and seconds into the video, like 0:26.
    static func clock(_ index: Int, _ t: Timeline) -> String { clock(index - t.range.lowerBound, fps: t.settings.fps) }
    static func clock(_ offset: Int, fps: Int) -> String {
        let seconds = max(0, offset) / max(1, fps)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Flicker the app can still take out by raising Strength.
    var flickerLeft: Bool { hasProject && !jumps.isEmpty }

    /// A few lines about the app for each question, so "this frame" and "this keyframe" make sense.
    var contextText: String {
        guard hasProject else { return "App: the start screen; no project is open." }
        var lines = ["Project “\(projectName)”: \(frameCount) frames at \(fps) fps.\(measuring ? " Still measuring brightness." : "")"]
        if frame > 0 { lines.append("Current frame: \(frame) of \(frameCount), at \(timecode) (\(fileName)).") }
        lines.append("Selected keyframe: \(selectedKeyframe ?? "none"). Keyframes: \(keyframeCount).")
        lines.append(inspectorShown ? "Adjustments panel open sections: \(openSections.isEmpty ? "none" : openSections.joined(separator: ", "))." : "Adjustments panel: hidden.")
        lines.append(deflickerOn ? "Deflicker: on, \(method.name), strength \(Int((strength * 100).rounded()))%, smoothing \(smoothing) frames." : "Deflicker: off.")
        lines.append("Slow pan: \(panOn ? "on" : "off"). Export: \(exporting ? "running" : canExport ? "available" : "greyed out")\(exported ? ", a video was exported" : "").")
        if !measuring {
            lines.append(jumps.isEmpty ? "Visible brightness jumps: none." : "Visible brightness jumps: \(jumps.count), biggest at \(jumps[0].timecode) (frame \(jumps[0].frame)).")
        }
        return lines.joined(separator: "\n")
    }
}

/// Questions offered in the help panel, picked from what the user is doing.
enum HelpSuggestions {
    static func make(_ s: HelpState, limit: Int = 4) -> [String] {
        guard s.hasProject else { return ["How do I start?", "Which photos can I use?", "Show me the keyboard shortcuts"] }
        var out: [String] = []
        if let j = s.jumps.first { out.append("Why does the video jump around \(j.timecode)?") }
        if !s.deflickerOn { out.append("Should I turn on Remove flicker?") }
        else if s.flickerLeft && s.strength < 0.995 { out.append("Remove the remaining flicker") }
        if s.exported { out.append("How do I make it smoother?") }
        if s.selectedKeyframe != nil { out.append("What does this keyframe do?") }
        else if s.keyframeCount == 0 { out.append("How do I brighten the night part?") }
        if !s.panOn { out.append("Where do I add a slow pan?") }
        out.append("Check my sequence for problems")
        if !s.exported { out.append("How do I export?") }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0).inserted }.prefix(limit))
    }
}

extension HelpSuggestions {
    /// Things to tell the app, offered in the command bar. Each one is a `HelpCommand`.
    static func commands(_ s: HelpState, limit: Int = 3) -> [String] {
        guard s.hasProject else { return [] }
        var out: [String] = []
        if !s.deflickerOn { out.append("Turn on Remove flicker") }
        else if s.flickerLeft, s.strength < 0.995 { out.append("Remove the flicker") }
        if !s.measuring, !s.jumps.isEmpty { out.append("Leave out the jump frames") }
        if !s.panOn { out.append("Add a slow pan") }
        if s.keyframeCount == 0 { out.append("Add a keyframe here") }
        if !s.exported { out.append("Export for Instagram") }
        return Array(out.prefix(limit))
    }
}
