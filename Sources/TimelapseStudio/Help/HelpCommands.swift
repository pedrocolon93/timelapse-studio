import SwiftUI

/// The Help menu: ask a question, read the guide, and bring back Getting started.
struct HelpCommands: Commands {
    let model: AppModel
    let job: ExportJob

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Ask Timelapse Studio…") { AskPanel.shared.show(model: model, job: job) }.keyboardShortcut("?", modifiers: .command)
            Button("Timelapse Studio Guide") { AskPanel.shared.show(model: model, job: job, guide: true) }
            Divider()
            Button("Show Getting Started") { Tutorial.shared.show() }
            Button("Start Getting Started Over") { Tutorial.shared.show(reset: true) }
        }
    }
}
