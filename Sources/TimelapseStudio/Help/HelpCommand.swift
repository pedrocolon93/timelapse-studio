import Foundation
import TimelapseCore

/// Something typed to the assistant that the app carries out itself, without the model, like `HelpRouter` for questions.
enum HelpCommand: Equatable {
    /// Made straight away, as one undo step with a card.
    case change(HelpProposal)
    /// Waits for Confirm. `size` is a new `OutputSize` name, or nil to keep the current one.
    case export(size: String?)
    /// Waits for Confirm. Frames from 1.
    case leaveOut(frames: [Int])
    case undo, redo
    /// Recognised, but there is nothing to do or it can't be done; the text says why.
    case refuse(String)

    /// Exporting and leaving photos out only happen after the user clicks Confirm.
    var needsConfirm: Bool {
        switch self { case .export, .leaveOut: true; default: false }
    }

    static let noProject = "Open a folder of photos first (⌘O). Then I can change it."

    /// Reads a command, or returns nil for questions and anything else, which go to `HelpRouter` and the model.
    static func parse(_ text: String, state s: HelpState) -> HelpCommand? {
        guard !isQuestion(text), let intent = Intent(normalized(text)) else { return nil }
        do { return try resolve(intent, s) } catch { return .refuse(error.localizedDescription) }
    }

    /// Questions are answered, not carried out. "Can you…" and "Please…" count as requests.
    static func isQuestion(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if polite.contains(where: t.hasPrefix) { return false }
        if t.hasSuffix("?") { return true }
        let first = t.split(separator: " ").first.map(String.init) ?? ""
        return ["what", "what's", "whats", "how", "why", "where", "when", "which", "who", "is", "are", "does", "did", "should", "explain"].contains(first)
    }

    private static let polite = ["please ", "can you ", "could you ", "would you ", "will you ", "can we ", "i want to ", "i'd like to ", "let's ", "lets ", "go ahead and ", "just "]

    /// Lowercase, without polite words or end punctuation.
    private static func normalized(_ text: String) -> String {
        var t = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, ".!?".contains(last) { t.removeLast() }
        while let p = polite.first(where: t.hasPrefix) { t.removeFirst(p.count) }
        for end in [" please", " for me"] where t.hasSuffix(end) { t.removeLast(end.count) }
        return t.split(separator: " ").joined(separator: " ")
    }

    // MARK: Resolving against the app

    private static func resolve(_ intent: Intent, _ s: HelpState) throws -> HelpCommand {
        switch intent {
        case .undo: return s.canUndo ? .undo : .refuse("There is nothing to undo.")
        case .redo: return s.canRedo ? .redo : .refuse("There is nothing to redo.")
        default: break
        }
        guard s.hasProject else { return .refuse(noProject) }
        func make(_ setting: String, _ value: String, frame: Int? = nil) throws -> HelpCommand {
            .change(try HelpProposal.make(setting: setting, value: value, frame: frame, state: s))
        }
        switch intent {
        case .undo, .redo: return .refuse("")
        case .export(let size):
            if s.exporting { return .refuse("A video is already being exported.") }
            if !s.canExport { return .refuse("There are no frames to export. Check where the video starts and ends.") }
            return .export(size: size == s.sizeName ? nil : size)
        case .leaveOutJumps:
            if s.measuring { return .refuse("Brightness is still being measured. Try again in a moment.") }
            if s.jumps.isEmpty { return .refuse("No brightness jumps were found, so there is nothing to leave out.") }
            return .leaveOut(frames: s.jumps.map(\.frame).sorted())
        case .fixFlicker:
            if !s.deflickerOn { return .change(HelpProposal(change: .removeFlicker(true))) }
            guard let p = HelpRoutes.flickerProposals(s).first else {
                return .refuse("Remove flicker is already at full strength. Flicker that is left comes from the photos themselves.")
            }
            return .change(p)
        case .set(let setting, let value): return try make(setting, value)
        case .keyframe(let at, let ev): return try make("keyframe", ev ?? "here", frame: try frame(at, s))
        case .trim(let end, let at):
            let f = try frame(at, s), clock = HelpState.clock(f - 1, fps: s.fps)
            if end {
                if f <= s.firstFrame { return .refuse("The video has to end after it starts, at frame \(s.firstFrame).") }
                if f == s.lastFrame { return .refuse("The video already ends at frame \(f).") }
                return .change(HelpProposal(change: .endAt(frame: f, clock: clock)))
            }
            if f >= s.lastFrame { return .refuse("The video has to start before it ends, at frame \(s.lastFrame).") }
            if f == s.firstFrame { return .refuse("The video already starts at frame \(f).") }
            return .change(HelpProposal(change: .startAt(frame: f, clock: clock)))
        case .size(let name):
            if name == s.sizeName { return .refuse("The video size is already \(name).") }
            return .change(HelpProposal(change: .outputSize(name)))
        }
    }

