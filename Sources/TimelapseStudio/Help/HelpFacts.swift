import Foundation
import TimelapseCore

/// Short plain-text facts for the help model, built from the assistant tools' reports.
/// The on-device model has a small context, so these stay brief. Nothing here changes the project.
@MainActor enum HelpFacts {
    /// getProjectStatus: the open project, its settings and problems.
    static func projectStatus(_ tools: AssistantTools) -> String { status(tools.status()) }

    /// checkSequence: brightness and colour jumps. Waits for brightness to be measured.
    static func sequenceCheck(_ tools: AssistantTools) async -> String {
        do {
            let report = try await tools.check(), t = tools.model.timeline
            return check(report) { HelpState.clock($0 - 1, t) }
        } catch { return error.localizedDescription }
    }

    /// showMe: highlights a control in the app.
    static func showMe(_ name: String, tutorial: Tutorial? = nil) -> String {
        guard let target = TutorialTarget(name: name) else {
            return "There is no control called “\(name)”. Choose one of: \(TutorialTarget.allCases.map(\.rawValue).joined(separator: ", "))."
        }
        (tutorial ?? .shared).highlight(target)
        return "The \(target.title) control is now highlighted for the user. It is \(target.place)."
    }

    // MARK: Summaries

    static func status(_ s: [String: Any]) -> String {
        guard let p = s["project"] as? [String: Any] else { return "No project is open. The user should drop a folder of exported photos on the window." }
        let set = s["settings"] as? [String: Any] ?? [:]
        var lines = ["Project “\(p["name"] as? String ?? "")”: \(int(p["frames"])) photos of \(p["photo_size"] as? String ?? "?")."]
        lines.append("Video: frames \(int(set["first_frame"])) to \(int(set["last_frame"])), \(int(s["video_seconds"])) seconds at \(int(set["fps"])) fps, \(set["size"] as? String ?? "") \(set["codec"] as? String ?? "").")
        if let m = s["measuring_brightness"] as? [String: Any] { lines.append("Still measuring brightness: \(int(m["done"])) of \(int(m["total"])) photos.") }

        let d = set["deflicker"] as? [String: Any] ?? [:]
        let method = (d["method"] as? String).flatMap(DeflickerMethod.init)?.name ?? "Trend line"
        lines.append(d["enabled"] as? Bool == true
            ? "Deflicker: on, \(method), strength \(Int((num(d["strength"]) * 100).rounded()))%, smoothing \(int(d["window"])) frames."
            : "Deflicker: off.")

        let keys = s["keyframes"] as? [[String: Any]] ?? []
        if keys.isEmpty { lines.append("Exposure keyframes: none.") } else {
            let shown = keys.prefix(6).map { k in "frame \(int(k["frame"])) at \(String(format: "%+.2f", num(k["exposure"]))) EV, \(int(k["temperature"])) K" }
            lines.append("Exposure keyframes: \(keys.count) (\(shown.joined(separator: "; "))\(keys.count > 6 ? "; …" : "")).")
        }
        let pan = set["pan"] as? [String: Any] ?? [:]
        lines.append("Slow pan: \(pan["enabled"] as? Bool == true ? "on" : "off").")
        let out = count(set["left_out"])
        if out > 0 { lines.append("Left out of the video: \(out) photos.") }
        lines.append("Folder problems: \(problems(s["folder_problems"])).")
        if let w = s["warnings"] as? [String], !w.isEmpty { lines.append("Warnings: " + w.joined(separator: " ")) }
        if let e = s["export"] as? [String: Any] {
            switch e["state"] as? String {
            case "running": lines.append("Exporting: \(int(e["done"])) of \(int(e["total"])) frames done.")
            case "done": lines.append("Last export finished: \((e["file"] as? String).map { ($0 as NSString).lastPathComponent } ?? "").")
            case "failed": lines.append("Last export failed: \(e["reason"] as? String ?? "").")
            default: break
            }
        }
        return lines.joined(separator: "\n")
    }

    /// `clock` turns a frame number into a time in the video, like 0:26.
    static func check(_ c: [String: Any], clock: ((Int) -> String)? = nil) -> String {
        func jumps(_ key: String) -> (count: Int, text: String) {
            let r = c[key] as? [String: Any] ?? [:], n = int(r["count"])
            let biggest = (r["biggest"] as? [[String: Any]] ?? []).prefix(4).map { j in
                let f = int(j["frame"])
                return "frame \(f)\(clock.map { " at \($0(f))" } ?? "") (\(String(format: "%+.2f", num(j["ev"]))) EV)"
            }
            return (n, n == 0 ? "none" : "\(n), biggest at \(biggest.joined(separator: ", "))")
        }
        let before = jumps("brightness_jumps_in_photos"), after = jumps("brightness_jumps_after_corrections"), colour = jumps("colour_jumps")
        var lines = ["Checked \(int(c["frames"])) frames.",
                     "Brightness jumps in the photos: \(before.text).",
                     "Brightness jumps left after the app's corrections: \(after.text).",
                     "Colour jumps: \(colour.text).",
                     "Folder problems: \(problems(c["folder_problems"]))."]
        if after.count > 0 { lines.append("Meaning: some flicker is left; raising Deflicker strength to 100% or adding keyframes around those frames helps.") }
        if colour.count > 0 { lines.append("Meaning: deflicker can't fix colour jumps; they usually come from Auto white balance in the camera or Lightroom.") }
        if before.count > 0 && after.count == 0 { lines.append("Meaning: the app's corrections already smooth out the brightness jumps.") }
        return lines.joined(separator: "\n")
    }

    /// Missing shots, duplicates, odd sizes and unreadable photos, in words.
    private static func problems(_ value: Any?) -> String {
        let f = value as? [String: Any] ?? [:]
        var parts: [String] = []
        let gaps = (f["missing_shots"] as? [String: Any]).map { ($0["list"] ?? $0["first"]) as? [[String: Any]] ?? [] } ?? []
        let missing = gaps.reduce(0) { $0 + int($1["missing"]) }
        if missing > 0 { parts.append("\(missing) missing shots (after \(gaps.prefix(3).compactMap { $0["after"] as? String }.joined(separator: ", ")))") }
        if count(f["duplicates"]) > 0 { parts.append("\(count(f["duplicates"])) duplicates") }
        if count(f["different_size"]) > 0 { parts.append("\(count(f["different_size"])) photos of a different size") }
        if count(f["unreadable"]) > 0 { parts.append("\(count(f["unreadable"])) unreadable photos") }
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }

    private static func count(_ v: Any?) -> Int { int((v as? [String: Any])?["count"]) }
    private static func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    private static func int(_ v: Any?) -> Int { Int(num(v).rounded()) }
}
