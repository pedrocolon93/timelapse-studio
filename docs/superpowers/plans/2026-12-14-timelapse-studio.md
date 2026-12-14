# Timelapse Studio Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native Mac app that turns a folder of Lightroom exports into a deflickered, exposure-ramped, slowly panning video, with fast export.

**Architecture:** A Swift package with three targets. `TimelapseCore` holds everything without UI: scanning, analysis, the per-frame parameter math, rendering, export. `TimelapseStudio` is the SwiftUI app. `timelapse-bench` is a command-line tool that makes test sequences and times exports. Preview and export call the same parameter function and the same renderer, so they match.

**Tech Stack:** Swift 6.4 (language mode 5), SwiftUI, Core Image on Metal, ImageIO, AVFoundation/VideoToolbox, Swift Testing. No third-party packages.

**Spec:** `docs/superpowers/specs/2026-12-14-timelapse-studio-design.md`. Screens: `docs/design/prototype.html`.

## Global Constraints

- macOS 15+, Apple Silicon.
- Xcode is installed but not selected: run everything with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. `scripts/*.sh` set this.
- Working space linear extended sRGB, half-float. Output SDR Rec.709, tagged.
- Export writes no intermediate images and keeps memory bounded.
- One photo is one output frame. Keyframes are anchored to source photos (by file name).
- Dark UI, amber accent `#FF9F0A` only for selection, keyframes, the corrected curve, playhead and Export.

## Review Focus

1. Photos still being written by Lightroom, or corrupt: reported by name and left out, never a crash or a stuck scan. (Tasks 1, 3)
2. Photos re-exported mid-project: analysis refreshes only those, keyframes stay on their photos. (Tasks 2, 3)
3. A very short sequence (1–3 frames) or no keyframes: all math returns finite, neutral values. (Task 2)
4. Export cancelled or failing part-way: no partial file left behind, and an existing file is not destroyed. (Task 5)
5. Portrait or EXIF-rotated photos, and an output shape unlike the photo: never stretched; crop stays inside the photo. (Tasks 2, 4)

---

### Task 1: Package and folder scan

**Files:** Create `Package.swift`, `.gitignore`, `scripts/test.sh`, `Sources/TimelapseCore/{SourceFrame,FolderScanner}.swift`; test `Tests/TimelapseCoreTests/{Fixtures,FolderScannerTests}.swift`

**Produces:**
- `struct SourceFrame: Codable, Hashable, Identifiable { url; name; captureDate: Date?; width, height: Int (after orientation); fileSize: Int; modified: Date; cacheKey: String }`
- `struct ScanResult { frames: [SourceFrame]; gaps: [Gap]; duplicates: [String]; mismatched: [String]; unreadable: [String]; interval: TimeInterval? }`, `struct Gap { afterFrame: String; missing: Int }`
- `enum FolderScanner { static func scan(_ folder: URL, progress: ((Int, Int) -> Void)?) throws -> ScanResult }`

- [ ] Tests: EXIF order beats name order; files in the same second (bursts, no sub-second data) keep natural name order (`IMG_9` before `IMG_10`); missing EXIF on any file falls back to natural name order for all; a gap is reported where the time step exceeds 1.5× the median interval, with the missing count; byte-identical neighbours are duplicates; truncated and zero-byte files land in `unreadable`; hidden files, subfolders and non-images are ignored; an EXIF-rotated photo reports swapped width/height.
- [ ] Run, see them fail; implement with concurrent `CGImageSource` header reads; run, see them pass; commit.

### Task 2: Project model and per-frame math

**Files:** Create `Sources/TimelapseCore/{Project,Deflicker,Ramp,Pan,OutputFormat,Timeline}.swift`; tests one file each.

**Produces:**
- `struct ProjectSettings: Codable, Equatable { deflicker: DeflickerSettings(enabled, strength 0...1 = 0.8, window = 25); keyframes: [Keyframe]; pan: PanSettings(enabled, start, end: CropRect, easing); output: OutputSize; codec: Codec; fps: Int; excluded: Set<String>; trimIn, trimOut: String? }`
- `struct Keyframe { id: UUID; frame: String; exposure: Double; temperature: Double = 6500; tint: Double = 0; curve: .linear|.ease|.smooth }`
- `struct CropRect { x, y, width: Double }` as top-left fractions of the photo; height always follows from the output shape.
- `enum Deflicker { static func corrections(luminance: [Double], settings:) -> [Double] }` in EV
- `struct FrameParameters { exposureEV, temperature, tint: Double; crop: CGRect }` (crop: normalized, top-left origin)
- `struct Timeline { init(frames:luminance:settings:); frames; range: ClosedRange<Int>; func parameters(at: Int) -> FrameParameters; corrected: [Double] }`

Algorithms:
- Deflicker works on log2 of linear luminance. Target is a tricube-weighted local linear fit over the window with one bisquare pass to ignore lone flashes. The linear fit keeps sunsets and sequence ends unbiased. Correction = strength × (target − measured).
- Ramp: monotone cubic for `.smooth`, so values never overshoot the keyframes; held flat outside the first and last keyframe.
- Zoom: crop width interpolates geometrically, and the centre follows the width's progress, so motion is a straight line at constant perceived speed.

- [ ] Tests: ±0.2 EV noise on a 6 EV sunset drops by >80% at full strength while the trend moves <0.02 EV including at both ends; a lone flash is pulled to its neighbours and they move <0.05 EV; strength 0 and 1–3 frame inputs are neutral or finite; zero luminance stays finite; smooth ramp never overshoots; crop always inside the photo for every output shape and both orientations, with pixel aspect equal to the output's; pan covers exactly the trimmed range; excluding a photo keeps keyframes on their photos; settings survive JSON and tolerate missing keys.
- [ ] Fail, implement, pass, commit.

