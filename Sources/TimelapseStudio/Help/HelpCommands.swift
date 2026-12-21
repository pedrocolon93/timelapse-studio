import SwiftUI

/// The Help menu: ask in the drawer, the command bar, the guide, and Getting started.
struct HelpCommands: Commands {
    let model: AppModel
    let job: ExportJob

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Ask Timelapse Studio…") { HelpUI.shared.showAsk() }.keyboardShortcut("?", modifiers: .command)
            Button("Command Bar") { HelpUI.shared.openBar() }.keyboardShortcut("k", modifiers: .command)
            Button("Timelapse Studio Guide") { HelpUI.shared.showAsk(guide: true) }
            Divider()
            Button("Show Getting Started") { showGettingStarted() }
            Button("Start Getting Started Over") { showGettingStarted(reset: true) }
        }
    }

    /// The card on the start screen; the drawer's tab in the editor.
    private func showGettingStarted(reset: Bool = false) {
        Tutorial.shared.show(reset: reset)
        if model.project != nil { HelpUI.shared.openDrawer(.gettingStarted) }
    }
}
