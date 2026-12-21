import AppKit
import Observation
import SwiftUI
import TimelapseCore

/// Where videos go, for the export sheet and for assistants.
enum ExportDestination {
    static let folderKey = "exportFolder"
    /// A security-scoped bookmark to the chosen folder, so the sandboxed app can still write there after a relaunch.
    static let bookmarkKey = "exportFolderBookmark"
    static func folder(_ path: String = UserDefaults.standard.string(forKey: folderKey) ?? "") -> URL {
        path.isEmpty ? FolderPermission.home.appending(path: "Movies/Timelapse Studio") : URL(filePath: path)
    }

    /// Saves the folder the user chose in an Open panel.
    static func choose(_ url: URL, defaults: UserDefaults = .standard) {
        defaults.set(url.path, forKey: folderKey)
        defaults.set(try? url.bookmarkData(options: .withSecurityScope), forKey: bookmarkKey)
    }

    /// Reopens access to the chosen folder for as long as the app runs. Called once at launch.
    static func restoreAccess(defaults: UserDefaults = .standard) {
        var stale = false
        guard let data = defaults.data(forKey: bookmarkKey),
              let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        if stale || url.path != defaults.string(forKey: folderKey) { choose(url, defaults: defaults) }
    }
    /// A file name without slashes, colons or a leading dot.
    static func clean(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-").replacing(":", with: "-")
        return n.hasPrefix(".") ? String(n.drop { $0 == "." }) : n
    }
    static func url(_ name: String, in folder: URL, _ codec: Codec) -> URL { folder.appending(path: name + "." + codec.fileExtension) }
    /// `base`, or `base 2` and so on if that is taken.
    static func freshName(_ base: String, in folder: URL, _ codec: Codec) -> String {
        ([base] + (2...999).map { "\(base) \($0)" }).first { !FileManager.default.fileExists(atPath: url($0, in: folder, codec).path) } ?? base
    }
}

/// Runs one export at a time on its own thread and publishes its progress and result.
@MainActor @Observable final class ExportJob {
    /// What the export sheet shows.
    enum State {
        case ready
        case running(ExportProgress)
        case done(url: URL, bytes: Int, seconds: Double, frames: Int)
        case failed(String)
    }
    private(set) var state = State.ready
    /// How the last export ended. Stays after the sheet is closed.
    @ObservationIgnored private(set) var last: State?
    @ObservationIgnored private var exporter: Exporter?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { if case .running = state { true } else { false } }

    /// Starts writing `timeline` to `url`. Does nothing if an export is already running.
    func start(_ timeline: Timeline, to url: URL, renderer: FrameRenderer) {
        guard !isRunning else { return }
        let total = timeline.range.count, began = ProcessInfo.processInfo.systemUptime
        let exporter = Exporter(timeline: timeline, destination: url, renderer: renderer)
        self.exporter = exporter
        state = .running(ExportProgress(completed: 0, total: total, fps: 0, remaining: 0))
        last = nil
        task = Task {
            let result: Result<Void, Error> = await withCheckedContinuation { c in
                // Its own thread, because the export blocks until it is finished.
                Thread.detachNewThread {
                    c.resume(returning: Result {
                        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try exporter.run { p in Task { @MainActor in if self.isRunning { self.state = .running(p) } } }
                    })
                }
            }
            switch result {
            case .success:
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                state = .done(url: url, bytes: bytes, seconds: ProcessInfo.processInfo.systemUptime - began, frames: total)
                if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            case .failure(TimelapseError.cancelled): state = .ready
            case .failure(let error): state = .failed(error.localizedDescription)
            }
            if case .ready = state {} else { last = state }
            self.exporter = nil
        }
    }

    /// Stops the running export. The exporter deletes the unfinished file.
    func cancel() { exporter?.cancel() }
    /// Waits until the current export has ended.
    func finished() async { await task?.value }
    /// Back to the options screen, unless an export is running.
    func reset() { if !isRunning { state = .ready } }
}

/// The export sheet: format and destination options, then progress, then the result.
struct ExportSheet: View {
    @Bindable var model: AppModel
    let job: ExportJob
    @AppStorage(ExportDestination.folderKey) private var folderPath = ""
    @State private var name = ""
    @State private var confirmReplace = false
    @State private var freeSpace: Int?

