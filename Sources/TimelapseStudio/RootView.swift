import SwiftUI
import TimelapseCore

/// The main window: sidebar, then either the start screen or the editor with its inspector.
struct RootView: View {
    @Bindable var model: AppModel
    let job: ExportJob
    @AppStorage("showInspector") private var showInspector = true
    @State private var isTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model).navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            if let project = model.project {
                HStack(spacing: 0) {
                    EditorView(model: model)
                    if showInspector {
                        Divider()
                        InspectorView(model: model).frame(width: 300)
                    }
                }
                    .tutorialLayer(model: model, job: job, card: .bottomTrailing)
                    .navigationTitle(project.name)
                    .navigationSubtitle("\(model.timeline.frames.count.grouped) frames · \(String(project.width)) × \(String(project.height))")
                    .toolbar { editorToolbar }
            } else {
                StartView(model: model, isTargeted: isTargeted).tutorialLayer(model: model, job: job, card: .bottomTrailing).navigationTitle("Timelapse Studio")
                    .toolbar { ToolbarItem(placement: .primaryAction) { HelpToolbarButton() } }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.openFolder(url) }
            return true
        } isTargeted: { isTargeted = $0 }
        .sheet(isPresented: $model.showExport) { ExportSheet(model: model, job: job) }
        .alert("Timelapse Studio", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
    }

    @ToolbarContentBuilder private var editorToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo).help("Undo (⌘Z)").tutorialTarget(.undo)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo).help("Redo (⇧⌘Z)")
            Button("Adjustments", systemImage: "sidebar.right") { showInspector.toggle() }.help("Show or hide adjustments")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { model.pause(); model.showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon) }
                .buttonStyle(.borderedProminent).tint(.amber).foregroundStyle(.black)
                .disabled(model.timeline.range.isEmpty).help("Export (⌘E)").tutorialTarget(.exportButton)
        }
        ToolbarItem(placement: .primaryAction) { HelpToolbarButton() }
    }
}

/// The ? at the right of the toolbar: opens or closes the help panel.
struct HelpToolbarButton: View {
    var body: some View {
        let open = AskPanel.shared.isOpen
        Button { AskPanel.shared.toggle() } label: { Label("Ask Timelapse Studio", systemImage: open ? "questionmark.circle.fill" : "questionmark.circle") }
            .help(open ? "Close help (⌘?)" : "Ask Timelapse Studio (⌘?)")
            .accessibilityLabel(open ? "Close help" : "Ask Timelapse Studio")
    }
}
