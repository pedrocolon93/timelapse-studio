import Foundation
import Testing
import TimelapseCore
@testable import TimelapseStudio

/// Commands typed to the assistant, run against a real project. No windows open.
@MainActor @Suite struct AssistantChatTests {
    let base = AppModelTests()

    func send(_ chat: HelpChat, _ text: String, fromBar: Bool = true) async -> ChatMessage {
        chat.ask(text, fromBar: fromBar)
        while chat.isResponding { try? await Task.sleep(for: .milliseconds(5)) }
        return chat.messages.last!
    }

    @Test func editsBumpTheRevision() async throws {
        let m = try await base.opened()
        let r = m.revision
        m.edit { $0.fps = 30 }
        #expect(m.revision == r + 1)
        m.undo(); m.redo()
        #expect(m.revision == r + 3)
        m.edit { $0.fps = 30 } // no change, no new revision
        #expect(m.revision == r + 3)
    }

    @Test func aCommandIsOneUndoableCard() async throws {
        let m = try await base.opened(), chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        let reply = await send(chat, "set strength to 100%")
        #expect(m.settings.deflicker.strength == 1 && reply.cards.map(\.title) == ["Set strength to 100%"])
        #expect(chat.messages.first?.fromBar == true)
        let card = reply.cards[0]
        #expect(card.button(current: m.revision) == .undo)
        chat.undo(card.id, in: reply.id)
        #expect(m.settings.deflicker.strength == 0.8 && chat.messages.last!.cards[0].undone)
        chat.redo(card.id, in: reply.id)
        #expect(m.settings.deflicker.strength == 1 && !chat.messages.last!.cards[0].undone)

        m.edit { $0.fps = 30 } // the user changes something else
        #expect(chat.messages.last!.cards[0].button(current: m.revision) == .disabled)
        chat.undo(card.id, in: reply.id) // does nothing now
        #expect(m.settings.fps == 30 && m.settings.deflicker.strength == 1)
    }

    @Test func refusalsChangeNothing() async throws {
        let m = try await base.opened(), chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        let before = m.settings
        let reply = await send(chat, "strength 150%")
        #expect(reply.cards.isEmpty && reply.text.contains("0% to 100%") && m.settings == before)
    }

    @Test func undoCommandMarksTheCard() async throws {
        let m = try await base.opened(), chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        let first = await send(chat, "turn on slow pan")
        #expect(m.settings.pan.enabled)
        _ = await send(chat, "undo")
        #expect(!m.settings.pan.enabled)
        #expect(chat.messages.first { $0.id == first.id }?.cards.first?.undone == true)
    }

    @Test func exportWaitsForConfirm() async throws {
        let m = try await base.opened(), job = ExportJob(), chat = HelpChat(tools: AssistantTools(model: m, job: job))
        let reply = await send(chat, "export for instagram")
        #expect(reply.confirm?.status == .waiting && !job.isRunning && m.settings.output.name == "4K UHD")
        #expect(reply.confirm?.title == "Export Portrait 4:5?")
        chat.cancel(reply.id)
        #expect(chat.messages.last?.confirm?.status == .canceled && !job.isRunning && m.settings.output.name == "4K UHD")
        // A new request cancels a waiting confirm.
        _ = await send(chat, "export")
        _ = await send(chat, "30 fps")
        #expect(chat.messages.compactMap(\.confirm).allSatisfy { $0.status == .canceled })
    }

    @Test func leavingOutJumpsIsConfirmedThenUndoable() async throws {
        let m = try await HelpActionTests().stepped(), chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        m.edit { $0.deflicker.enabled = false }
        let reply = await send(chat, "leave out the jump frames")
        #expect(reply.confirm?.status == .waiting && m.settings.excluded.isEmpty)
        await chat.confirm(reply.id)
        let done = chat.messages.last!
        #expect(done.confirm?.status == .confirmed && !m.settings.excluded.isEmpty && done.cards.count == 1)
        chat.undo(done.cards[0].id, in: done.id)
        #expect(m.settings.excluded.isEmpty)
    }

    @Test func undoAllTakesBackTheLastRequest() async throws {
        let m = try await base.opened(), chat = HelpChat(tools: AssistantTools(model: m, job: ExportJob()))
        let reply = await send(chat, "set strength to 100%")
        #expect(chat.canUndoAll(reply.id))
        chat.undoAll(reply.id)
        #expect(m.settings.deflicker.strength == 0.8 && !chat.canUndoAll(reply.id))
    }
}