    private var folder: URL { ExportDestination.folder(folderPath) }
    private var cleanName: String { ExportDestination.clean(name) }
    private var destination: URL { ExportDestination.url(cleanName, in: folder, model.settings.codec) }
    private var frames: Int { model.timeline.range.count }
    private var estimate: Int { Exporter.estimatedBytes(settings: model.settings, frameCount: frames) }

    var body: some View {
        Group {
            switch job.state {
            case .ready: options
            case .running(let p): progress(p)
            case .done(let url, let bytes, let seconds, let frames): finished(url, bytes, seconds, frames)
            case .failed(let text): failed(text)
            }
        }
        .frame(width: 540)
        .interactiveDismissDisabled(job.isRunning)
        .onAppear { job.reset(); name = freshName(); checkSpace() }
        .task { // Lightroom may still be writing, so look again now and for as long as photos are being left out.
            while !Task.isCancelled {
                if case .ready = job.state { await model.rescan() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func freshName() -> String { ExportDestination.freshName(model.project?.name ?? "Timelapse", in: folder, model.settings.codec) }

    /// Looks up free space on the destination's volume.
    private func checkSpace() {
        var at = folder
        while !FileManager.default.fileExists(atPath: at.path), at.path != "/" { at.deleteLastPathComponent() }
        freeSpace = (try? at.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage).map { Int($0) }
    }

    private func edit<T>(_ path: WritableKeyPath<ProjectSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: path] }, set: { v in model.edit { $0[keyPath: path] = v } })
    }

    // MARK: Options

    private var options: some View {
        let s = model.settings
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                title("Export video", "\(frames.grouped) frames · \(Duration.seconds(Double(frames) / Double(s.fps)).formatted(.time(pattern: .minuteSecond)))")
                Spacer()
                AskButton(question: "Which export format and size should I choose?") { model.showExport = false }.font(.title3) // the answer is in the drawer
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach([Codec.hevc10, .h264, .proRes422HQ, .proRes4444], id: \.self) { preset($0) }
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow { label("Size"); Picker("Size", selection: edit(\.output)) { ForEach(OutputSize.all) { Text($0.label).tag($0) } }.labelsHidden().fixedSize() }
                GridRow { label("Frame rate"); Picker("Frame rate", selection: edit(\.fps)) { ForEach([24, 25, 30, 60], id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                GridRow { label("Name"); TextField("Name", text: $name).textFieldStyle(.roundedBorder) }
                GridRow {
                    label("Save to")
                    HStack {
                        Label((folder.path as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Change…", action: chooseDestination)
                    }
                }
            }
            if let problem { Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.yellow) }.font(.callout) }
            else if model.analysis != nil && s.deflicker.enabled { Label("Still measuring brightness. You can export when that’s done.", systemImage: "hourglass").font(.callout).foregroundStyle(.secondary) }
            if let first = model.scan.unreadable.first {
                let n = model.scan.unreadable.count
                Label { Text(n == 1 ? "\(first) can’t be read and won’t be in the video." : "\(n) photos can’t be read and won’t be in the video, starting with \(first).") + Text(" If Lightroom is still exporting, wait for it to finish.") }
                    icon: { Image(systemName: "xmark.octagon").foregroundStyle(.red) }.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("About \(estimate.formatted(.byteCount(style: .file)))").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Cancel", role: .cancel) { model.showExport = false }.keyboardShortcut(.cancelAction)
                Button { if FileManager.default.fileExists(atPath: destination.path) { confirmReplace = true } else { start() } } label: { Text("Export")}
                    .buttonStyle(AmberButton()).keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || cleanName.isEmpty || (model.analysis != nil && s.deflicker.enabled))
            }.controlSize(.large)
        }
        .padding(24)
        .confirmationDialog("Replace “\(destination.lastPathComponent)”?", isPresented: $confirmReplace) {
            Button("Replace", role: .destructive) { start() }
        } message: { Text("A video with this name is already in that folder.") }
    }

    /// Why the export can't start, if it can't.
    private var problem: String? {
        let s = model.settings
        if !s.codec.supports(s.output) { return "H.264 stops at 4096 pixels. Choose HEVC or ProRes for \(s.output.name)." }
        if let freeSpace, freeSpace > 0, freeSpace < estimate { return "Only \(freeSpace.formatted(.byteCount(style: .file))) is free there. Choose another folder or a smaller format." }
        return nil
    }

    private func start() {
        model.endEdit()
        job.start(model.timeline, to: destination, renderer: model.renderer)
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { ExportDestination.choose(url); folderPath = url.path; checkSpace() }
    }

    /// A selectable card for one video format.
    private func preset(_ codec: Codec) -> some View {
        let isOn = model.settings.codec == codec
        return Button { model.edit { $0.codec = codec } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(codec.name).fontWeight(.semibold)
                Text(codec.detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(RoundedRectangle(cornerRadius: 9).fill(isOn ? Color.amber.opacity(0.14) : .white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isOn ? Color.amber : .white.opacity(0.1), lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func title(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(a).font(.title2.bold()); Text(b).foregroundStyle(.secondary).monospacedDigit() }
    }
    private func label(_ t: String) -> some View { Text(t).foregroundStyle(.secondary) }

    // MARK: Progress

    private func ring(_ value: Double, @ViewBuilder _ center: () -> some View) -> some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 10)
            Circle().trim(from: 0, to: value).stroke(Color.amber, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
            center()
        }.frame(width: 148, height: 148).padding(5)
    }

    private func progress(_ p: ExportProgress) -> some View {
        let part = Double(p.completed) / Double(max(1, p.total))
        let all = model.timeline, at = min(all.frames.count - 1, all.range.lowerBound + max(0, p.completed - 1))
        return VStack(alignment: .leading, spacing: 22) {
            title("Exporting", destination.lastPathComponent)
            HStack(spacing: 28) {
                ring(part) { Text(part, format: .percent.precision(.fractionLength(0))).font(.system(size: 34, weight: .semibold)).monospacedDigit() }
                    .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(Text(part, format: .percent.precision(.fractionLength(0))))
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(p.completed.grouped) / \(p.total.grouped) frames").font(.title3.weight(.medium))
                    Text(p.fps > 0 ? "\(Int(p.fps.rounded())) frames per second" : "Starting…").foregroundStyle(.secondary)
                    if p.fps > 0 { Text(p.remaining < 1 ? "Finishing…" : "About \(Duration.seconds(p.remaining.rounded(.up)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))) left").foregroundStyle(.secondary) }
                    if at >= 0 {
                        ThumbView(key: all.frames[at].cacheKey) { await model.proxies.thumbnail(for: all.frames[at]) }
                            .frame(width: 128, height: 72).clipShape(RoundedRectangle(cornerRadius: 5)).padding(.top, 4)
                    }
                }.monospacedDigit()
            }
            HStack { Spacer(); Button("Cancel Export") { job.cancel() }.controlSize(.large).keyboardShortcut(.cancelAction) }
        }.padding(24)
    }

    private func finished(_ url: URL, _ bytes: Int, _ seconds: Double, _ frames: Int) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 28) {
                ring(1) { Image(systemName: "checkmark").font(.system(size: 42, weight: .semibold)).foregroundStyle(Color.amber) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your video is ready").font(.title2.bold())
                    Text(url.lastPathComponent).lineLimit(2)
                    Text("\(bytes.formatted(.byteCount(style: .file))) · \(frames.grouped) frames in \(Duration.seconds(max(1, seconds.rounded())).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack {
                Button("Done") { model.showExport = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button { NSWorkspace.shared.open(url) } label: { Text("Play")}.buttonStyle(AmberButton()).keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }.padding(24)
    }

    private func failed(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            title("The export stopped", "Nothing was saved, and no existing video was changed.")
            Label { Text(text) } icon: { Image(systemName: "xmark.octagon").foregroundStyle(.red) }.fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Close") { model.showExport = false }; Button("Back to Options") { job.reset() }.keyboardShortcut(.defaultAction) }.controlSize(.large)
        }.padding(24)
    }
}
