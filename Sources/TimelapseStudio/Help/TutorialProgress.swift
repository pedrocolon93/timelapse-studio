import Foundation

/// A control that the tutorial and the help assistant can point at. Controls register with `.tutorialTarget(_:)`.
enum TutorialTarget: String, CaseIterable, Sendable {
    case openFolder, playButton, compare, viewMode, frameRate, timeline, addKeyframe
    case deflicker, exposureRamp, panToggle, videoSize, exportButton, undo

    /// The control's name, as the user sees it.
    var title: String {
        switch self {
        case .openFolder: "Choose Folder"
        case .playButton: "Play"
        case .compare: "Before and After"
        case .viewMode: "Full photo or Video frame"
        case .frameRate: "Frame rate"
        case .timeline: "Timeline"
        case .addKeyframe: "Add Keyframe"
        case .deflicker: "Remove flicker"
        case .exposureRamp: "Exposure Ramp"
        case .panToggle: "Slow pan"
        case .videoSize: "Video size"
        case .exportButton: "Export"
        case .undo: "Undo"
        }
    }

    /// Where the control is, for the help assistant's answer.
    var place: String {
        switch self {
        case .openFolder: "on the start screen"
        case .playButton, .compare, .viewMode, .frameRate: "in the bar under the preview"
        case .timeline: "at the bottom of the window"
        case .addKeyframe: "above the timeline"
        case .deflicker, .exposureRamp, .panToggle, .videoSize: "in the Adjustments panel on the right"
        case .exportButton, .undo: "in the toolbar"
        }
    }

    /// Which side of the control a tip goes.
    enum Edge { case above, below, leading }
    var tipEdge: Edge {
        switch self {
        case .openFolder, .exportButton, .undo: .below
        case .deflicker, .exposureRamp, .panToggle, .videoSize: .leading
        default: .above
        }
    }

    /// Whether the control lives in the Adjustments panel, which may be hidden or collapsed.
    var inspectorSection: String? {
        switch self {
        case .deflicker: "open.deflicker"
        case .exposureRamp: "open.ramp"
        case .panToggle, .videoSize: "open.pan"
        default: nil
        }
    }

    /// Other names an answer may use for the control.
    var aliases: [String] {
        switch self {
        case .deflicker: ["Remove flicker", "Deflicker"]
        case .panToggle: ["Slow pan", "Pan & Zoom", "Pan and Zoom"]
        case .exposureRamp: ["Exposure Ramp"]
        case .addKeyframe: ["Add Keyframe", "Keyframe button"]
        case .compare: ["Before and After"]
        case .openFolder: ["Choose Folder"]
        default: [title]
        }
    }

    /// The first control an answer names: in **bold** first, then by its distinctive name.
    static func mentioned(in text: String) -> TutorialTarget? {
        let bold = text.matches(of: #/\*\*(.+?)\*\*/#).map { String($0.output.1) }
        for span in bold {
            if let t = TutorialTarget(name: span) ?? allCases.first(where: { $0.aliases.contains { span.localizedCaseInsensitiveContains($0) } }) { return t }
        }
        // Names that are also everyday words, like Play or Export, only count in bold.
        let plain = allCases.flatMap { t in t.aliases.filter { $0.contains(" ") || $0 == "Deflicker" }.map { (t, $0) } }
        return plain.compactMap { t, name in text.range(of: name, options: .caseInsensitive).map { (t, $0.lowerBound) } }.min { $0.1 < $1.1 }?.0
    }

    /// Finds a control by its id or its title, ignoring case and spaces.
    init?(name: String) {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let wanted = key(name)
        guard let found = Self.allCases.first(where: { key($0.rawValue) == wanted || key($0.title) == wanted }) else { return nil }
        self = found
    }
}

/// One item of the Getting started checklist.
enum TutorialStep: String, CaseIterable, Sendable {
    case openFolder, play, deflicker, keyframe, pan, export

    var title: String {
        switch self {
        case .openFolder: "Open a folder"
        case .play: "Play it back"
        case .deflicker: "Remove flicker"
        case .keyframe: "Add an exposure keyframe"
        case .pan: "Add a slow pan"
        case .export: "Export the video"
        }
    }

    /// The key that does it, if any.
    var shortcut: String? {
        switch self {
        case .play: "Space"
        case .keyframe: "K"
        case .export: "⌘E"
        default: nil
        }
    }

    var tip: String {
        switch self {
        case .openFolder: "Export your edited photos from Lightroom to a folder, then drop the folder here or choose it."
        case .play: "Press Space or click Play to watch your timelapse."
        case .deflicker: "Flicker removal is already on. Press B to compare before and after, or change its Strength."
        case .keyframe: "Move to a frame and press K. Then change its Exposure to brighten or darken the video from there."
        case .pan: "Turn on Slow pan, then drag the Start and End frames on the preview."
        case .export: "Click Export to save the video."
        }
    }

    /// Position in the checklist, from 1.
    var number: Int { Self.allCases.firstIndex(of: self)! + 1 }
    var next: TutorialStep? { number < Self.allCases.count ? Self.allCases[number] : nil }
    var previous: TutorialStep? { number > 1 ? Self.allCases[number - 2] : nil }

    var target: TutorialTarget {
        switch self {
        case .openFolder: .openFolder
        case .play: .playButton
        case .deflicker: .deflicker
        case .keyframe: .addKeyframe
        case .pan: .panToggle
        case .export: .exportButton
        }
    }
}

/// What the user has done so far, read from the app's state.
struct TutorialSignals: Equatable {
    var hasProject = false
    var isPlaying = false
    /// Deflicker settings changed from the defaults, or compared with Before while on.
    var triedDeflicker = false
    var hasKeyframe = false
    var panEnabled = false
    var exported = false

    func shows(_ step: TutorialStep) -> Bool {
        switch step {
        case .openFolder: hasProject
        case .play: isPlaying
        case .deflicker: triedDeflicker
        case .keyframe: hasKeyframe
        case .pan: panEnabled
        case .export: exported
        }
    }
}

/// Which steps are done. Steps stay done once the user has done them, unless they untick them.
struct TutorialProgress: Equatable {
    private(set) var done: Set<TutorialStep> = []

    init(done: Set<TutorialStep> = []) { self.done = done }

    /// Reads progress saved as raw values, ignoring unknown ones.
    init(saved: [String]) { done = Set(saved.compactMap(TutorialStep.init)) }
    var saved: [String] { TutorialStep.allCases.filter(done.contains).map(\.rawValue) }

    /// The first step not done yet, or nil when all are.
    var current: TutorialStep? { TutorialStep.allCases.first { !done.contains($0) } }
    var count: Int { done.count }
    var total: Int { TutorialStep.allCases.count }
    var isComplete: Bool { current == nil }
    func isDone(_ step: TutorialStep) -> Bool { done.contains(step) }

    /// Ticks a step off by hand, or unticks it.
    mutating func toggle(_ step: TutorialStep) {
        if done.contains(step) { done.remove(step) } else { done.insert(step) }
    }

    /// Marks the steps the signals show as done, and returns the newly done ones in order.
    @discardableResult mutating func update(_ signals: TutorialSignals) -> [TutorialStep] {
        let new = TutorialStep.allCases.filter { !done.contains($0) && signals.shows($0) }
        done.formUnion(new)
        return new
    }
}