### Task 3: Analysis and proxy cache

**Files:** Create `Sources/TimelapseCore/{ImageLoader,Analyzer,ProjectStore}.swift`; tests.

**Produces:**
- `enum ImageLoader { static func full(_ frame, minWidth: Int) throws -> CIImage; static func proxy(url:) -> CIImage? }`. `full` decodes on the calling thread, upright, at a reduced 1/2, 1/4 or 1/8 size only when that still has at least `minWidth` pixels.
- `final class Analyzer { init(cacheDirectory:); func analyze(_ frames:, progress:, isCancelled:) -> (luminance: [String: Double], failed: [String]); func proxyURL(for:) -> URL; func cachedLuminance(for:) -> Double? }`
- `struct Project: Codable, Identifiable { id; name; folder: URL; bookmark: Data?; settings; frameCount; width; height; modified; coverName }`, `final class ProjectStore { init(directory:); all(); save(_); delete(_) }` with atomic writes.

- [ ] Tests: a photo doubled in linear light measures +1 EV (±0.02); a second run decodes nothing; changing one file re-analyzes one; a corrupt photo is listed in `failed` and the rest succeed; 16-bit ProPhoto TIFF and sRGB JPEG of the same scene measure within 0.05 EV; store round-trips and skips unreadable project files.
- [ ] Fail, implement, pass, commit.

### Task 4: Renderer

**Files:** Create `Sources/TimelapseCore/FrameRenderer.swift`; tests.

**Produces:** `final class FrameRenderer { let context: CIContext; func graded(_ image: CIImage, _ p: FrameParameters) -> CIImage; func output(_ image: CIImage, _ p: FrameParameters, size: CGSize) -> CIImage; func render(_ image: CIImage, to: CVPixelBuffer) throws }`

- [ ] Tests: +1 EV doubles linear values; neutral settings change nothing; 4800 K is bluer and 9000 K warmer than 6500 K; +tint is more magenta; crop picks the right corner (y down); a 0.25-pixel pan moves an edge by 0.25 ± 0.05 px, so slow pans do not judder; no transparent or black border at the photo's edges.
- [ ] Fail, implement, pass, commit.

### Task 5: Export and benchmark

**Files:** Create `Sources/TimelapseCore/Exporter.swift`, `Sources/timelapse-bench/main.swift`; tests.

**Produces:** `final class Exporter { init(timeline:, settings:, destination: URL); func run(progress: (ExportProgress) -> Void) throws; func cancel() }`, `struct ExportProgress { completed, total: Int; fps: Double; remaining: TimeInterval }`, `static func estimatedBytes(settings:frameCount:) -> Int`

Approach: worker threads decode and render into pool buffers; one writer takes them in order. In-flight count is limited by cores and by a memory budget. The file is written beside the destination under a temporary name and swapped in at the end. ProRes goes to `.mov`, HEVC and H.264 to `.mp4`. H.264 is limited to 4096 px wide or tall.

- [ ] Tests: for each codec, the movie has the exact frame count, size, fps, codec and Rec.709 tags; frames are in order; an exported frame matches the renderer's colour within 2/255; cancel and a missing photo each leave no new file and keep a pre-existing one intact; the error names the photo.
- [ ] Fail, implement, pass.
- [ ] Benchmark `timelapse-bench` against the spec: 24 MP JPEG → 4K HEVC ≥ 60 fps; 45 MP 16-bit TIFF → 4K ProRes 422 HQ ≥ 25 fps. Profile and fix if short. Record the results in the README. Commit.

### Task 6: App shell, start screen, editor

**Files:** Create `Sources/TimelapseStudio/{TimelapseStudioApp,AppModel,ProxyCache,Theme,RootView,SidebarView,StartView,EditorView,MetalPreview,CropOverlay,PlaybackBar,TimelineView,InspectorView}.swift`, `scripts/build-app.sh`, `Resources/Info.plist`; test `Tests/TimelapseStudioTests/AppModelTests.swift`

**Produces:** `@MainActor @Observable final class AppModel` with `openFolder(_:)`, `open(_ project:)`, `edit(_ coalescing: String?, _ change: (inout ProjectSettings) -> Void)`, `undo()`, `redo()`, `addKeyframe()`, `rescan()`, `playhead`, `isPlaying`.

- [ ] Tests: undo/redo restores settings; one slider drag is one undo step; adding a keyframe on a photo that has one selects it; rescan after a changed file re-analyzes only it.
- [ ] Build the screens to the prototype: folder drop and scan summary; recents; preview with Before/After and Full frame/Output; draggable crops; filmstrip, luminance and keyframe lanes; trim handles; inspector; shortcuts Space, arrows, K, I, O, ⌘Z, ⇧⌘Z, ⌘E.
- [ ] Launch the app on a generated sequence and check each interaction on screen. Commit.

### Task 7: Export sheet and finish

**Files:** Create `Sources/TimelapseStudio/ExportSheet.swift`, `README.md`.

- [ ] Sheet per prototype: format, size, fps, destination, live size estimate, low-disk warning; progress with frames, fps and time left; Cancel; Reveal in Finder and Play when done. The Mac stays awake during export.
- [ ] Run an export from the app and check the file with `ffprobe`. Whole-branch review, fix findings, commit.
