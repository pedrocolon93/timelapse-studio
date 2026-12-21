import Foundation
import TimelapseCore

/// Carrying out commands: changes as cards with Undo, and confirm cards for exporting and leaving photos out.
extension HelpChat {
    private var model: AppModel { tools.model }

    /// Runs a recognised command into the current answer.
    func run(_ command: HelpCommand) {
        guard let i = messages.lastIndex(where: { $0.role == .assistant }) else { return }
        switch command {
        case .refuse(let why): setReply(why)
        case .change(let p):
            if let problem = makeChange(p, in: i, note: false) { setReply(problem); return }
            switch p.change {
            case .startAt: setReply("Done. Earlier photos stay in the project.")
            case .endAt: setReply("Done. Later photos stay in the project.")
            default: setReply("Done.")
            }
        case .undo:
            step(undo: true)
            setReply("Undid the last change.")
        case .redo:
            step(undo: false)
            setReply("Redid the change.")
        case .export(let size):
            messages[i].confirm = exportCard(size)
            setReply("Check this, then export.")
        case .leaveOut(let frames):
            let t = model.timeline
            let names = frames.filter { t.frames.indices.contains($0 - 1) }.map { t.frames[$0 - 1].name }
            let n = names.count, list = frames.prefix(6).map(String.init).joined(separator: ", ") + (frames.count > 6 ? "…" : "")
            messages[i].confirm = ConfirmCard(kind: .leaveOut(names: names), title: "Leave out \(n) \(n == 1 ? "photo" : "photos")?",
                                              details: ["\(n == 1 ? "Frame" : "Frames") \(list) · they stay in the folder", "The video gets \(n) \(n == 1 ? "frame" : "frames") shorter."],
                                              confirmTitle: "Leave out")
            setReply("\(n == 1 ? "This photo jumps" : "These \(n) photos jump") in brightness.")
        }
    }

    /// Makes a change as one undo step and adds its card. Returns the problem if it couldn't be made.
    @discardableResult func makeChange(_ p: HelpProposal, in i: Int, note: Bool = true) -> String? {
        guard messages.indices.contains(i), !messages[i].cards.contains(where: { $0.title == p.doneTitle && !$0.undone }) else { return nil }
        do {
            try tools.apply(p)
            messages[i].cards.append(ActionCard(title: p.doneTitle, target: p.target, revision: model.revision))
            Tutorial.shared.highlight(p.target, title: "Changed", text: "\(p.doneTitle). Undo it on the card or with ⌘Z.", seconds: 5)
            return nil
        } catch {
            if note { messages.append(ChatMessage(role: .note, text: error.localizedDescription)) }
            return error.localizedDescription
        }
    }

    // MARK: Undo

    /// A card's Undo: only while it is still the newest change.
    func undo(_ card: ActionCard.ID, in message: ChatMessage.ID) {
        guard let c = find(card, message), c.button(current: model.revision) == .undo else { return }
        step(undo: true)
    }

    /// A card's Redo, after its Undo, while nothing else has changed.
    func redo(_ card: ActionCard.ID, in message: ChatMessage.ID) {
        guard let c = find(card, message), c.button(current: model.revision) == .redo else { return }
        step(undo: false)
    }

    /// Whether the pill's Undo all can take back every change of this answer.
    func canUndoAll(_ message: ChatMessage.ID) -> Bool {
        messages.first { $0.id == message }?.cards.last { !$0.undone }?.button(current: model.revision) == .undo
    }

    /// Takes back every change of this answer, newest first. They are consecutive undo steps.
    func undoAll(_ message: ChatMessage.ID) {
        guard canUndoAll(message), let i = messages.firstIndex(where: { $0.id == message }) else { return }
        for j in messages[i].cards.indices.reversed() where !messages[i].cards[j].undone {
            model.endEdit(); model.undo()
            messages[i].cards[j].undone = true
            messages[i].cards[j].revision = model.revision
        }
    }

    /// Undoes or redoes one step, and updates the card it belongs to, if any.
    private func step(undo: Bool) {
        let before = model.revision
        model.endEdit()
        if undo { model.undo() } else { model.redo() }
        guard model.revision != before else { return }
        for i in messages.indices {
            for j in messages[i].cards.indices where messages[i].cards[j].revision == before && messages[i].cards[j].undone != undo {
                messages[i].cards[j].undone = undo
                messages[i].cards[j].revision = model.revision
                if let t = messages[i].cards[j].target { Tutorial.shared.highlight(t, title: undo ? "Undone" : "Redone", text: messages[i].cards[j].title, seconds: 4) }
            }
        }
    }

    private func find(_ card: ActionCard.ID, _ message: ChatMessage.ID) -> ActionCard? {
        messages.first { $0.id == message }?.cards.first { $0.id == card }
    }

    // MARK: Confirm

    private func exportCard(_ size: String?) -> ConfirmCard {
        let s = model.settings, frames = model.timeline.range.count
        let out = size.flatMap { n in OutputSize.all.first { $0.name == n } } ?? s.output
        var details = ["\(out.width) × \(out.height) · \(s.codec.name) · \(s.fps) fps",
                       "\(frames.grouped) frames · \(String(format: "%.1f", Double(frames) / Double(max(1, s.fps)))) s"]
        if size != nil { details.append("Video size: \(s.output.name) → \(out.name)") }
        if !s.codec.supports(out) { details.append("H.264 stops at 4096 pixels. Choose another format in the Export window.") }
        return ConfirmCard(kind: .export(size: size), title: "Export \(out.name)?", details: details, confirmTitle: "Export")
    }

    /// Carries out a confirm card.
    func confirm(_ message: ChatMessage.ID) async {
        guard let i = messages.firstIndex(where: { $0.id == message }), let card = messages[i].confirm, card.status == .waiting else { return }
        messages[i].confirm?.status = .confirmed
        switch card.kind {
        case .export(let size):
            if let size, let problem = makeChange(HelpProposal(change: .outputSize(size)), in: i, note: false) { messages[i].confirm?.status = .failed(problem); return }
            tools.job.reset()
            do {
                _ = try await tools.export(["show_sheet": false])
                if let j = messages.firstIndex(where: { $0.id == message }) { messages[j].confirm?.started = true }
            } catch {
                if let j = messages.firstIndex(where: { $0.id == message }) { messages[j].confirm?.status = .failed(error.localizedDescription) }
            }
        case .leaveOut(let names):
            do {
                model.endEdit()
                try tools.update(["leave_out": names])
                model.endEdit()
                messages[i].cards.append(ActionCard(title: "Left out \(names.count) \(names.count == 1 ? "photo" : "photos")", target: .timeline, revision: model.revision))
                Tutorial.shared.highlight(.timeline, title: "Changed", text: "The photos are left out. Undo it on the card or with ⌘Z.", seconds: 5)
            } catch {
                messages[i].confirm?.status = .failed(error.localizedDescription)
            }
        }
    }

    func cancel(_ message: ChatMessage.ID) {
        guard let i = messages.firstIndex(where: { $0.id == message }), messages[i].confirm?.status == .waiting else { return }
        messages[i].confirm?.status = .canceled
    }

    /// A new request cancels any confirm still waiting.
    func cancelWaiting() {
        for i in messages.indices where messages[i].confirm?.status == .waiting { messages[i].confirm?.status = .canceled }
    }

    /// The bar handed this answer to the drawer.
    func markHandedOff(_ message: ChatMessage.ID) {
        if let i = messages.firstIndex(where: { $0.id == message }) { messages[i].handedOff = true }
    }
}
