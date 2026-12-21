import Foundation
import Observation
import SwiftUI

/// A tip shown next to a highlighted control.
struct Callout: Equatable {
    var target: TutorialTarget
    var title: String
    var text: String
    /// The checklist step this tip belongs to, if any.
    var step: TutorialStep?
}

/// The Getting started checklist and the highlight around controls. Progress and hiding are saved.
@MainActor @Observable final class Tutorial {
    static let shared = Tutorial()
    static let progressKey = "tutorial.done", hiddenKey = "tutorial.hidden"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var progress: TutorialProgress
    /// Hidden with the card's close button; Help ▸ Show Getting Started brings it back.
    private(set) var isHidden: Bool
    var isExpanded = false
    /// The tip on screen. Its control is the one highlighted.
    private(set) var callout: Callout?
    /// Set when the user skips the start screen's tip, so it doesn't come straight back.
    @ObservationIgnored private var skippedStartTip = false
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    /// Registered controls on screen now, for the help assistant's readScreen.
    @ObservationIgnored var visibleTargets: Set<TutorialTarget> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        progress = TutorialProgress(saved: defaults.stringArray(forKey: Self.progressKey) ?? [])
        isHidden = defaults.bool(forKey: Self.hiddenKey)
    }

    var highlighted: TutorialTarget? { callout?.target }

    /// Points at a control: rings it and shows a short note next to it. Opens the Adjustments panel if needed.
    /// Notes without a step close by themselves after `seconds`.
    func highlight(_ target: TutorialTarget, title: String? = nil, text: String = "", seconds: Double? = 10) {
        reveal(target)
        clearTask?.cancel()
        callout = Callout(target: target, title: title ?? target.title, text: text)
        if let seconds {
            clearTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled, self?.callout?.step == nil { self?.callout = nil }
            }
        }
        AccessibilityNotification.Announcement("\(target.title) is highlighted, \(target.place).").post()
    }

    /// Shows a checklist step's tip at its control.
    func showTip(_ step: TutorialStep) {
        reveal(step.target)
        clearTask?.cancel()
        callout = Callout(target: step.target, title: step.title, text: step.tip, step: step)
        AccessibilityNotification.Announcement("Tip: \(step.tip)").post()
    }

    /// Closes the tip. The checklist stays.
    func closeTip() {
        if callout?.step == .openFolder { skippedStartTip = true }
        clearTask?.cancel()
        callout = nil
    }

    /// Shows the next step's tip, done or not. On the last step it closes the tip.
    func next() {
        guard let step = callout?.step else { return }
        if let n = step.next { showTip(n) } else { closeTip() }
    }

    /// Shows the previous step's tip. Does nothing on the first step.
    func previous() {
        if let p = callout?.step?.previous { showTip(p) }
    }

    /// Hides the card for good, until Help ▸ Show Getting Started.
    func hide() {
        isHidden = true
        isExpanded = false
        if callout?.step != nil { callout = nil }
        defaults.set(true, forKey: Self.hiddenKey)
    }

    /// Shows the card again, optionally from the beginning.
    func show(reset: Bool = false) {
        if reset { progress = TutorialProgress(); defaults.removeObject(forKey: Self.progressKey); skippedStartTip = false }
        isHidden = false
        isExpanded = true
        defaults.set(false, forKey: Self.hiddenKey)
    }

    /// Ticks a step off by hand from the checklist, or unticks it. An open tip for it moves on.
    func toggleDone(_ step: TutorialStep) {
        progress.toggle(step)
        defaults.set(progress.saved, forKey: Self.progressKey)
        if callout?.step == step, progress.isDone(step) {
            if let next = progress.current { showTip(next) } else { callout = nil }
        }
    }

    /// Ticks off steps the user has done. A tip for a step just done moves on to the next step.
    func update(_ signals: TutorialSignals) {
        let new = progress.update(signals)
        if !new.isEmpty { defaults.set(progress.saved, forKey: Self.progressKey) }
        guard !isHidden else { return }
        if let step = callout?.step, new.contains(step) {
            if let next = progress.current { showTip(next) } else { callout = nil; isExpanded = true }
        } else if callout == nil, !signals.hasProject, progress.current == .openFolder, !skippedStartTip {
            showTip(.openFolder) // the start screen points at the drop area
        }
        if let step = callout?.step, step != .openFolder, !signals.hasProject { callout = nil } // its control isn't on screen
    }

    /// Opens the Adjustments panel and the section a control is in.
    private func reveal(_ target: TutorialTarget) {
        guard let section = target.inspectorSection else { return }
        defaults.set(true, forKey: "showInspector")
        defaults.set(true, forKey: section)
    }
}
