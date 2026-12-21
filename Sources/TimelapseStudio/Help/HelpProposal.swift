import Foundation
import TimelapseCore

/// A change the help assistant makes or suggests. In the drawer a model's suggestion is a button; typed commands and the
/// command bar apply it straight away as a card. Either way it is one undo step.
struct HelpProposal: Equatable {
    enum Change: Equatable {
        case removeFlicker(Bool)
        case strength(Double)
        case smoothing(Int)
        case method(DeflickerMethod)
        case slowPan(Bool)
        case panEasing(PanEasing)
        /// A keyframe at a frame (from 1), with an exposure or starting from the current look.
        case keyframe(frame: Int, exposure: Double?)
        case frameRate(Int)
        /// Trims the video to start or end at a frame (from 1). `clock` is its time from the first photo.
        case startAt(frame: Int, clock: String)
        case endAt(frame: Int, clock: String)
        /// An existing `OutputSize` preset, by name.
        case outputSize(String)
    }

    var change: Change

    /// The settings the help model may propose, by the names it uses.
    static let settings = ["removeFlicker", "strength", "smoothing", "method", "slowPan", "panEasing", "keyframe", "frameRate"]

    /// The button's text.
    var title: String {
        switch change {
        case .removeFlicker(let on): on ? "Turn on Remove flicker" : "Turn off Remove flicker"
        case .strength(let v): "Set strength to \(Int((v * 100).rounded()))%"
        case .smoothing(let n): "Set smoothing to \(n) frames"
        case .method(let m): "Use the \(m.name) method"
        case .slowPan(let on): on ? "Turn on Slow pan" : "Turn off Slow pan"
        case .panEasing(let e): "Set pan easing to \(e.label)"
        case .keyframe(let f, let ev?): "Add a keyframe at frame \(f), \(String(format: "%+.2f", ev)) EV"
        case .keyframe(let f, nil): "Add a keyframe at frame \(f)"
        case .frameRate(let fps): "Set frame rate to \(fps) fps"
        case .startAt(let f, let clock): "Start the video at \(clock) (frame \(f))"
        case .endAt(let f, let clock): "End the video at \(clock) (frame \(f))"
        case .outputSize(let name): "Set the video size to \(name)"
        }
    }

    /// The card's text once the change is made, like "Turned on Remove flicker".
    var doneTitle: String {
        let past = [("Turn ", "Turned "), ("Use the", "Switched to the"), ("Add a", "Added a"), ("Start the", "Started the"), ("End the", "Ended the")]
        for (now, then) in past where title.hasPrefix(now) { return then + title.dropFirst(now.count) }
        return title
    }

    /// The control it changes, to point at after the click.
    var target: TutorialTarget {
        switch change {
        case .removeFlicker, .strength, .smoothing, .method: .deflicker
        case .slowPan, .panEasing: .panToggle
        case .keyframe: .exposureRamp
        case .frameRate: .frameRate
        case .startAt, .endAt: .timeline
        case .outputSize: .videoSize
        }
    }

    /// The AssistantTools tool and arguments that make this change, so it goes through the same code as assistants.
    var call: (tool: String, arguments: [String: Any]) {
        switch change {
        case .removeFlicker(let on): ("update_settings", ["deflicker": ["enabled": on]])
        case .strength(let v): ("update_settings", ["deflicker": ["enabled": true, "strength": v]])
        case .smoothing(let n): ("update_settings", ["deflicker": ["enabled": true, "window": n]])
        case .method(let m): ("update_settings", ["deflicker": ["enabled": true, "method": m.rawValue]])
        case .slowPan(let on): ("update_settings", ["pan": ["enabled": on]])
        case .panEasing(let e): ("update_settings", ["pan": ["easing": e.rawValue]])
        case .keyframe(let f, let ev): ("set_keyframe", ev.map { ["frame": f, "exposure": $0] } ?? ["frame": f])
        case .frameRate(let fps): ("update_settings", ["fps": fps])
        case .startAt(let f, _): ("update_settings", ["first_frame": f])
        case .endAt(let f, _): ("update_settings", ["last_frame": f])
        case .outputSize(let name): ("update_settings", ["size": name])
        }
    }

    struct Invalid: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

