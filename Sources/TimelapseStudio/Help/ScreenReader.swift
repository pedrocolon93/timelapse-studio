import AppKit

/// One element of an accessibility tree, real or made up for tests.
protocol ScreenNode {
    var role: String { get }
    var subrole: String? { get }
    var label: String? { get }
    var value: Any? { get }
    var identifier: String? { get }
    var isEnabled: Bool { get }
    var children: [ScreenNode] { get }
}

/// A control on screen, in a few words.
struct ScreenItem: Equatable {
    var kind: String
    var name: String
    var value: String?
    var enabled = true

    var line: String {
        var s = name.isEmpty ? kind : "\(name) \(kind)"
        if let value, !value.isEmpty { s += ": \(value)" }
        if !enabled { s += " (greyed out)" }
        return s
    }
}

/// Reads what the app's own window shows, from its accessibility tree, for the help model.
/// Only this app's views are read, in its own process. Nothing is clicked or changed.
enum ScreenReader {
    /// Short names for the roles worth reporting. Others are walked through but not listed.
    static func kind(role: String, subrole: String?) -> String? {
        switch role {
        case "AXButton", "AXMenuButton": "button"
        case "AXCheckBox": subrole == "AXSwitch" || subrole == "AXToggle" ? "switch" : "checkbox"
        case "AXSlider": "slider"
        case "AXPopUpButton": "menu"
        case "AXRadioButton": "option"
        case "AXTextField", "AXTextArea": "field"
        case "AXStaticText": "text"
        case "AXProgressIndicator": "progress"
        case "AXHeading": "heading"
        default: nil
        }
    }

    /// The listed controls, in reading order, without repeats. Stops after `limit` nodes have been looked at.
    static func items(_ root: ScreenNode, limit: Int = 3000) -> [ScreenItem] {
        var out: [ScreenItem] = [], seen = 0
        func walk(_ node: ScreenNode, _ depth: Int) {
            guard seen < limit, depth < 60 else { return }
            seen += 1
            if let item = item(node), out.last != item { out.append(item) }
            for child in node.children { walk(child, depth + 1) }
        }
        walk(root, 0)
        return out
    }

    /// One node as an item, or nil if it isn't worth listing.
    static func item(_ node: ScreenNode) -> ScreenItem? {
        guard let kind = kind(role: node.role, subrole: node.subrole) else { return nil }
        let target = node.identifier.flatMap { TutorialTarget(rawValue: $0.replacingOccurrences(of: "tutorial.", with: "")) }
        var name = clean(node.label) ?? ""
        var value = text(node.value, kind: kind)
        if kind == "text" { // the words are in the value
            if name.isEmpty { name = value ?? "" }
            value = nil
            guard !name.isEmpty else { return nil }
            return ScreenItem(kind: "text", name: name, value: nil)
        }
        if name.isEmpty, let target { name = target.title }
        if name.isEmpty && (value ?? "").isEmpty { return nil }
        if value == name { value = nil }
        return ScreenItem(kind: kind, name: name, value: value, enabled: node.isEnabled)
    }

    private static func clean(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s.count > 80 ? String(s.prefix(77)) + "…" : s
    }

    /// A value in words: on or off for switches, numbers kept short.
    private static func text(_ v: Any?, kind: String) -> String? {
        switch v {
        case let s as String: return clean(s)
        case let a as NSAttributedString: return clean(a.string)
        case let n as NSNumber:
            if kind == "switch" || kind == "checkbox" { return n.boolValue ? "on" : "off" }
            if kind == "option" { return n.boolValue ? "selected" : nil }
            let d = n.doubleValue
            return d == d.rounded() ? String(Int(d)) : String(format: "%.2f", d)
        default: return nil
        }
    }

    /// The items as lines, cut to fit the model's small context.
    static func format(_ items: [ScreenItem], title: String? = nil, maxItems: Int = 60, maxCharacters: Int = 1500) -> String {
        var lines: [String] = title.map { [$0] } ?? []
        var used = lines.reduce(0) { $0 + $1.count + 1 }, shown = 0
        for item in items.prefix(maxItems) {
            let line = "- " + item.line
            guard used + line.count + 1 <= maxCharacters - 30 else { break }
            lines.append(line); used += line.count + 1; shown += 1
        }
        if shown < items.count { lines.append("… and \(items.count - shown) more") }
        if items.isEmpty { lines.append("Nothing readable is on screen.") }
        return lines.joined(separator: "\n")
    }

