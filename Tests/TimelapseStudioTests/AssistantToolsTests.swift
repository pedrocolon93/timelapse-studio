import AVFoundation
import Foundation
import Testing
import TimelapseControl
import TimelapseCore
@testable import TimelapseStudio

/// Calls a tool the way the helper does, through JSON.
private struct Wire {
    let tools: AssistantTools
    func call(_ name: String, _ a: [String: Any] = [:]) async -> [String: Any] {
        let reply = await tools.reply(to: MCP.encode(["tool": name, "arguments": a]))
        return (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
    }
}

@MainActor @Suite struct AssistantToolsTests {
    let base = AppModelTests()

    private func tools(_ m: AppModel) -> (Wire, ExportJob) {
        let job = ExportJob()
        m.isExporting = { job.isRunning }
        return (Wire(tools: AssistantTools(model: m, job: job, defaults: UserDefaults(suiteName: "tl-\(UUID().uuidString)")!)), job)
    }
    func failed(_ r: [String: Any]) -> Bool { r["isError"] as? Bool ?? true }
    func text(_ r: [String: Any]) -> String { ((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "" }
    func body(_ r: [String: Any]) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text(r).utf8))) as? [String: Any] ?? [:] }
    func at(_ r: [String: Any], _ path: String...) -> Any? { path.reduce(body(r) as Any?) { ($0 as? [String: Any])?[$1] } }

    @Test func opensAFolderAndReportsIt() async throws {
        for i in 0..<10 { try base.write("\(i).jpg", gray: 0.4 + 0.02 * CGFloat(i)) }
        let m = base.model(), (t, _) = tools(m)
        #expect(failed(await t.call("check_sequence")))
        #expect(failed(await t.call("open_folder", ["path": "/nowhere"])))
        #expect(!failed(await t.call("open_folder", ["path": base.photos.path])))
        let r = await t.call("get_status", ["wait_seconds": 20.0])
        #expect(at(r, "measuring_brightness") as? String == "done" && at(r, "settings", "last_frame") as? Int == 10)
        #expect(at(r, "project", "name") as? String == "Sunset" && text(r).contains(#""strength":0.8,"#))
        m.close()
        let again = await t.call("open_project", ["project": "sunset"])
        #expect(!failed(again) && m.project != nil)
        #expect(failed(await t.call("open_project", ["project": "Sunrise"])))
    }

    @Test func anEmptyFolderIsExplainedWithoutAnAlert() async throws {
        try FileManager.default.createDirectory(at: base.photos, withIntermediateDirectories: true)
        let m = base.model(), (t, _) = tools(m)
        let r = await t.call("open_folder", ["path": base.photos.path])
        #expect(failed(r) && text(r).contains("no photos") && m.message == nil)
    }

    @Test func settingsChangeInOneUndoStep() async throws {
        let m = try await base.opened(), (t, _) = tools(m), before = m.settings
        let r = await t.call("update_settings", ["deflicker": ["strength": 0.5, "window": 10], "fps": 30, "size": "1080p", "codec": "h264",
                                                 "first_frame": 2, "last_frame": "7.jpg", "leave_out": ["4.jpg"], "pan": ["enabled": true, "end": ["x": 0.2]]])
        #expect(!failed(r))
        let s = m.settings
        #expect(s.deflicker.strength == 0.5 && s.deflicker.window == 11 && s.fps == 30 && s.output.name == "1080p" && s.codec == .h264)
        #expect(s.trimIn == "1.jpg" && s.trimOut == "7.jpg" && s.excluded == ["4.jpg"] && s.pan.enabled && s.pan.end.x == 0.2 && s.pan.end.y == 0.1)
        _ = await t.call("undo")
        #expect(m.settings == before)
        #expect(failed(await t.call("undo")))
    }

    @Test func deflickerMethodIsSetAndReported() async throws {
        let m = try await base.opened(), (t, _) = tools(m)
        #expect(at(await t.call("get_status"), "settings", "deflicker", "method") as? String == DeflickerMethod.trendLine.rawValue)
        let r = await t.call("update_settings", ["deflicker": ["method": "median"]])
        #expect(!failed(r) && m.settings.deflicker.method == .median && at(r, "settings", "deflicker", "method") as? String == "median")
        _ = await t.call("undo")
        #expect(m.settings.deflicker.method == .trendLine && !m.canUndo)
    }

    @Test func aBadChangeChangesNothing() async throws {
        let m = try await base.opened(), (t, _) = tools(m), before = m.settings
        #expect(failed(await t.call("update_settings", ["fps": 60, "first_frame": 8, "last_frame": 3])))
        #expect(failed(await t.call("update_settings", ["fps": 60, "first_frame": 11])))
        #expect(failed(await t.call("update_settings", ["fps": 60, "leave_out": ["x.jpg"]])))
        #expect(failed(await t.call("update_settings", ["leave_out": (0..<10).map { "\($0).jpg" }])))
        #expect(m.settings == before && !m.canUndo)
    }

    @Test func keyframes() async throws {
        let m = try await base.opened(), (t, _) = tools(m)
        _ = await t.call("set_keyframe", ["frame": 1, "exposure": 1.0])
        _ = await t.call("set_keyframe", ["frame": "0.jpg", "tint": 5.0])
        #expect(m.settings.keyframes.count == 1 && m.settings.keyframes[0].exposure == 1 && m.settings.keyframes[0].tint == 5)
        #expect(failed(await t.call("remove_keyframe", ["frame": 2])))
        _ = await t.call("remove_keyframe", ["frame": 1])
        #expect(m.settings.keyframes.isEmpty)
    }

    @Test func findsFlickerAndSeesItFixed() async throws {
        for i in 0..<40 { try base.write(String(format: "%02d.jpg", i), gray: i == 20 ? 0.55 : 0.5) }
        let m = base.model(), (t, _) = tools(m)
        _ = await t.call("open_folder", ["path": base.photos.path, "leave_out_duplicates": false])
        _ = await t.call("update_settings", ["deflicker": ["strength": 1.0]])
        let r = await t.call("check_sequence")
        #expect(at(r, "brightness_jumps_in_photos", "count") as? Int == 2 && at(r, "brightness_jumps_after_corrections", "count") as? Int == 0)
        #expect(at(r, "colour_jumps", "count") as? Int == 0)
        let all = at(r, "brightness_jumps_in_photos", "biggest") as? [[String: Any]]
        #expect(Set(all?.compactMap { $0["frame"] as? Int } ?? []) == [21, 22])
    }

    @Test func showsAFrame() async throws {
        let m = try await base.opened(), (t, _) = tools(m)
        for (original, width, height) in [(false, 1280, 720), (true, 1280, 853)] {
            let r = await t.call("get_frame", ["frame": 5, "original": original])
            let image = (r["content"] as? [[String: Any]])?.last
            let data = Data(base64Encoded: image?["data"] as? String ?? "") ?? Data()
            let source = CGImageSourceCreateWithData(data as CFData, nil)!, cg = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            #expect(image?["mimeType"] as? String == "image/jpeg" && cg.width == width && cg.height == height)
        }
        #expect(m.playhead == 0 && !m.canUndo)
    }

    @Test func exportsButNeverReplaces() async throws {
        let m = try await base.opened(), (t, job) = tools(m), folder = base.root.appending(path: "out")
        m.edit { $0.output = OutputSize.all[0] }
        let r = await t.call("export_video", ["name": "Night", "folder": folder.path])
        #expect(!failed(r), "\(text(r))")
        let file = folder.appending(path: "Night.mp4")
        let done = await t.call("get_status", ["wait_seconds": 50.0])
        #expect(at(done, "export", "state") as? String == "done" && at(done, "export", "file") as? String == file.path)
        job.reset() // closing the sheet doesn't lose the result
        let later = await t.call("get_status")
        #expect(at(later, "export", "state") as? String == "done")
        let bytes = try Data(contentsOf: file)
        #expect(failed(await t.call("export_video", ["name": "Night", "folder": folder.path])))
        #expect(try Data(contentsOf: file) == bytes)
        #expect(failed(await t.call("cancel_export")))
    }

    @Test func canBeTurnedOff() async throws {
        let m = try await base.opened(), d = UserDefaults(suiteName: "tl-\(UUID().uuidString)")!
        d.set(false, forKey: AssistantSettings.key)
        let t = Wire(tools: AssistantTools(model: m, job: ExportJob(), defaults: d))
        let off = await t.call("get_status"), ping = await t.call("ping")
        #expect(failed(off) && !failed(ping))
    }

    @Test func schemaNamesMatchTheApp() {
        let p = Tool.all.first { $0.name == "update_settings" }!
        #expect(p.options("size") == OutputSize.all.map(\.name) && Set(p.options("codec")) == Set(Codec.allCases.map(\.rawValue)))
        let listed = MCP.respond(to: Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)) { _, _ in [:] }
        let tools = ((listed.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        let update = tools?.first { $0["name"] as? String == "update_settings" }
        let method = [("inputSchema", "properties"), ("deflicker", "properties"), ("method", "enum")].reduce(update as Any?) { node, step in
            ((node as? [String: Any])?[step.0] as? [String: Any])?[step.1]
        }
        #expect(method as? [String] == DeflickerMethod.allCases.map(\.rawValue))
    }
}