    /// Checks a proposal from the model against the allowed values and what is set now.
    /// `frame` is from 1; without it, a keyframe goes at the current frame.
    static func make(setting: String, value: String, frame: Int? = nil, state s: HelpState) throws -> HelpProposal {
        guard s.hasProject else { throw Invalid("No project is open, so there is nothing to change yet.") }
        let v = value.trimmingCharacters(in: .whitespaces).lowercased()
        func flag() throws -> Bool {
            if ["on", "true", "yes", "enable", "enabled", "1"].contains(v) { return true }
            if ["off", "false", "no", "disable", "disabled", "0"].contains(v) { return false }
            throw Invalid("Use on or off for \(setting).")
        }
        func number() throws -> Double {
            let digits = v.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "ev", with: "")
                .replacingOccurrences(of: "frames", with: "").replacingOccurrences(of: "fps", with: "").trimmingCharacters(in: .whitespaces)
            guard let n = Double(digits), n.isFinite else { throw Invalid("“\(value)” isn’t a number.") }
            return n
        }
        let change: Change
        switch setting.lowercased() {
        case "removeflicker", "deflicker":
            let on = try flag()
            guard on != s.deflickerOn else { throw Invalid("Remove flicker is already \(on ? "on" : "off").") }
            change = .removeFlicker(on)
        case "strength":
            var n = try number()
            if n > 1 || v.contains("%") { n /= 100 } // 100 and 100% both mean full strength
            guard (0...1).contains(n) else { throw Invalid("Strength runs from 0% to 100%.") }
            n = (n * 100).rounded() / 100
            guard !s.deflickerOn || abs(n - s.strength) > 0.005 else { throw Invalid("Strength is already \(Int((n * 100).rounded()))%.") }
            change = .strength(n)
        case "smoothing", "window":
            let n = Int(try number().rounded()) | 1
            guard (3...151).contains(n) else { throw Invalid("Smoothing runs from 3 to 151 frames.") }
            guard n != s.smoothing else { throw Invalid("Smoothing is already \(n) frames.") }
            change = .smoothing(n)
        case "method":
            guard let m = DeflickerMethod.allCases.first(where: { $0.rawValue.lowercased() == v || $0.name.lowercased() == v }) else {
                throw Invalid("The methods are \(DeflickerMethod.allCases.map(\.name).joined(separator: " and ")).")
            }
            guard m != s.method else { throw Invalid("\(m.name) is already the method.") }
            change = .method(m)
        case "slowpan", "pan":
            let on = try flag()
            guard on != s.panOn else { throw Invalid("Slow pan is already \(on ? "on" : "off").") }
            change = .slowPan(on)
        case "paneasing", "easing":
            guard let e = PanEasing.allCases.first(where: { $0.rawValue.lowercased() == v || $0.label.lowercased() == v }) else {
                throw Invalid("Easing is one of \(PanEasing.allCases.map(\.label).joined(separator: ", ")).")
            }
            guard e != s.panEasing else { throw Invalid("Pan easing is already \(e.label).") }
            change = .panEasing(e)
        case "keyframe":
            let f = frame ?? s.frame
            guard (1...max(1, s.frameCount)).contains(f), s.frameCount > 0 else { throw Invalid("Frames run from 1 to \(s.frameCount).") }
            var ev: Double?
            if !["", "here", "add", "new", "current"].contains(v) {
                let n = try number()
                guard (-4...4).contains(n) else { throw Invalid("Keyframe exposure runs from -4 to +4 EV.") }
                ev = (n * 100).rounded() / 100
            }
            change = .keyframe(frame: f, exposure: ev)
        case "framerate", "fps":
            let d = try number(), n = Int(d.rounded())
            guard d == d.rounded(), [24, 25, 30, 60].contains(n) else { throw Invalid("The frame rate can be 24, 25, 30 or 60 fps.") }
            guard n != s.fps else { throw Invalid("The video is already \(n) fps.") }
            change = .frameRate(n)
        default:
            throw Invalid("“\(setting)” can’t be proposed. Use one of: \(settings.joined(separator: ", ")).")
        }
        return HelpProposal(change: change)
    }
}

extension HelpProposal {
    /// Changes an answer tells the user to make, like "set strength to 100%", checked like any proposal.
    /// The small model often names a change without calling proposeChange.
    static func mentioned(in text: String, state: HelpState) -> [HelpProposal] {
        let t = text.lowercased()
        var found: [(String, String)] = []
        if let m = t.firstMatch(of: #/strength (?:to|at) (\d{1,3}) ?%/#) { found.append(("strength", m.output.1 + "%")) }
        if let m = t.firstMatch(of: #/smoothing (?:to|at) (\d{1,3}) frames/#) { found.append(("smoothing", String(m.output.1))) }
        if let m = t.firstMatch(of: #/turn (on|off) (?:\*\*)?(remove flicker|deflicker|slow pan)/#) {
            found.append((m.output.2 == "slow pan" ? "slowPan" : "removeFlicker", String(m.output.1)))
        }
        return found.compactMap { try? make(setting: $0.0, value: $0.1, state: state) }
    }
}

/// A button under an answer.
enum HelpAction: Equatable, Identifiable {
    /// Makes a change when clicked, as one undo step.
    case change(HelpProposal)
    /// Highlights a control.
    case showMe(TutorialTarget)
    /// Moves the playhead to a frame (from 1).
    case goTo(frame: Int, timecode: String)

    var id: String { title }

    var title: String {
        switch self {
        case .change(let p): p.title
        case .showMe: "Show me"
        case .goTo(_, let tc): "Go to \(tc)"
        }
    }

    /// Adds actions, skipping ones already there and keeping at most one Show me.
    static func merge(_ list: [HelpAction], _ more: [HelpAction]) -> [HelpAction] {
        var out = list
        for a in more where !out.contains(a) {
            if case .showMe = a, out.contains(where: { if case .showMe = $0 { true } else { false } }) { continue }
            out.append(a)
        }
        return out
    }
}

extension AssistantTools {
    /// Makes a proposed change through the same code the assistant tools use. One undo step.
    func apply(_ p: HelpProposal) throws {
        model.endEdit()
        let (tool, a) = p.call
        switch tool {
        case "set_keyframe":
            try setKeyframe(a)
            if case .keyframe(let f, _) = p.change, model.timeline.frames.indices.contains(f - 1) {
                let name = model.timeline.frames[f - 1].name
                model.seek(f - 1)
                model.selectedKeyframe = model.settings.keyframes.first { $0.frame == name }?.id
            }
        default: try update(a)
        }
        model.endEdit()
    }
}
