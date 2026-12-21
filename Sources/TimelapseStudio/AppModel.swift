import AppKit
import CoreImage
import Observation
import TimelapseCore

/// Set from one thread, read from another.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// A scanned folder waiting for the user to confirm it as a new project.
struct PendingFolder {
    var folder: URL
    var result: ScanResult
    var dropDuplicates = true
}

/// The app's state: the open project, its timeline, playback, analysis and undo history.
/// Views and assistant tools both change the project only through this model.
@MainActor @Observable final class AppModel {
    // Projects
    private(set) var projects: [Project] = []
    private(set) var project: Project?
    /// What the folder scan last found. Damaged photos are kept out of the sequence.
    private(set) var scan = ScanResult()
    private(set) var luminance: [String: Double] = [:]
    private(set) var timeline = Timeline(frames: [], luminance: [:], settings: ProjectSettings())
    private var frames: [SourceFrame] = []
    /// The folder scan exactly as it came back, to tell whether anything changed.
    @ObservationIgnored private var lastScan = ScanResult()
    /// Versions of photos that turned out to be damaged when decoded. A new export gets a new key and is tried again.
    @ObservationIgnored private var damaged: Set<String> = []
    /// Counts requests to open something, so a slow scan can't replace a newer choice.
    @ObservationIgnored private var request = 0

    // Start screen
    private(set) var scanning: (name: String, done: Int, total: Int)?
    var pending: PendingFolder?
    var message: String?

    // Editor
    private(set) var playhead = 0
    private(set) var isPlaying = false
    private(set) var shownFPS = 0
    var showBefore = false
    var showOutput = false
    var showExport = false
    var selectedKeyframe: UUID?
    /// The picture on screen and the frame it belongs to.
    private(set) var picture: (index: Int, image: CIImage)?

    // Analysis
    private(set) var analysis: (done: Int, total: Int)?
    private(set) var lastAnalysisDecoded = 0
    @ObservationIgnored private(set) var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var analysisFlag = CancelFlag()

    @ObservationIgnored let analyzer: Analyzer
    @ObservationIgnored let proxies: ProxyCache
    @ObservationIgnored let renderer = FrameRenderer()
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var sharpTask: Task<Void, Never>?
    @ObservationIgnored private var isRescanning = false
    /// Sandbox access to the open project's folder.
    @ObservationIgnored private var folderAccess: FolderAccess?
    /// Asks the user to grant access to a folder the sandbox hides. Returns the folder they chose.
    @ObservationIgnored var requestAccess: (URL) async -> URL? = { await FolderPermission.ask($0) }
    /// Set by the app. The open project can't be switched while its video is being written.
    @ObservationIgnored var isExporting: () -> Bool = { false }

    private var undoStack: [ProjectSettings] = []
    private var redoStack: [ProjectSettings] = []
    @ObservationIgnored private var editKey: String?
    /// Goes up with every edit, undo, redo and project switch, so the assistant can tell whether its change is still the newest.
    private(set) var revision = 0

    init(support: URL = URL.applicationSupportDirectory.appending(path: "Timelapse Studio"),
         cache: URL = URL.cachesDirectory.appending(path: "Timelapse Studio")) {
        store = ProjectStore(directory: support.appending(path: "Projects"))
        analyzer = Analyzer(cacheDirectory: cache)
        proxies = ProxyCache(analyzer: analyzer)
        projects = store.all()
    }

    var settings: ProjectSettings { project?.settings ?? ProjectSettings() }
    var currentFrame: SourceFrame? { timeline.frames.indices.contains(playhead) ? timeline.frames[playhead] : nil }

    // MARK: Opening

