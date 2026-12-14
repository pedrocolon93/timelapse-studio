import AppKit
import SwiftUI
import Testing
@testable import TimelapseStudio

/// Real mouse events in a real window. 16 frames, so frame i is centred at 85 + (i + 0.5) / 16 * 815.
@MainActor final class TimelineViewTests {
    let fixture = AppModelTests()
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 219), styleMask: [.titled], backing: .buffered, defer: false)
    deinit { try? FileManager.default.removeItem(at: fixture.root) }

    private func show() async throws -> AppModel {
        _ = NSApplication.shared
        let model = try await fixture.opened(16)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TimelineView(model: model))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
        return model
    }
    private func x(_ frame: Int) -> Double { 85 + (Double(frame) + 0.5) / 16 * 815 }
    private func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
    }
    private func click(_ frame: Int, _ y: Double, clicks: Int = 1) { send(.leftMouseDown, x(frame), y, clicks: clicks); send(.leftMouseUp, x(frame), y, clicks: clicks) }

    @Test func clicksAndDragsMoveThePlayhead() async throws {
        let model = try await show()
        defer { window.close() }
        click(10, 70)
        #expect(model.playhead == 10)
        send(.leftMouseDown, x(3), 70); send(.leftMouseDragged, x(12), 70); send(.leftMouseUp, x(12), 70)
        #expect(model.playhead == 12)
    }

    @Test func keyframesAreAddedSelectedAndMoved() async throws {
        let model = try await show()
        defer { window.close() }
        click(4, 16); click(4, 16, clicks: 2)
        #expect(model.keyframes.map(\.index) == [4] && model.selected != nil)
        click(10, 16)
        #expect(model.selected == nil)
        click(4, 16)
        #expect(model.selected != nil && model.keyframes.map(\.index) == [4])
        send(.leftMouseDown, x(4), 16); send(.leftMouseDragged, x(9), 16); send(.leftMouseUp, x(9), 16)
        #expect(model.keyframes.map(\.index) == [9] && model.playhead == 9)
        model.undo()
        #expect(model.keyframes.map(\.index) == [4])
    }

    @Test func trimHandlesChangeTheRange() async throws {
        let model = try await show()
        defer { window.close() }
        send(.leftMouseDown, 89, 135); send(.leftMouseDragged, x(3), 135); send(.leftMouseUp, x(3), 135)
        send(.leftMouseDown, 896, 135); send(.leftMouseDragged, x(11), 135); send(.leftMouseUp, x(11), 135)
        #expect(model.timeline.range == 3..<12)
    }
}
