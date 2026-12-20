import SwiftUI
import TimelapseCore

/// Lists projects and, for the open one, problems found in its folder.
struct SidebarView: View {
    @Bindable var model: AppModel
    @State private var removing: Project?

    var body: some View {
        List {
            Section {
                Button { model.close() } label: { Label { Text("New timelapse") } icon: { Image(systemName: "plus").foregroundStyle(.secondary) } }.buttonStyle(.plain)
            }
            if !model.projects.isEmpty {
                Section("Projects") { ForEach(model.projects) { row($0) } }
            }
            if model.project != nil, hasChecks { Section("Sequence checks") { checks } }
        }
        .listStyle(.sidebar)
        .confirmationDialog("Delete the project “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { p in
            Button("Delete Project", role: .destructive) { model.remove(p) }
        } message: { _ in Text("Its keyframes and settings will be lost. Your photos and videos stay where they are.") }
    }

    private func row(_ p: Project) -> some View {
        let isOpen = p.id == model.project?.id
        return Button { Task { await model.open(p) } } label: {
            HStack {
                Label { Text(p.name).lineLimit(1) } icon: { Image(systemName: "film").foregroundStyle(.secondary) }
                Spacer(minLength: 4)
                Text(p.frameCount.grouped).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(RoundedRectangle(cornerRadius: 6).fill(isOpen ? Color.white.opacity(0.12) : .clear).padding(.horizontal, 8))
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .contextMenu {
            Button("Show Photos in Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.folder]) }
            Button("Delete Project…", role: .destructive) { removing = p }
        }
    }

    /// Whether there is anything to list under Sequence checks.
    private var hasChecks: Bool {
        let s = model.scan
        return !(s.gaps.isEmpty && s.duplicates.isEmpty && s.unreadable.isEmpty && s.mismatched.isEmpty && model.settings.excluded.isEmpty)
    }

    @ViewBuilder private var checks: some View {
        ForEach(model.scan.gaps.prefix(20), id: \.afterFrame) { gap in
            check("\(gap.missing) missing after \(number(gap.afterFrame))", "exclamationmark.triangle", .yellow,
                  "The camera skipped \(gap.missing == 1 ? "a shot" : "\(gap.missing) shots") here. Click to see it.") { jump(gap.afterFrame) }
        }
        ForEach(model.scan.duplicates.prefix(20), id: \.self) { name in
            let isOut = model.settings.excluded.contains(name)
            HStack {
                check("Duplicate \(name)", "square.on.square", .secondary, "Identical to the photo before it") { if !isOut { jump(name) } }
                    .strikethrough(isOut)
                Spacer(minLength: 4)
                Button(isOut ? "Use" : "Leave out") {
                    model.edit { if isOut { $0.excluded.remove(name) } else { $0.excluded.insert(name) } }
                }.controlSize(.small)
            }
        }
        ForEach(model.scan.unreadable.prefix(20), id: \.self) { name in
            check("Can’t read \(name)", "xmark.octagon", .red, "Left out. Export it again from Lightroom and it will be added back.") {
                if let folder = model.project?.folder { NSWorkspace.shared.activateFileViewerSelecting([folder.appending(path: name)]) }
            }
        }
        if !model.scan.mismatched.isEmpty {
            check("\(model.scan.mismatched.count) in a different size", "aspectratio", .yellow,
                  "These photos are a different size from the rest, so the picture may jump.") { jump(model.scan.mismatched[0]) }
        }
    }

    private func check(_ text: String, _ icon: String, _ color: Color, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(text).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: icon).foregroundStyle(color) }
        }.buttonStyle(.plain).help(help)
    }

    /// "frame N" for a photo in the sequence, or its file name if it isn't.
    private func number(_ name: String) -> String { model.timeline.index(of: name).map { "frame \(($0 + 1).grouped)" } ?? name }
    /// Moves the playhead to a photo, if it is in the sequence.
    private func jump(_ name: String) { if let i = model.timeline.index(of: name) { model.seek(i) } }
}
