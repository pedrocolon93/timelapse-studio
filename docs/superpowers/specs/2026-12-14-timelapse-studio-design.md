# Timelapse Studio — Design

Date: 2026-12-14
Status: Approved 2026-12-14

## Intent and why

A native macOS app that turns a folder of Lightroom-exported photos into a finished
timelapse video. The user currently edits in Lightroom, exports the photos, and then
has to bounce between LRTimelapse, Timelapse+ STUDIO (a Lightroom plugin) and TLDF /
TLDFLite (a standalone deflicker app) to finish the sequence. Those tools feel clunky,
split the workflow across several apps, and **exporting the video is slow**.

Success: drop in a folder → deflicker, exposure ramp, slow pan → export a 4K+ video,
all in one window, with export limited by disk/encoder speed rather than the app.

## Goals

1. **Import** a folder of JPEG / 16-bit TIFF (also HEIC/PNG) photos exported from
   Lightroom. Sort by capture time (EXIF) with filename fallback. Report count,
   resolution, gaps and duplicates.
2. **Deflicker**: measure per-frame luminance, compute a smoothed target curve
   (rolling window, adjustable strength), apply a per-frame exposure correction.
   Visualize original vs. corrected luminance on the timeline.
3. **Exposure ramp**: user places keyframes on the timeline with Exposure (EV),
   white balance (temperature/tint); values interpolate between keyframes
   (linear / ease / smooth spline). Layered on top of deflicker.
4. **Slow pan / zoom**: start and end crop rectangles (aspect-locked to the output),
   eased interpolation between them. Rendered from full-resolution source so 6K/8K
   photos pan inside a 4K frame without upscaling.
5. **Real-time preview** from cached proxies (~1–2K long edge), with before/after.
6. **Fast export** to ProRes 422 HQ / 4444, HEVC (8/10-bit), H.264 at common
   resolutions (1080p–8K) and fps (24/25/30/60), with live frames/sec and ETA.
7. **Projects** saved as a small document (source folder reference + settings +
   keyframes + cached analysis), reopened from a recents list.

## Non-goals (v1)

- RAW decoding and full photo development (Lightroom stays the editor).
- Round-tripping XMP to Lightroom (LRTimelapse-style keyframing of LR settings).
- Windows/Linux.
- Audio, titles, multi-clip editing.
- Motion-control / camera tethering.

## Anti-goals

- A cluttered, modal-heavy UI like the tools it replaces.
- Writing intermediate image sequences to disk during export.
- An export that is slow because of the app (CPU-side image work, extra copies,
  serial decode→process→encode).

## Constraints

- macOS on Apple Silicon (primary target macOS 15+); Swift + SwiftUI (AppKit where
  needed), Metal / Core Image for processing, AVFoundation + VideoToolbox for encoding.
- Sequences of 300–3,000+ frames at 24–60 MP; memory must stay bounded
  (streaming, not loading all frames).

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | Native Swift app: SwiftUI + Metal/Core Image + AVFoundation/VideoToolbox | Fastest path: GPU processing and hardware encode share IOSurface-backed CVPixelBuffers (no copies). Mac-only. |
| B | Tauri/web UI + Rust core + FFmpeg | Cross-platform but extra frame copies between processing and encoder; more moving parts. |
| C | CLI + FFmpeg | Fast to build, but no timeline/preview — repeats the "clunky" problem. |

The user picked **A**: they are on a Mac and speed is the core requirement.

## Design (decided)

### Screens (prototype in OpenDesign project "Timelapse Studio – macOS app")

1. **Import** — drop zone for a folder, recent projects, scan summary
   (frames, resolution, gaps/duplicates) → "Open in Editor".
2. **Editor** — center preview with playback bar and before/after; crop "Start"/"End"
   rectangles with a path overlay for the pan; bottom timeline with filmstrip,
   luminance lane (original vs. deflickered) and keyframe lane; right inspector with
   Deflicker / Exposure Ramp / Pan & Zoom sections; toolbar with Export.
3. **Export** — sheet with codec preset, resolution, fps, destination, size
   estimate; progress showing frames, fps and ETA; completion with Reveal/Play.

### Processing pipeline

- **Analysis pass** (on import / on demand): decode a downsampled version of each
  frame via ImageIO thumbnail API (fast, embedded or subsampled decode), compute mean
  luminance (and optionally per-region) on GPU, store in project cache. Also generate
  proxies for the preview cache.
- **Per-frame parameters** = deflicker correction (EV) + keyframe-interpolated
  exposure/WB + interpolated crop rect. Pure function of frame index → easy to test.
- **Render**: Core Image graph (exposure, temperature/tint, crop+scale with
  Lanczos) rendered by a Metal-backed CIContext straight into a CVPixelBuffer from
  the AVAssetWriter adaptor's pool (IOSurface, no CPU copy).
- **Export pipeline**: bounded concurrent stages — N parallel decoders (ImageIO,
  full-res) → GPU render → in-order hand-off to AVAssetWriter (VideoToolbox
  hardware encoder / Media Engine for ProRes and HEVC). Back-pressure keeps memory
  bounded.
- **Preview**: same parameter function applied to proxies, so preview and export
  match.

### Calls made during design (user may override)

- **Color**: working space is linear extended sRGB, half-float in Core Image. Input
  color profiles (sRGB, Adobe RGB, ProPhoto) are honored on decode. Output is SDR
  Rec.709, tagged correctly. ProRes and HEVC 10-bit render into 10/16-bit
  buffers; H.264 renders into 8-bit. HDR (HLG/PQ) is out of scope for v1.
- **Distribution**: a directly downloaded, signed and notarized app, not the Mac
  App Store. The app is still sandbox-friendly (folder access through
  security-scoped bookmarks), so moving to the App Store later stays possible.
- **Frame model**: one photo becomes one output frame. In/out trim is supported.
  Duplicates are flagged and can be excluded. Gaps are reported only, not filled.
  Keyframes are anchored to source photos, not to output indices.
- **Output shapes**: presets for 16:9 (1080p, 4K UHD, 5K, 6K, 8K), DCI 4K, 9:16,
  4:5 and 1:1. Upscaling is allowed but warned about in the inspector when the pan
  crop drops below output resolution.
- **Performance bar**: on an M-series Pro Mac, 24 MP JPEG → 4K HEVC at ≥ 60 fps, and
  45 MP 16-bit TIFF → 4K ProRes 422 HQ at ≥ 25 fps. A benchmark target measures this.
- **Re-export from Lightroom** (user did not answer; assumed yes): analysis and
  proxies are cached per file, keyed by path + size + modification time. The folder is
  rescanned when a project opens and whenever the app regains focus; only changed
  photos are analyzed again.
- **Prototype**: saved at `docs/design/prototype.html`. The OpenDesign prototype sets layout and interaction. It is not a
  pixel-exact spec; native macOS controls take precedence.

## Left to the builder

- Exact deflicker algorithm details (window type, outlier rejection, region weighting).
- Proxy size and cache location/format.
- Project file format (JSON package suggested).
- Interpolation math for "smooth" (e.g. Catmull-Rom / monotone cubic).
- Concurrency tuning for decode workers.
