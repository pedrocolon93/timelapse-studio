import SwiftUI
import TimelapseControl
import TimelapseCore

/// The app: one main window, its menus, and the assistant settings window.
@main struct TimelapseStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var model: AppModel { delegate.model }

    var body: some Scene {
        Window("Timelapse Studio", id: "main") {
            RootView(model: model, job: delegate.job)
                .frame(minWidth: 1060, minHeight: 660)
                .preferredColorScheme(.dark)
                .tint(.amber)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { chooseFolder(model) }.keyboardShortcut("o").disabled(delegate.job.isRunning)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            CommandGroup(after: .saveItem) {
                Button("Export…") { model.pause(); model.showExport = true }.keyboardShortcut("e").disabled(model.timeline.range.isEmpty)
                Button("Check Folder for Changes") { Task { await model.rescan() } }.keyboardShortcut("r").disabled(model.project == nil)
            }
            // These keys have no modifier, so they are handled in AppDelegate, which leaves text fields alone.
            CommandMenu("Sequence") {
                Button("Play or Pause (Space)") { model.togglePlay() }
                Button("Add Keyframe (K)") { model.addKeyframe() }
                Button("Previous Keyframe (↑)") { model.stepKeyframe(-1) }
                Button("Next Keyframe (↓)") { model.stepKeyframe(1) }
                Divider()
                Button("Start Here (I)") { model.trimStart() }
                Button("End Here (O)") { model.trimEnd() }
                Divider()
                Button("Compare Before and After (B)") { model.showBefore.toggle() }
            }
            HelpCommands(model: model, job: delegate.job)
            AppStoreCommands()
        }
        Settings { SettingsView(problem: delegate.serverProblem).preferredColorScheme(.dark).tint(.amber) }
        SupportWindow()
    }
}

/// Asks the user for a folder of photos and opens it.
@MainActor func chooseFolder(_ model: AppModel) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "Open"
    panel.message = "Choose a folder of photos exported from Lightroom"
    if panel.runModal() == .OK, let url = panel.url { Task { await model.openFolder(url) } }
}

/// Owns the model and export job, handles single-key shortcuts, and runs the assistant control server.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let job = ExportJob()
    private var monitor: Any?
    private var server: ControlServer?
    private(set) var serverProblem: String?

    override init() {
        super.init()
        model.isExporting = { [job] in job.isRunning }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
        // Sheets block quitting by default, which would hide the question about a running export.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in for window in NSApp.windows { window.attachedSheet?.preventsApplicationTerminationWhenModal = false } }
        }
        AskPanel.shared.configure(model: model, job: job)
        let tools = AssistantTools(model: model, job: job)
        do { server = try ControlServer { await tools.reply(to: $0) } } catch { serverProblem = error.localizedDescription }
        Task.detached(priority: .background) { [analyzer = model.analyzer] in analyzer.prune() }
        ExportDestination.restoreAccess(); TipJar.shared.listen()
    }

    /// Handles a shortcut key without modifiers. False lets the key through, as in text fields.
    private func handle(_ event: NSEvent) -> Bool {
        guard model.project != nil, !model.showExport, NSApp.modalWindow == nil,
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              event.window?.identifier?.rawValue.contains("Settings") != true, !(event.window?.firstResponder is NSText) else { return false }
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 49: model.togglePlay()
        case 123: model.seek(model.playhead - step)
        case 124: model.seek(model.playhead + step)
        case 126: model.stepKeyframe(-1)
        case 125: model.stepKeyframe(1)
        case 51, 117:
            guard model.selectedKeyframe != nil else { return false }
            model.deleteKeyframe()
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "k": model.addKeyframe()
            case "i": model.trimStart()
            case "o": model.trimEnd()
            case "b": model.showBefore.toggle()
            default: return false
            }
        }
        return true
    }

    /// A folder dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { Task { await model.openFolder(url) } }
    }

    /// Coming back from Lightroom is the moment photos are likely to have changed.
    func applicationDidBecomeActive(_ notification: Notification) {
        if !job.isRunning { Task { await model.rescan() } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Saves, and asks before quitting during an export.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.saveNow()
        guard job.isRunning else { server?.stop(); return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop the export and quit?"
        alert.informativeText = "The unfinished video will be deleted."
        alert.addButton(withTitle: "Keep Exporting")
        alert.addButton(withTitle: "Stop and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        job.cancel()
        Task { await job.finished(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
