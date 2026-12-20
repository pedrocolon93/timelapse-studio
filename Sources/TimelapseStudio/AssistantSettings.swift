import SwiftUI

/// Settings window: turning assistants on or off, and how to connect one.
struct AssistantSettings: View {
    /// UserDefaults key for whether assistants may use the app.
    static let key = "allowAssistants"
    let problem: String?
    @AppStorage(AssistantSettings.key) private var allowed = true
    @State private var copied: String?

    private var helper: String { Bundle.main.bundleURL.appending(path: "Contents/Helpers/timelapse-mcp").path }
    private var command: String { "claude mcp add --scope user timelapse-studio -- '\(helper.replacing("'", with: "'\\''"))'" }
    private var config: String {
        let object = ["mcpServers": ["timelapse-studio": ["command": helper]]]
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let AI assistants use this app", isOn: $allowed)
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
            } footer: {
                Text("Assistants on this Mac can open folders, look at frames, change settings and export videos. They can’t change your photos, delete projects or replace a video.")
                    .foregroundStyle(.secondary)
            }
            Section("Connect") {
                copyRow("Claude Code", "Run this once in Terminal", command)
                copyRow("Claude desktop app", "Add this to claude_desktop_config.json, then restart Claude", config)
            }
        }
        .formStyle(.grouped).frame(width: 560).fixedSize(horizontal: false, vertical: true)
    }

    /// A setup snippet with a Copy button.
    private func copyRow(_ title: String, _ hint: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading) { Text(title); Text(hint).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(copied == title ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = title
                }.accessibilityLabel("Copy for \(title)")
            }
            Text(text).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
        }
    }
}