    /// The registered controls on screen, described from the app's state. SwiftUI shows only part of its
    /// accessibility tree to its own process, so this fills in the controls the help knows by name.
    static func appItems(_ s: HelpState, visible: Set<TutorialTarget>) -> [ScreenItem] {
        func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        var out: [ScreenItem] = []
        for t in TutorialTarget.allCases where visible.contains(t) {
            switch t {
            case .openFolder: out.append(ScreenItem(kind: "button", name: "Choose Folder…"))
            case .playButton:
                out.append(ScreenItem(kind: "button", name: "Play"))
                if s.frame > 0 { out.append(ScreenItem(kind: "text", name: "Frame \(s.frame) / \(s.frameCount)")) }
            case .frameRate: out.append(ScreenItem(kind: "menu", name: "Frame rate", value: "\(s.fps) fps"))
            case .compare: out.append(ScreenItem(kind: "buttons", name: "Before and After"))
            case .viewMode: out.append(ScreenItem(kind: "buttons", name: "Full photo and Video frame"))
            case .timeline: out.append(ScreenItem(kind: "area", name: "Timeline", value: "\(s.keyframeCount) keyframes"))
            case .addKeyframe: out.append(ScreenItem(kind: "button", name: "Keyframe"))
            case .deflicker:
                out.append(ScreenItem(kind: "switch", name: "Remove flicker", value: s.deflickerOn ? "on" : "off"))
                out.append(ScreenItem(kind: "menu", name: "Method", value: s.method.name, enabled: s.deflickerOn))
                out.append(ScreenItem(kind: "slider", name: "Strength", value: pct(s.strength), enabled: s.deflickerOn))
                out.append(ScreenItem(kind: "slider", name: "Smoothing", value: "\(s.smoothing) frames", enabled: s.deflickerOn))
            case .exposureRamp:
                out.append(ScreenItem(kind: "section", name: "Exposure Ramp", value: s.selectedKeyframe.map { "editing keyframe at \($0)" } ?? "no keyframe selected"))
            case .panToggle: out.append(ScreenItem(kind: "switch", name: "Slow pan", value: s.panOn ? "on" : "off"))
            case .videoSize: out.append(ScreenItem(kind: "menu", name: "Video size"))
            case .exportButton: out.append(ScreenItem(kind: "button", name: "Export", enabled: s.canExport && !s.exporting))
            case .undo: out.append(ScreenItem(kind: "button", name: "Undo"))
            }
        }
        return out
    }

    /// What the main window shows now: the app's named controls, then anything else its accessibility tree reports.
    @MainActor static func read(_ state: HelpState, maxCharacters: Int = 1500) -> String {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue != "AskPanel" && !($0 is NSPanel) }) else {
            return "The Timelapse Studio window isn't open."
        }
        var items = appItems(state, visible: Tutorial.shared.visibleTargets)
        var tree: [ScreenItem] = []
        if let sheet = window.attachedSheet { tree += Self.items(AXNode(sheet)) }
        tree += Self.items(AXNode(window))
        let named = Set(items.map(\.name))
        items += tree.filter { !named.contains($0.name) }
        var title = "Window “\(window.title)”" + (state.hasProject ? "" : ", start screen")
        if window.attachedSheet != nil { title += ", with the Export sheet open" }
        if !state.inspectorShown, state.hasProject { title += "; the Adjustments panel is hidden" }
        return format(items, title: title + ":", maxCharacters: maxCharacters)
    }
}

/// A view or element of this app, read through NSAccessibility.
struct AXNode: ScreenNode {
    let element: NSAccessibilityProtocol
    init(_ element: NSAccessibilityProtocol) { self.element = element }

    var role: String { element.accessibilityRole()?.rawValue ?? "" }
    var subrole: String? { element.accessibilitySubrole()?.rawValue }
    var label: String? {
        if let l = element.accessibilityLabel(), !l.isEmpty { return l }
        return element.accessibilityTitle()
    }
    var value: Any? { element.accessibilityValue() }
    var identifier: String? { element.accessibilityIdentifier() }
    var isEnabled: Bool { element.isAccessibilityEnabled() }
    var children: [ScreenNode] {
        // Hidden and scrolled-away elements aren't on screen.
        (element.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
            .filter { e in
                if let v = e as? NSView, v.isHiddenOrHasHiddenAncestor { return false }
                return true
            }
            .map(AXNode.init)
    }
}