    /// A position as a frame from 1. Times count from the first photo.
    private static func frame(_ at: Position, _ s: HelpState) throws -> Int {
        switch at {
        case .here: return max(1, s.frame)
        case .frame(let n):
            guard (1...max(1, s.frameCount)).contains(n) else { throw HelpProposal.Invalid("Frames run from 1 to \(s.frameCount).") }
            return n
        case .seconds(let t):
            let n = Int((t * Double(s.fps)).rounded()) + 1
            guard n <= s.frameCount else { throw HelpProposal.Invalid("The sequence is only \(HelpState.clock(s.frameCount - 1, fps: s.fps)) long.") }
            return n
        }
    }
}

/// Where in the sequence a command points.
enum HelpPosition: Equatable { case here, frame(Int), seconds(Double) }
private typealias Position = HelpPosition

/// What the words ask for, before the app's state is checked.
private enum Intent {
    case undo, redo, export(size: String?), leaveOutJumps, fixFlicker
    /// A `HelpProposal.make` setting and value.
    case set(String, String)
    case keyframe(Position, ev: String?)
    case trim(end: Bool, Position)
    case size(String)

    init?(_ c: String) {
        guard !c.isEmpty else { return nil }
        func has(_ words: String...) -> Bool { words.contains { c.contains($0) } }
        func word(_ w: String) -> Bool { c.range(of: "\\b\(w)\\b", options: .regularExpression) != nil }
        func number(_ m: Substring) -> Double? { Double(m) }

        if c.wholeMatch(of: #/undo|undo that|undo it|undo the last change|take that back/#) != nil { self = .undo; return }
        if c.wholeMatch(of: #/redo|redo that|redo it/#) != nil { self = .redo; return }
        if word("export") || word("render") || has("save the video", "save my video") { self = .export(size: HelpSize.name(in: c)); return }
        if has("jump", "bad frame", "bad photo"), has("leave out", "skip", "exclude", "drop", "take out", "cut out") { self = .leaveOutJumps; return }
        if let m = c.wholeMatch(of: #/(start|begin|end|stop|finish)(?: the (?:video|timelapse|movie|clip))?(?: it)?(?: at| from| on)? (.+)/#)
            ?? c.wholeMatch(of: #/(?:trim|cut|set) the (start|beginning|end)(?: of the video)? (?:to|at) (.+)/#),
           let at = Self.position(String(m.output.2)) {
            self = .trim(end: ["end", "stop", "finish"].contains(m.output.1), at); return
        }
        if word("keyframe"), !has("remove", "delete", "move", "clear", "select", "next", "previous") {
            let at: Position = if let f = c.firstMatch(of: #/frame (\d+)/#) { .frame(Int(f.output.1) ?? 0) }
                else if let t = c.firstMatch(of: #/at (\d+):(\d{2})/#) { .seconds(Double((Int(t.output.1) ?? 0) * 60 + (Int(t.output.2) ?? 0))) }
                else { .here }
            self = .keyframe(at, ev: c.firstMatch(of: #/([+-]?\d+(?:\.\d+)?) ?(?:ev|stops?)\b/#).map { String($0.output.1) }); return
        }
        if let m = c.firstMatch(of: #/(\d+(?:\.\d+)?) ?(?:fps|frames per second|frames a second)/#) ?? c.firstMatch(of: #/frame ?rate(?: to| of| at)? (\d+(?:\.\d+)?)/#) {
            self = .set("frameRate", String(m.output.1)); return
        }
        if word("strength") {
            if has("full", "max") { self = .set("strength", "100%"); return }
            guard let m = c.firstMatch(of: #/(\d+(?:\.\d+)?)/#), let n = number(m.output.1) else { return nil }
            self = .set("strength", m.output.1.contains(".") && n <= 1 ? String(m.output.1) : "\(m.output.1)%"); return
        }
        if has("smoothing", "smooth over"), let m = c.firstMatch(of: #/(\d+)/#) { self = .set("smoothing", String(m.output.1)); return }
        if word("median") { self = .set("method", "median"); return }
        if has("trend line", "trendline") { self = .set("method", "trend line"); return }
        if has("eas") || word("linear") {
            let e = has("in and out", "in-out", "in out", "inout") ? "ease in and out" : has("ease in", "easing in") ? "ease in" : has("ease out", "easing out") ? "ease out" : word("linear") ? "linear" : nil
            guard let e else { return nil }
            self = .set("panEasing", e); return
        }
        if word("pan") || word("zoom") || has("ken burns") {
            let off = has("turn off", "switch off", "disable", "stop", "remove", "no ", "without", "get rid")
            self = .set("slowPan", off ? "off" : "on"); return
        }
        if has("flicker", "jump") {
            if has("turn off", "switch off", "disable", "stop removing", "don't remove", "keep the flicker", "no deflicker") { self = .set("removeFlicker", "off"); return }
            if has("turn on", "switch on", "enable") { self = .set("removeFlicker", "on"); return }
            if has("remove", "fix", "reduce", "get rid", "less", "eliminate", "kill", "clean", "deflicker", "stop", "smooth") { self = .fixFlicker; return }
            return nil
        }
        if HelpSize.isOnlySize(c), let name = HelpSize.name(in: c) { self = .size(name); return }
        return nil
    }

    /// "here", "frame 40", "0:05" or "5 seconds".
    static func position(_ t: String) -> Position? {
        if ["here", "now", "this frame", "the playhead", "the current frame"].contains(t) { return .here }
        if let m = t.wholeMatch(of: #/frame (\d+)/#), let n = Int(m.output.1) { return .frame(n) }
        if let m = t.wholeMatch(of: #/(\d+):(\d{2})/#), let a = Int(m.output.1), let b = Int(m.output.2) { return .seconds(Double(a * 60 + b)) }
        if let m = t.wholeMatch(of: #/(\d+(?:\.\d+)?) ?(?:s|sec|secs|second|seconds)/#), let n = Double(m.output.1) { return .seconds(n) }
        return nil
    }
}

/// Video size words, mapped onto the existing `OutputSize` presets only.
enum HelpSize {
    private static let sizeWords: Set<String> = ["4k", "uhd", "2160", "2160p", "instagram", "insta", "ig", "4:5", "portrait", "tiktok", "tik", "tok", "reels", "reel",
                                                 "stories", "shorts", "vertical", "9:16", "square", "1:1", "dci", "8k", "6k", "5k", "1080", "1080p", "full", "hd"]
    private static let filler: Set<String> = ["make", "it", "the", "video", "size", "resolution", "output", "set", "to", "use", "change", "switch", "for", "in", "a", "an", "format", "at"]

    /// The preset the words name, like "Portrait 4:5" for Instagram.
    static func name(in c: String) -> String? {
        let t = Set(tokens(c))
        let big = !t.isDisjoint(with: ["4k", "uhd", "2160", "2160p"])
        let name: String? = if !t.isDisjoint(with: ["instagram", "insta", "ig", "4:5", "portrait"]) { "Portrait 4:5" }
            else if !t.isDisjoint(with: ["tiktok", "tok", "reels", "reel", "stories", "shorts", "vertical", "9:16"]) { big ? "Vertical 4K" : "Vertical 1080" }
            else if !t.isDisjoint(with: ["square", "1:1"]) { "Square" }
            else if t.contains("dci") { "DCI 4K" }
            else if t.contains("8k") { "8K UHD" }
            else if t.contains("6k") { "6K" }
            else if t.contains("5k") { "5K" }
            else if big { OutputSize.uhd.name }
            else if !t.isDisjoint(with: ["1080", "1080p", "hd"]) { "1080p" }
            else { nil }
        return name.flatMap { n in OutputSize.all.first { $0.name == n }?.name }
    }

    /// True when the text is only a size, like "make it 4K" or "for Instagram".
    static func isOnlySize(_ c: String) -> Bool {
        let t = tokens(c)
        return !t.isEmpty && t.contains(where: sizeWords.contains) && t.allSatisfy { sizeWords.contains($0) || filler.contains($0) }
    }

    private static func tokens(_ c: String) -> [String] {
        c.split { !($0.isLetter || $0.isNumber || $0 == ":") }.map(String.init)
    }
}
