import CoreImage
import Foundation
import TimelapseControl
import TimelapseCore

/// Carries out tool calls from assistants, through the same model the buttons use.
/// Arguments were already checked against the tool's schema by the helper.
@MainActor final class AssistantTools {
    /// An error whose text is shown to the assistant as is.
    struct Problem: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

    let model: AppModel
    let job: ExportJob
    private let defaults: UserDefaults

    init(model: AppModel, job: ExportJob, defaults: UserDefaults = .standard) { self.model = model; self.job = job; self.defaults = defaults }

    /// Answers one request from the control socket: `{"tool": ..., "arguments": ...}` in, an MCP tool result out.
    nonisolated func reply(to request: Data) async -> Data {
        // Keeps macOS from slowing the app down while it works in the background.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Answering an assistant")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        return await run(request)
    }

    private func run(_ request: Data) async -> Data {
        let r = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] ?? [:]
        return MCP.encode(await call(r["tool"] as? String ?? "", r["arguments"] as? [String: Any] ?? [:]))
    }

    /// Runs one tool and returns its MCP result. Errors become results with `isError` set.
    func call(_ tool: String, _ a: [String: Any] = [:]) async -> [String: Any] {
        if tool == "ping" { return MCP.text("ok") }
        guard defaults.object(forKey: AssistantSettings.key) as? Bool ?? true else {
            return MCP.text("Assistants are turned off in Timelapse Studio. The user can turn them on in its Settings.", isError: true)
        }
        do {
            switch tool {
            case "get_status": await settle(for: a["wait_seconds"] as? Double ?? 0); return json(status())
            case "list_projects": return json(["projects": model.projects.map(summary)])
            case "open_folder": return try await openFolder(a)
            case "open_project": return try await openProject(a["project"] as? String ?? "")
            case "check_sequence": return json(try await check())
            case "get_frame": return try await picture(a)
            case "update_settings": try update(a); return json(status())
            case "set_keyframe": try setKeyframe(a); return json(status())
            case "remove_keyframe": try removeKeyframe(a); return json(status())
            case "undo": guard model.canUndo else { throw Problem("There is nothing to undo.") }; model.undo(); return json(status())
            case "redo": guard model.canRedo else { throw Problem("There is nothing to redo.") }; model.redo(); return json(status())
            case "export_video": return json(try await export(a))
            case "cancel_export":
                guard job.isRunning else { throw Problem("No export is running.") }
                job.cancel(); await job.finished(); return json(status())
            default: throw Problem("This version of the app doesn’t have “\(tool)”.")
            }
        } catch { return MCP.text(error.localizedDescription, isError: true) }
    }

    private func json(_ object: [String: Any]) -> [String: Any] { MCP.text(String(decoding: MCP.encode(object), as: UTF8.self)) }

    // MARK: Status

    /// Waits for measuring and exporting to finish.
    private func settle(for seconds: Double) async {
        let end = ContinuousClock.now + .seconds(min(50, seconds))
        while model.analysis != nil || job.isRunning, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(200)) }
    }

    private func summary(_ p: Project) -> [String: Any] {
        ["id": p.id.uuidString, "name": p.name, "folder": p.folder.path, "frames": p.frameCount, "open": p.id == model.project?.id]
    }

    /// Everything get_status reports, also returned after each edit.
    func status() -> [String: Any] {
        var out: [String: Any] = ["export": exportStatus()]
        guard let p = model.project else { out["project"] = NSNull(); return out }
        let s = model.settings, t = model.timeline
        out["project"] = summary(p).merging(["photo_size": "\(p.width)x\(p.height)"]) { a, _ in a }
        out["measuring_brightness"] = model.analysis.map { ["done": $0.done, "total": $0.total] } ?? "done"
        func crop(_ c: CropRect) -> [String: Any] { ["x": round(c.x), "y": round(c.y), "width": round(c.width)] }
        out["settings"] = [
            "deflicker": ["enabled": s.deflicker.enabled, "method": s.deflicker.method.rawValue, "strength": round(s.deflicker.strength), "window": s.deflicker.window],
            "pan": ["enabled": s.pan.enabled, "start": crop(s.pan.start), "end": crop(s.pan.end), "easing": s.pan.easing.rawValue],
            "size": s.output.name, "codec": s.codec.rawValue, "fps": s.fps,
            "first_frame": t.range.lowerBound + 1, "last_frame": t.range.upperBound, "left_out": listed(s.excluded.sorted()),
        ] as [String: Any]
        out["keyframes"] = model.keyframes.map { i, k in
            ["frame": i + 1, "file": k.frame, "exposure": round(k.exposure), "temperature": round(k.temperature), "tint": round(k.tint), "curve": k.curve.rawValue] as [String: Any]
        }
        out["folder_problems"] = folderProblems()
        out["video_seconds"] = round(Double(t.range.count) / Double(s.fps))
        out["can_undo"] = model.canUndo
        var warnings: [String] = []
        if !s.codec.supports(s.output) { warnings.append("H.264 stops at 4096 pixels. Choose hevc10 or ProRes for \(s.output.name).") }
        if t.tightestCropWidth > 0, t.tightestCropWidth < s.output.width { warnings.append("The tightest crop is only \(t.tightestCropWidth) pixels wide, so the video is enlarged there.") }
        if !warnings.isEmpty { out["warnings"] = warnings }
        return out
    }

    /// Gaps, duplicates, odd sizes and unreadable photos from the last scan.
    private func folderProblems() -> [String: Any] {
        let s = model.scan
        return ["missing_shots": listed(s.gaps.map { ["after": $0.afterFrame, "missing": $0.missing] as [String: Any] }),
                "duplicates": listed(s.duplicates), "different_size": listed(s.mismatched), "unreadable": listed(s.unreadable)]
    }

    /// The running export, or how the last one ended.
    private func exportStatus() -> [String: Any] {
        func describe(_ s: ExportJob.State?) -> [String: Any] {
            switch s {
            case .running(let p): ["state": "running", "done": p.completed, "total": p.total, "seconds_left": p.fps > 0 ? Int(p.remaining.rounded(.up)) : NSNull()]
            case .done(let url, let bytes, let seconds, let frames): ["state": "done", "file": url.path, "bytes": bytes, "seconds": round(seconds), "frames": frames]
            case .failed(let why): ["state": "failed", "reason": why]
            case .ready, nil: ["state": "none"]
            }
        }
        return describe(job.isRunning ? job.state : job.last)
    }

    /// Three decimals. A decimal number, because JSON would print 0.8 as 0.80000000000000004.
    private func round(_ v: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), v)) }
    /// Long lists are cut, with the full count kept.
    private func listed(_ all: [Any], _ most: Int = 30) -> [String: Any] { all.count > most ? ["count": all.count, "first": Array(all.prefix(most))] : ["count": all.count, "list": all] }

    // MARK: Opening

    private func needProject() throws { if model.project == nil { throw Problem("No project is open. Use open_folder or open_project first.") } }
    private func needIdle() throws { if job.isRunning { throw Problem("A video is being exported, so the open project can’t be switched. Wait for it with get_status.") } }

    /// What went wrong, taken from the alert the app would have shown.
    private func failure() -> Problem {
        defer { model.message = nil }
        return Problem(model.message ?? "Something else was opened in the app at the same time.")
    }

    /// open_folder: opens or creates the folder's project without asking the user.
    private func openFolder(_ a: [String: Any]) async throws -> [String: Any] {
        try needIdle()
        let path = (a["path"] as? String ?? "") as NSString, url = URL(filePath: path.expandingTildeInPath)
        var isDirectory: ObjCBool = false
        guard path.expandingTildeInPath.hasPrefix("/"), FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw Problem("There is no folder at “\(path)”. Give its full path.")
        }
        let folder = url.standardizedFileURL.path
        model.message = nil
        model.showExport = false
        await model.openFolder(url)
        if model.pending?.folder.path == folder {
            model.pending?.dropDuplicates = a["leave_out_duplicates"] as? Bool ?? true
            await model.createProject()
        } else if model.project != nil { await model.rescan() }
        guard model.project?.resolvedFolder()?.standardizedFileURL.path == folder else { throw failure() }
        return json(status())
    }

    /// open_project: finds a project by id, or by name if that is unique.
    private func openProject(_ wanted: String) async throws -> [String: Any] {
        try needIdle()
        var found = model.projects.filter { $0.id.uuidString.caseInsensitiveCompare(wanted) == .orderedSame }
        if found.isEmpty { found = model.projects.filter { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame } }
        guard let target = found.first else { throw Problem("There is no project called “\(wanted)”. See list_projects.") }
        guard found.count == 1 else { throw Problem("\(found.count) projects are called “\(wanted)”. Use an id from list_projects.") }
        model.message = nil
        model.showExport = false
        await model.open(target)
        guard model.project?.id == target.id else { throw failure() }
        return json(status())
    }

    // MARK: Looking

    /// Picks up new photos and waits for their brightness.
    private func measured() async throws {
        try needProject()
        if !job.isRunning { await model.rescan() }
        let end = ContinuousClock.now + .seconds(45)
        while let a = model.analysis {
            guard ContinuousClock.now < end else { throw Problem("Still measuring brightness: \(a.done) of \(a.total) photos. Use get_status with wait_seconds, then try again.") }
            try await Task.sleep(for: .milliseconds(200))
        }
        try needProject()
    }

    /// check_sequence: brightness and colour jumps, summarised by frame range.
    func check() async throws -> [String: Any] {
        try await measured()
        let t = model.timeline, analyzer = model.analyzer, n = t.frames.count
        let colours = await Task.detached(priority: .userInitiated) { analyzer.averageColours(t.frames) }.value
        func report(_ jumps: [SequenceCheck.Jump]) -> [String: Any] {
            let tenth = max(1, (n + 9) / 10)
            var spread: [String: Int] = [:]
            for j in jumps { let k = j.index / tenth; spread["\(k * tenth + 1)-\(min(n, (k + 1) * tenth))", default: 0] += 1 }
            let biggest = jumps.sorted { abs($0.size) > abs($1.size) }.prefix(25)
            return ["count": jumps.count, "by_frame_range": spread,
                    "biggest": biggest.map { ["frame": $0.index + 1, "file": t.frames[$0.index].name, "ev": round($0.size)] as [String: Any] }]
        }
        let before = SequenceCheck.brightnessJumps(t.luminance)
        let after = SequenceCheck.brightnessJumps(t.luminance, adding: t.frames.indices.map { t.corrections[$0] + t.rampExposure(at: $0) })
        return ["frames": n, "brightness_jumps_in_photos": report(before), "brightness_jumps_after_corrections": report(after),
                "colour_jumps": report(SequenceCheck.colourJumps(colours)), "folder_problems": folderProblems(),
                "note": "Sizes are EV steps beyond the surrounding trend, at the first frame after each jump. Only steps over \(SequenceCheck.visibleBrightness) EV (brightness) or \(SequenceCheck.visibleColour) EV (colour) are counted. Corrections don’t change colour jumps."]
    }

    /// A frame argument (number from 1, or file name) as a timeline index.
    private func index(_ value: Any?) throws -> Int {
        let t = model.timeline
        if let name = value as? String {
            guard let i = t.index(of: name) else { throw Problem("“\(name)” isn’t in the sequence. Use the full file name, with its extension.") }
            return i
        }
        guard let n = value as? Int, t.frames.indices.contains(n - 1) else { throw Problem("Frames run from 1 to \(t.frames.count).") }
        return n - 1
    }

    /// get_frame: renders one frame as a JPEG.
    private func picture(_ a: [String: Any]) async throws -> [String: Any] {
        try needProject()
        let i = try index(a["frame"]), original = a["original"] as? Bool ?? false
        let frame = model.timeline.frames[i], p = model.timeline.parameters(at: i), renderer = model.renderer
        let aspect = original ? Double(frame.width) / Double(frame.height) : model.settings.output.aspect
        let size = aspect >= 1 ? CGSize(width: 1280, height: (1280 / aspect).rounded()) : CGSize(width: (1280 * aspect).rounded(), height: 1280)
        let jpeg = try await Task.detached(priority: .userInitiated) { () -> Data in
            let image = try ImageLoader.full(frame, minWidth: Int(Double(size.width) / p.crop.width))
            let out = renderer.output(image, original ? FrameParameters() : p, size: size)
            guard let data = renderer.context.jpegRepresentation(of: out, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.85]) else { throw TimelapseError.unreadable(frame.name) }
            return data
        }.value
        var about: [String: Any] = ["frame": i + 1, "file": frame.name]
        if !original { about["exposure_change_ev"] = round(p.exposureEV); about["deflicker_ev"] = round(model.timeline.corrections.indices.contains(i) ? model.timeline.corrections[i] : 0) }
        return ["content": [["type": "text", "text": String(decoding: MCP.encode(about), as: UTF8.self)],
                            ["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"]], "isError": false]
    }

    // MARK: Editing

    /// update_settings: checks everything first, then applies it as one undo step.
    func update(_ a: [String: Any]) throws {
        try needProject()
        guard !a.isEmpty else { throw Problem("Nothing to change was given.") }
        var new = model.settings
        if let d = a["deflicker"] as? [String: Any] {
            if let v = d["enabled"] as? Bool { new.deflicker.enabled = v }
            if let v = (d["method"] as? String).flatMap(DeflickerMethod.init) { new.deflicker.method = v }
            if let v = d["strength"] as? Double { new.deflicker.strength = v }
            if let v = d["window"] as? Int { new.deflicker.window = v | 1 }
        }
        if let d = a["pan"] as? [String: Any] {
            if let v = d["enabled"] as? Bool { new.pan.enabled = v }
            if let v = (d["easing"] as? String).flatMap(PanEasing.init) { new.pan.easing = v }
            func crop(_ key: String, _ c: inout CropRect) {
                guard let v = d[key] as? [String: Any] else { return }
                c = CropRect(x: v["x"] as? Double ?? c.x, y: v["y"] as? Double ?? c.y, width: v["width"] as? Double ?? c.width)
            }
            crop("start", &new.pan.start); crop("end", &new.pan.end)
        }
        if let v = a["size"] as? String, let size = OutputSize.all.first(where: { $0.name == v }) { new.output = size }
        if let v = (a["codec"] as? String).flatMap(Codec.init) { new.codec = v }
        if let v = a["fps"] as? Int { new.fps = v }

        // Frame numbers mean the sequence as it is now, before anything is left out.
        let t = model.timeline
        if a["first_frame"] != nil || a["last_frame"] != nil {
            let first = try a["first_frame"].map(index) ?? t.range.lowerBound, last = try a["last_frame"].map(index) ?? t.range.upperBound - 1
            guard first <= last else { throw Problem("The first frame must come before the last one.") }
            new.trimIn = first == 0 ? nil : t.frames[first].name
            new.trimOut = last == t.frames.count - 1 ? nil : t.frames[last].name
        }
        let out = a["leave_out"] as? [String] ?? [], back = a["put_back"] as? [String] ?? []
        let names = Set(model.scan.frames.map(\.name))
        if let odd = (out + back).first(where: { !names.contains($0) }) { throw Problem("“\(odd)” isn’t in the folder.") }
        new.excluded.formUnion(out); new.excluded.subtract(back)
        guard !names.subtracting(new.excluded).isEmpty else { throw Problem("That would leave no photos in the sequence.") }
        model.edit { $0 = new }
    }

    /// set_keyframe: changes the keyframe at a frame, or adds one that starts from the current look.
    func setKeyframe(_ a: [String: Any]) throws {
        try needProject()
        let i = try index(a["frame"]), t = model.timeline, name = t.frames[i].name, now = t.parameters(at: i)
        var key = model.settings.keyframes.first { $0.frame == name }
            ?? Keyframe(frame: name, exposure: t.rampExposure(at: i), temperature: now.temperature, tint: now.tint)
        if let v = a["exposure"] as? Double { key.exposure = v }
        if let v = a["temperature"] as? Double { key.temperature = v }
        if let v = a["tint"] as? Double { key.tint = v }
        if let v = (a["curve"] as? String).flatMap(RampCurve.init) { key.curve = v }
        model.edit { s in
            if let at = s.keyframes.firstIndex(where: { $0.id == key.id }) { s.keyframes[at] = key } else { s.keyframes.append(key) }
        }
    }

    /// remove_keyframe: fails if there is no keyframe at that frame.
    private func removeKeyframe(_ a: [String: Any]) throws {
        try needProject()
        let i = try index(a["frame"]), name = model.timeline.frames[i].name
        guard model.settings.keyframes.contains(where: { $0.frame == name }) else { throw Problem("There is no keyframe at frame \(i + 1).") }
        model.edit { $0.keyframes.removeAll { $0.frame == name } }
    }

    // MARK: Export

    /// export_video: starts an export in the background. Refuses to overwrite an existing file.
    /// The in-app assistant passes `show_sheet: false` and shows the progress on its card instead.
    func export(_ a: [String: Any]) async throws -> [String: Any] {
        try needProject()
        if job.isRunning { throw Problem("An export is already running.") }
        try await measured()
        if job.isRunning { throw Problem("An export is already running.") }
        let s = model.settings, t = model.timeline
        guard !t.range.isEmpty else { throw TimelapseError.empty }
        guard s.codec.supports(s.output) else { throw Problem("H.264 stops at 4096 pixels. Choose hevc10 or ProRes for \(s.output.name).") }
        var folder = ExportDestination.folder()
        if let path = a["folder"] as? String {
            let full = (path as NSString).expandingTildeInPath
            guard full.hasPrefix("/") else { throw Problem("Give the folder’s full path.") }
            folder = URL(filePath: full)
        }
        guard FolderPermission.canWrite(to: folder) else {
            throw Problem("Timelapse Studio isn’t allowed to save in “\(folder.path)”. Leave out folder to use \(ExportDestination.folder().path), or ask the user to choose the folder in the Export window.")
        }
        let name: String
        if let given = a["name"] as? String {
            name = ExportDestination.clean(given)
            guard !name.isEmpty else { throw Problem("That name can’t be used.") }
        } else { name = ExportDestination.freshName(model.project?.name ?? "Timelapse", in: folder, s.codec) }
        let url = ExportDestination.url(name, in: folder, s.codec)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Problem("“\(url.lastPathComponent)” already exists there. Choose another name.") }
        model.pause()
        job.start(t, to: url, renderer: model.renderer)
        if a["show_sheet"] as? Bool ?? true { model.showExport = true } // the user sees the progress and can cancel
        return ["started": true, "file": url.path, "frames": t.range.count, "estimated_bytes": Exporter.estimatedBytes(settings: s, frameCount: t.range.count),
                "unreadable_photos_left_out": model.scan.unreadable.count]
    }
}
