import Foundation

/// A change the assistant made, shown as "✓ Turned on Remove flicker  [Undo]".
struct ActionCard: Identifiable, Equatable {
    let id = UUID()
    var title: String
    /// The control it changed, to highlight.
    var target: TutorialTarget?
    /// `AppModel.revision` right after the change, or right after undoing it.
    var revision: Int
    var undone = false

    enum Button: Equatable { case undo, redo, disabled }

    /// Undo (or Redo) works only while nothing else has been edited since; otherwise ⌘Z is the way.
    func button(current: Int) -> Button {
        guard revision == current else { return .disabled }
        return undone ? .redo : .undo
    }

    static let disabledHelp = "Use Edit ▸ Undo (⌘Z)"
}

/// A risky step that waits for the user: starting an export, or leaving photos out.
struct ConfirmCard: Equatable {
    enum Kind: Equatable {
        /// `size` is the new size preset's name, if it changes.
        case export(size: String?)
        /// Photos to leave out, by file name.
        case leaveOut(names: [String])
    }
    enum Status: Equatable {
        case waiting, confirmed, canceled
        /// Confirmed, but it couldn't be done; says why.
        case failed(String)
    }

    var kind: Kind
    var title: String
    var details: [String]
    var confirmTitle: String
    var status = Status.waiting
    /// The export really started, so the card follows its progress.
    var started = false

    var canceledText: String {
        if case .export = kind { "Canceled. Nothing was exported." } else { "Canceled. All photos stay in." }
    }
}

/// When the command bar hands a reply to the drawer, and when it shrinks to its pill.
enum BarRules {
    /// Questions, replies longer than a line, and questions back continue in the drawer.
    static func handsOff(request: String, reply: String) -> Bool {
        let r = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return HelpCommand.isQuestion(request) || r.contains("\n") || r.count > 120 || r.hasSuffix("?")
    }

    /// How long the bar stays open after a reply, or nil to keep it open.
    static func collapseDelay(handedOff: Bool, waiting: Bool, responding: Bool, typing: Bool) -> Duration? {
        if waiting || responding || typing { return nil }
        return handedOff ? .seconds(3) : .seconds(4)
    }

    /// How long the "N changes · Undo all" pill stays.
    static let pillLifetime: Duration = .seconds(8)
}