    /// Opens the folder's existing project, or scans it and shows it as `pending` for confirmation.
    func openFolder(_ url: URL) async {
        guard !isExporting() else { NSSound.beep(); return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        // Dropping one photo means "this folder".
        var folder = (isDirectory.boolValue ? url : url.deletingLastPathComponent()).standardizedFileURL
        if let known = projects.first(where: { $0.resolvedFolder()?.standardizedFileURL.path == folder.path }) { await open(known); return }
        close()
        pending = nil
        // In the App Sandbox, a dropped photo grants only that photo, and assistants name folders the user never chose.
        if !FolderPermission.canRead(folder) {
            guard let granted = await requestAccess(folder) else {
                message = "Timelapse Studio wasn’t allowed to open “\(folder.lastPathComponent)”. Choose it with File › Open Folder."
                return
            }
            folder = granted.standardizedFileURL
            if let known = projects.first(where: { $0.resolvedFolder()?.standardizedFileURL.path == folder.path }) { await open(known); return }
        }
        guard let result = await scanFolder(folder) else { return }
        guard !result.frames.isEmpty else {
            message = result.unreadable.isEmpty
                ? "“\(folder.lastPathComponent)” has no photos in it. Export JPEG or TIFF files from Lightroom, then drop that folder here."
                : "None of the photos in “\(folder.lastPathComponent)” can be read. If Lightroom is still exporting, try again when it’s done."
            return
        }
        pending = PendingFolder(folder: folder, result: result)
    }

    /// Turns the pending folder into a new project and opens it.
    func createProject() async {
        guard let pending else { return }
        var new = Project(folder: pending.folder)
        if pending.dropDuplicates { new.settings.excluded = Set(pending.result.duplicates) }
        self.pending = nil
        load(new, pending.result)
        saveNow()
    }

    /// Rescans a saved project's folder and opens it. Sets `message` if the folder is gone or empty.
    func open(_ target: Project) async {
        guard target.id != project?.id else { return }
        guard !isExporting() else { NSSound.beep(); return }
        close()
        pending = nil
        guard let access = target.accessFolder() else {
            message = "The folder for “\(target.name)” is missing. If it’s on an external drive, connect the drive and try again."
            return
        }
        let folder = access.url
        guard let result = await scanFolder(folder) else { access.stop(); return }
        guard !result.frames.isEmpty else { access.stop(); message = "The folder for “\(target.name)” no longer has any readable photos."; return }
        var found = target
        found.folder = folder
        if let newBookmark = access.newBookmark { found.bookmark = newBookmark }
        load(found, result)
        folderAccess = access
    }

    /// Scans in the background. Nil if it failed or a newer request came in meanwhile.
    private func scanFolder(_ folder: URL) async -> ScanResult? {
        request += 1
        let mine = request
        scanning = (folder.lastPathComponent, 0, 0)
        defer { if mine == request { scanning = nil } }
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try FolderScanner.scan(folder) { done, total in
                    Task { @MainActor in if mine == self.request, self.scanning != nil { self.scanning = (folder.lastPathComponent, done, total) } }
                }
            }.value
            return mine == request ? result : nil
        } catch {
            guard mine == request else { return nil }
            message = "“\(folder.lastPathComponent)” can’t be opened. \(error.localizedDescription)"
            return nil
        }
    }

    /// Makes `new` the open project, clearing history, then starts measuring.
    private func load(_ new: Project, _ result: ScanResult) {
        project = new
        undoStack = []; redoStack = []; editKey = nil; revision += 1
        luminance = [:]
        damaged = []
        use(result)
        playhead = timeline.range.lowerBound
        showCurrent()
        analyze()
    }

    /// Takes a scan as the current set of photos, leaving out ones known to be damaged.
    private func use(_ result: ScanResult) {
        lastScan = result
        scan = result
        frames = result.frames.filter { !damaged.contains($0.cacheKey) }
        scan.unreadable = (result.unreadable + result.frames.filter { damaged.contains($0.cacheKey) }.map(\.name)).sorted()
        refresh()
        guard let first = timeline.frames.first else { return }
        project?.frameCount = timeline.frames.count
        project?.width = first.width
        project?.height = first.height
        project?.cover = analyzer.proxyURL(for: timeline.frames[timeline.frames.count / 2]).lastPathComponent
    }

    /// Back to the start screen.
    func close() {
        guard !isExporting() else { NSSound.beep(); return }
        request += 1
        scanning = nil
        pause()
        saveNow()
        analysisFlag.set()
        sharpTask?.cancel()
        analysis = nil
        project = nil; scan = ScanResult(); lastScan = ScanResult(); frames = []; luminance = [:]; picture = nil
        folderAccess?.stop(); folderAccess = nil
        selectedKeyframe = nil; showExport = false
        refresh()
    }

    /// Deletes a project's saved settings. The photos are not touched.
    func remove(_ target: Project) {
        if project?.id == target.id {
            close()
            guard project == nil else { return }
        }
        store.delete(target)
        projects.removeAll { $0.id == target.id }
    }

    /// Where a project's cover thumbnail is cached, if it has one.
    func coverURL(_ p: Project) -> URL? { p.cover.map { analyzer.proxyURL(for: SourceFrame(url: p.folder, captureDate: nil, width: 1, height: 1, fileSize: 0, modified: .now)).deletingLastPathComponent().appending(path: $0) } }

    // MARK: Keeping up with Lightroom

    /// Looks for photos that were added, removed or exported again.
    func rescan() async {
        guard !isRescanning, let current = project, let folder = folderAccess?.url ?? current.resolvedFolder() else { return }
        isRescanning = true
        defer { isRescanning = false }
        guard let result = try? await Task.detached(operation: { try FolderScanner.scan(folder) }).value,
              project?.id == current.id, !result.frames.isEmpty,
              result.frames != lastScan.frames || result.unreadable != lastScan.unreadable else { return }
        let name = currentFrame?.name
        use(result)
        if let name, let i = timeline.index(of: name) { playhead = i } else { playhead = clamp(playhead) }
        picture = nil
        showCurrent()
        analyze()
        scheduleSave()
    }

    /// Measures brightness of every photo in the background, cancelling any earlier run.
    private func analyze() {
        analysisFlag.set()
        let flag = CancelFlag()
        analysisFlag = flag
        let list = frames
        analysis = (0, list.count)
        analysisTask = Task {
            let result = await Task.detached(priority: .utility) { [analyzer] in
                analyzer.analyze(list, progress: { done, total in
                    if done % 10 == 0 || done == total { Task { @MainActor in if !flag.isSet, self.analysis != nil { self.analysis = (done, total) } } }
                }, isCancelled: { flag.isSet })
            }.value
            guard !flag.isSet else { return }
            analysis = nil
            lastAnalysisDecoded = result.decoded
            luminance = result.luminance
            if !result.failed.isEmpty {
                // Damaged photos can't be exported either, so they leave the sequence and get listed.
                let bad = Set(result.failed)
                damaged.formUnion(frames.filter { bad.contains($0.name) }.map(\.cacheKey))
                frames.removeAll { bad.contains($0.name) }
                scan.unreadable = (scan.unreadable + result.failed).sorted()
            }
            refresh()
            playhead = clamp(playhead)
            showCurrent()
        }
    }

    /// Rebuilds the timeline from the current photos, brightness and settings.
    private func refresh() {
        timeline = Timeline(frames: frames, luminance: luminance, settings: settings, reusing: timeline)
    }

    // MARK: Editing

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Changes that share a key, such as one slider drag, undo together until `endEdit()`.
    func edit(_ key: String? = nil, _ change: (inout ProjectSettings) -> Void) {
        guard let old = project?.settings else { return }
        var new = old
        change(&new)
        guard new != old else { return }
        if key == nil || key != editKey {
            undoStack.append(old)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        editKey = key
        redoStack = []
        apply(new)
    }

    /// Ends a grouped edit, so the next change gets its own undo step.
    func endEdit() { editKey = nil }

    /// Sets new settings, keeps the playhead on the same photo, and schedules a save.
    private func apply(_ new: ProjectSettings) {
        let name = currentFrame?.name, hadSamePhotos = new.excluded == settings.excluded
        project?.settings = new
        revision += 1
        refresh()
        if !hadSamePhotos {
            playhead = name.flatMap { timeline.index(of: $0) } ?? clamp(playhead)
            project?.frameCount = timeline.frames.count
            picture = nil
            showCurrent()
        }
        if let k = selectedKeyframe, !new.keyframes.contains(where: { $0.id == k }) { selectedKeyframe = nil }
        scheduleSave()
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(settings); editKey = nil
        apply(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(settings); editKey = nil
        apply(next)
    }

    /// Saves shortly after the last change, so a slider drag writes once.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .seconds(0.6)); if !Task.isCancelled { saveNow() } }
    }

    /// Writes the open project to disk and moves it to the top of the list.
    func saveNow() {
        saveTask?.cancel()
        guard var p = project else { return }
        p.modified = .now
        do { try store.save(p) } catch { message = "Your edits couldn’t be saved. \(error.localizedDescription)" }
        projects.removeAll { $0.id == p.id }
        projects.insert(p, at: 0)
    }

    // MARK: Keyframes

    /// Keyframes whose photo is in the sequence, with their frame index, in order.
    var keyframes: [(index: Int, key: Keyframe)] {
        settings.keyframes.compactMap { k in timeline.keyframeIndex(k).map { ($0, k) } }.sorted { $0.0 < $1.0 }
    }
    var selected: Keyframe? { settings.keyframes.first { $0.id == selectedKeyframe } }

    func addKeyframe() {
        guard let frame = currentFrame else { return }
        if let existing = settings.keyframes.first(where: { $0.frame == frame.name }) { selectedKeyframe = existing.id; return }
        // Start from the look already on screen, so adding a keyframe changes nothing by itself.
        let now = timeline.parameters(at: playhead)
        let key = Keyframe(frame: frame.name, exposure: timeline.rampExposure(at: playhead), temperature: now.temperature, tint: now.tint)
        edit { $0.keyframes.append(key) }
        selectedKeyframe = key.id
    }

    /// Changes the selected keyframe. Calls with the same `key` undo together, like `edit`.
    func editKeyframe(_ key: String? = nil, _ change: (inout Keyframe) -> Void) {
        guard let id = selectedKeyframe else { return }
        edit(key.map { $0 + id.uuidString }) { s in
            if let i = s.keyframes.firstIndex(where: { $0.id == id }) { change(&s.keyframes[i]) }
        }
    }

    /// Moves a keyframe to another frame, unless one is already there.
    func moveKeyframe(_ id: UUID, to index: Int) {
        let name = timeline.frames.indices.contains(index) ? timeline.frames[index].name : ""
        guard !name.isEmpty, !settings.keyframes.contains(where: { $0.frame == name && $0.id != id }) else { return }
        edit("move" + id.uuidString) { s in
            if let i = s.keyframes.firstIndex(where: { $0.id == id }) { s.keyframes[i].frame = name }
        }
    }

    func deleteKeyframe() {
        guard let id = selectedKeyframe else { return }
        edit { $0.keyframes.removeAll { $0.id == id } }
    }

    /// Jumps to and selects the next keyframe (positive) or the previous one (negative).
    func stepKeyframe(_ direction: Int) {
        let all = keyframes
        let next = direction > 0 ? all.first { $0.index > playhead } : all.last { $0.index < playhead }
        guard let next else { return }
        seek(next.index)
        selectedKeyframe = next.key.id
    }

    // MARK: Trimming

    func trimStart() { setTrim(start: playhead) }
    func trimEnd() { setTrim(end: playhead) }

    /// Sets the first and/or last frame of the video by index. Clamped so start never passes end.
    func setTrim(start: Int? = nil, end: Int? = nil, key: String? = nil) {
        guard !timeline.frames.isEmpty else { return }
        let last = timeline.range.upperBound - 1
        if let start { let i = min(clamp(start), last); edit(key) { $0.trimIn = i == 0 ? nil : timeline.frames[i].name } }
        if let end {
            let i = max(clamp(end), timeline.range.lowerBound)
            edit(key) { $0.trimOut = i == timeline.frames.count - 1 ? nil : timeline.frames[i].name }
        }
    }

    // MARK: Playback

    private func clamp(_ i: Int) -> Int { max(0, min(timeline.frames.count - 1, i)) }

    func seek(_ i: Int) {
        pause()
        playhead = clamp(i)
        showCurrent()
    }

    /// Shows the playback copy at once, then a sharper version when the playhead rests.
    private func showCurrent() {
        sharpTask?.cancel()
        guard let frame = currentFrame else { picture = nil; return }
        let i = playhead
        if let hit = proxies.cached(frame) { picture = (i, CIImage(cgImage: hit)) } else {
            proxies.load(frame) { image in
                Task { @MainActor in
                    if let image, self.currentFrame == frame, !self.isPlaying { self.picture = (i, CIImage(cgImage: image)) }
                }
            }
        }
        guard !isPlaying else { return }
        sharpTask = Task {
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            let sharp = await Task.detached { try? ImageLoader.full(frame, minWidth: 3000) }.value
            if let sharp, !Task.isCancelled, currentFrame == frame { picture = (i, sharp) }
        }
    }

    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var playStart = (time: 0.0, frame: 0)
    @ObservationIgnored private var shownTimes: [Double] = []

    /// Plays or pauses.
    func togglePlay() { isPlaying ? pause() : play() }

    /// Starts looping playback over the trimmed range at the project's frame rate.
    func play() {
        guard timeline.range.count > 1 else { return }
        sharpTask?.cancel()
        let from = timeline.range.contains(playhead + 1) ? playhead : timeline.range.lowerBound
        playStart = (CACurrentMediaTime(), from)
        isPlaying = true
        shownTimes = []
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func pause() {
        guard isPlaying else { return }
        clock?.invalidate(); clock = nil
        isPlaying = false
        showCurrent()
    }

    /// Called 120 times a second while playing: picks the frame for the current time and preloads ahead.
    private func tick() {
        let range = timeline.range, now = CACurrentMediaTime()
        guard !range.isEmpty else { return pause() }
        let passed = Int((now - playStart.time) * Double(settings.fps))
        let offset = max(0, playStart.frame - range.lowerBound) + passed
        let i = range.lowerBound + offset % range.count
        guard i != picture?.index || i != playhead else { return }
        if playhead != i {
            playhead = i
            for ahead in 1...36 {
                let next = range.lowerBound + (i - range.lowerBound + ahead) % range.count
                proxies.load(timeline.frames[next], urgent: ahead < 6)
            }
        }
        // If this frame isn't ready, keep the last one up and stay in time.
        if let hit = proxies.cached(timeline.frames[i]) {
            picture = (i, CIImage(cgImage: hit))
            shownTimes.append(now)
            shownTimes.removeAll { now - $0 > 1 }
            let fps = now - playStart.time < 1 ? settings.fps : shownTimes.count
            if abs(fps - shownFPS) > 1 || fps == settings.fps { if shownFPS != fps { shownFPS = fps } }
        }
    }

    /// Changes the frame rate without a jump in playback.
    func changeFPS(_ fps: Int) {
        edit { $0.fps = fps }
        if isPlaying { playStart = (CACurrentMediaTime(), playhead) }
    }
}
