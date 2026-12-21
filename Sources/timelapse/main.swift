// Turns a folder of JPEGs into a video on Linux. TimelapseKit plans each frame, TimelapseNative renders it,
// and ffmpeg encodes it.
import Dispatch
import Foundation
import TimelapseKit
import TimelapseNative

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

let usage = """
Usage: timelapse <photo folder> [options]

  -p, --project FILE   Project settings: a project file saved by the Mac app, or just its "settings" part.
  -o, --output FILE    Video to write. Defaults to <folder name>.<mp4|mov> in the current folder.
  -s, --size SIZE      WIDTHxHEIGHT or a preset name such as 1080p or "4K UHD". Defaults to the project's size.
  -r, --fps N          Frames per second.
  -c, --codec NAME     h264, hevc10, proRes422HQ or proRes4444. Defaults to the project's codec, or h264.
      --encoder NAME   Any ffmpeg video encoder instead, such as hevc_nvenc or h264_vaapi.
      --preset NAME    x264/x265 speed preset (default veryfast).
      --no-deflicker   Leave the brightness as shot.
      --render-only    Render every frame but skip encoding, to measure render speed.
  -j, --threads N      Render threads (default: all cores, limited by memory).
  -h, --help           Show this help.
"""

struct Options {
    var folder: URL?
    var project: URL?
    var output: URL?
    var size: OutputSize?
    var fps: Int?
    var codec: Codec?
    var encoder: String?
    var preset = "veryfast"
    var deflicker = true
    var threads = 0
    var renderOnly = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("timelapse: \(message)\n".utf8))
    exit(1)
}

func say(_ message: String) { FileHandle.standardError.write(Data((message + "\n").utf8)) }

func parseSize(_ text: String) -> OutputSize? {
    if let preset = OutputSize.all.first(where: { $0.name.lowercased() == text.lowercased() }) { return preset }
    let parts = text.lowercased().split(separator: "x").compactMap { Int($0) }
    guard parts.count == 2, parts[0] >= 16, parts[1] >= 16, parts[0] % 2 == 0, parts[1] % 2 == 0 else { return nil }
    return OutputSize(name: text, width: parts[0], height: parts[1])
}

