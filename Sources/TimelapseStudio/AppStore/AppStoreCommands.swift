import SwiftUI

/// "Support Timelapse Studio…" in the app menu, and GitHub links at the end of the Help menu.
struct AppStoreCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Support Timelapse Studio…") { openWindow(id: SupportWindow.id) }
        }
        CommandGroup(after: .help) {
            Divider()
            Button("Report a Bug…") { openURL(GitHubLinks.bugReport()) }
            Button("Request a Feature…") { openURL(GitHubLinks.featureRequest()) }
            Button("Timelapse Studio on GitHub") { openURL(GitHubLinks.repository) }
        }
    }
}

/// The window behind "Support Timelapse Studio…".
struct SupportWindow: Scene {
    static let id = "support"
    var body: some Scene {
        Window("Support Timelapse Studio", id: Self.id) {
            SupportView().preferredColorScheme(.dark).tint(.amber)
        }
        .windowResizability(.contentSize)
    }
}