func parseOptions() -> Options {
    var o = Options()
    var args = CommandLine.arguments.dropFirst()
    func value(_ flag: String) -> String {
        guard let v = args.popFirst() else { fail("\(flag) needs a value") }
        return v
    }
    while let arg = args.popFirst() {
        switch arg {
        case "-h", "--help": print(usage); exit(0)
        case "-p", "--project": o.project = URL(fileURLWithPath: value(arg))
        case "-o", "--output": o.output = URL(fileURLWithPath: value(arg))
        case "-s", "--size":
            let v = value(arg)
            guard let size = parseSize(v) else { fail("unknown size \(v); use WIDTHxHEIGHT with even numbers or a preset name") }
            o.size = size
        case "-r", "--fps":
            guard let n = Int(value(arg)), n > 0, n <= 240 else { fail("--fps needs a number from 1 to 240") }
            o.fps = n
        case "-c", "--codec":
            let v = value(arg)
            guard let c = Codec.allCases.first(where: { $0.rawValue.lowercased() == v.lowercased() }) else {
                fail("unknown codec \(v); use one of \(Codec.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            o.codec = c
        case "--encoder": o.encoder = value(arg)
        case "--preset": o.preset = value(arg)
        case "--no-deflicker": o.deflicker = false
        case "--render-only": o.renderOnly = true
        case "-j", "--threads":
            guard let n = Int(value(arg)), n > 0 else { fail("--threads needs a positive number") }
            o.threads = n
        default:
            if arg.hasPrefix("-") { fail("unknown option \(arg)\n\n\(usage)") }
            guard o.folder == nil else { fail("only one photo folder can be given") }
            o.folder = URL(fileURLWithPath: arg)
        }
    }
    return o
}

/// Reads a whole project or bare settings. Returns the settings and the project's folder, if any.
func loadProject(_ url: URL) -> (ProjectSettings, URL?) {
    guard let data = try? Data(contentsOf: url) else { fail("can't read \(url.path)") }
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { fail("\(url.path) is not a JSON object") }
    // Missing or unknown values keep their defaults, as when the Mac app opens an older project.
    let part = object["settings"].flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? data
    guard let settings = try? JSONDecoder().decode(ProjectSettings.self, from: part) else { fail("\(url.path) is not a project file") }
    let folder = (try? JSONDecoder().decode(Project.self, from: data))?.folder
    return (settings, folder)
}

// MARK: Folder

func captureDate(_ text: String, _ subsec: String) -> Date? {
    let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    guard parts.count >= 6, parts[0] > 0 else { return nil }
    // Only differences matter, so treat the camera's clock as UTC, as the Mac app does.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                  hour: parts[3], minute: parts[4], second: parts[5]))
    let sub = subsec.isEmpty ? nil : Double("0." + subsec.filter(\.isNumber))
    return date?.addingTimeInterval(sub ?? 0)
}

/// JPEGs in capture order, falling back to name order, as the Mac app sorts them.
func scan(_ folder: URL) -> (frames: [SourceFrame], skipped: [String]) {
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
        fail("can't open folder \(folder.path)")
    }
    let urls = all.filter { ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
    var found = [SourceFrame?](repeating: nil, count: urls.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: urls.count) { i in
        var info = tl_photo_info()
        guard let values = try? urls[i].resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
              let size = values.fileSize, let modified = values.contentModificationDate,
              tl_probe(urls[i].path, &info) == 0 else { return }
        let date = withUnsafeBytes(of: info.capture_date) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let sub = withUnsafeBytes(of: info.subsec) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let frame = SourceFrame(url: urls[i], captureDate: captureDate(date, sub), width: Int(info.width), height: Int(info.height),
                                fileSize: size, modified: modified)
        lock.withLock { found[i] = frame }
    }
    let frames = found.compactMap { $0 }
    let useDates = frames.allSatisfy { $0.captureDate != nil }
    let sorted = frames.sorted { a, b in
        if useDates, let x = a.captureDate, let y = b.captureDate, x != y { return x < y }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
    let skipped = zip(urls, found).filter { $0.1 == nil }.map(\.0.lastPathComponent).sorted()
    return (sorted, skipped)
}

// MARK: Encoding

func pixelFormat(_ codec: Codec) -> (tl_pixel_format, String) {
    switch codec {
    case .h264: (TL_YUV420P8, "yuv420p")
    case .hevc10: (TL_YUV420P10, "yuv420p10le")
    case .proRes422HQ: (TL_YUV422P10, "yuv422p10le")
    case .proRes4444: (TL_YUV444P10, "yuv444p10le")
    }
}

func which(_ name: String) -> String? {
    for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin").split(separator: ":") {
        let path = "\(dir)/\(name)"
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    return nil
}

/// ffmpeg arguments for raw planar frames on stdin. The values are already Rec. 709 Y'CbCr, so ffmpeg only encodes.
func ffmpegArguments(_ o: Options, settings: ProjectSettings, pixFmt: String, output: URL) -> [String] {
    let size = settings.output, colour = ["-color_range", "tv", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
    var args = ["-hide_banner", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", pixFmt,
                "-s", "\(size.width)x\(size.height)", "-r", "\(settings.fps)"] + colour + ["-i", "-"]
    let bitRate = String(Int(settings.codec.bitRate(size, fps: settings.fps)))
    if let encoder = o.encoder {
        if encoder.hasSuffix("_vaapi") {
            args = ["-vaapi_device", "/dev/dri/renderD128"] + args
            args += ["-vf", "format=\(pixFmt == "yuv420p" ? "nv12" : "p010"),hwupload"]
        }
        args += ["-c:v", encoder, "-b:v", bitRate]
    } else {
        switch settings.codec {
        case .h264: args += ["-c:v", "libx264", "-preset", o.preset, "-b:v", bitRate]
        // An explicit pool size avoids x265's NUMA probe, which fails in containers and leaves it on one thread.
        case .hevc10: args += ["-c:v", "libx265", "-preset", o.preset, "-b:v", bitRate, "-tag:v", "hvc1", "-x265-params", "log-level=error:pools=\(ProcessInfo.processInfo.activeProcessorCount)"]
        case .proRes422HQ: args += ["-c:v", "prores_ks", "-profile:v", "3", "-vendor", "apl0"]
        case .proRes4444: args += ["-c:v", "prores_ks", "-profile:v", "4", "-vendor", "apl0"]
        }
    }
    return args + colour + ["-movflags", "+faststart", output.path]
}

// MARK: Run

signal(SIGPIPE, SIG_IGN) // a failed ffmpeg shows up as a write error instead of killing us

let options = parseOptions()
var settings = ProjectSettings()
var folder = options.folder
if let file = options.project {
    let (loaded, projectFolder) = loadProject(file)
    settings = loaded
    folder = folder ?? projectFolder
}
guard let folder else { fail("give a photo folder\n\n\(usage)") }
if let size = options.size { settings.output = size }
if let fps = options.fps { settings.fps = fps }
// Without a project, H.264: software HEVC is several times slower.
settings.codec = options.codec ?? (options.project == nil ? .h264 : settings.codec)
if !options.deflicker { settings.deflicker.enabled = false }
guard let ffmpeg = which("ffmpeg") else { fail("ffmpeg was not found on PATH") }

let started = Date()
let (frames, skipped) = scan(folder)
if !skipped.isEmpty { say("Skipping \(skipped.count) unreadable JPEG(s), starting with \(skipped[0]).") }
guard !frames.isEmpty else { fail("no readable JPEGs in \(folder.path)") }
say("Found \(frames.count) photos.")

// Brightness of every photo, for deflicker.
var luminance: [String: Double] = [:]
if settings.deflicker.enabled {
    var values = [Double](repeating: -1, count: frames.count)
    let paths = frames.map { strdup($0.url.path) }
    paths.map { UnsafePointer($0) }.withUnsafeBufferPointer { p in
        tl_measure(p.baseAddress, Int32(frames.count), Int32(options.threads), &values)
    }
    paths.forEach { free($0) }
    for (f, v) in zip(frames, values) where v >= 0 { luminance[f.name] = v }
}
let measured = Date()

let timeline = Timeline(frames: frames, luminance: luminance, settings: settings)
guard !timeline.range.isEmpty else { fail("there are no photos to export") }
let size = settings.output
let shot = Array(timeline.range)

// One decode size for the whole shot, as on the Mac, so a zoom never jumps in sharpness.
let tightest = shot.map { timeline.parameters(at: $0).crop.width }.min() ?? 1
let minWidth = Int((Double(size.width) / Double(tightest)).rounded(.up))
let (format, pixFmt) = pixelFormat(settings.codec)

// As many threads as cores, but each holds a decoded photo and a finished frame, so stay within half the memory.
let largest = shot.map { i -> Int in
    let f = timeline.frames[i], factor = [8, 4, 2].first { f.width / $0 >= minWidth } ?? 1
    return (f.width / factor) * (f.height / factor) * 3 * 2
}.max() ?? 1
let perThread = largest + Int(tl_frame_bytes(Int32(size.width), Int32(size.height), format)) * 2 + size.width * 2 * 3 * 4 * 16
let byMemory = max(1, Int(ProcessInfo.processInfo.physicalMemory / 2) / perThread)
let threads = min(shot.count, options.threads > 0 ? options.threads : min(ProcessInfo.processInfo.activeProcessorCount, byMemory))

let output = options.output ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(folder.lastPathComponent + "." + settings.codec.fileExtension)
let encoder = Process()
encoder.executableURL = URL(fileURLWithPath: ffmpeg)
encoder.arguments = ffmpegArguments(options, settings: settings, pixFmt: pixFmt, output: output)
let pipe = Pipe(), messages = Pipe()
encoder.standardInput = pipe
encoder.standardError = messages
// Pass ffmpeg's messages on, minus x265's NUMA warnings, which containers always trigger and which are harmless.
let noise = ["set_mempolicy", "numa_", "libnuma", "CPU mask"]
let relayed = DispatchSemaphore(value: 0)
let relay = Thread {
    defer { relayed.signal() }
    var text = ""
    while case let chunk = messages.fileHandleForReading.availableData, !chunk.isEmpty {
        text += String(decoding: chunk, as: UTF8.self)
        while let end = text.firstIndex(of: "\n") {
            let line = String(text[..<end])
            text = String(text[text.index(after: end)...])
            if !noise.contains(where: line.contains) { say(line) }
        }
    }
    if !text.isEmpty { say(text) }
}
let sink = options.renderOnly ? open("/dev/null", O_WRONLY) : pipe.fileHandleForWriting.fileDescriptor
if !options.renderOnly {
    relay.start()
    do { try encoder.run() } catch { fail("can't start ffmpeg: \(error)") }
}

say("Rendering \(shot.count) frames at \(size.width)x\(size.height), \(settings.fps) fps, \(settings.codec.name), \(threads) threads...")
let paths = shot.map { strdup(timeline.frames[$0].url.path) } // freed when the process exits
let jobs = zip(shot, paths).map { i, path -> tl_frame in
    let p = timeline.parameters(at: i)
    return tl_frame(path: UnsafePointer(path), exposure_ev: p.exposureEV, temperature: p.temperature, tint: p.tint,
                    crop_x: Double(p.crop.minX), crop_y: Double(p.crop.minY), crop_w: Double(p.crop.width), crop_h: Double(p.crop.height))
}
var renderOptions = tl_render_options(width: Int32(size.width), height: Int32(size.height), format: format,
                                      min_width: Int32(minWidth), threads: Int32(threads))
let interactive = isatty(STDERR_FILENO) != 0
let result = tl_render(jobs, Int32(jobs.count), &renderOptions, sink, interactive ? { done, total in
    FileHandle.standardError.write(Data("\r\(done)/\(total)".utf8))
} : nil)
try? pipe.fileHandleForWriting.close()
if !options.renderOnly { encoder.waitUntilExit(); relayed.wait() }
if interactive { say("") }

if result > 0 { fail("“\(timeline.frames[shot[Int(result) - 1]].name)” can’t be read. Leave it out of the sequence and try again.") }
if result < 0 || (!options.renderOnly && encoder.terminationStatus != 0) { fail("ffmpeg failed (exit \(encoder.terminationStatus)); see its message above") }
let seconds = Date().timeIntervalSince(measured)
let speed = String(format: "%d frames in %.1f s (%.1f fps), plus %.1f s scanning and measuring.",
                   shot.count, seconds, Double(shot.count) / seconds, measured.timeIntervalSince(started))
say(options.renderOnly ? "Rendered \(speed)" : "Wrote \(output.path): \(speed)")
