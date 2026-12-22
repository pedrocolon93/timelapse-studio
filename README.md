# Timelapse Studio

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/pedrocolon93)

A native Mac app that turns a folder of photos exported from Lightroom into a timelapse video. It removes flicker, ramps exposure between keyframes, and adds a slow pan or zoom.

![Deflicker off and on](docs/media/deflicker-before-after.gif)

Requires macOS 15 or later. Building requires Xcode.

## Build and run

```sh
scripts/build-app.sh
open "build/Timelapse Studio.app"
```

Drag the app to Applications to keep it. The build is signed for your own Mac only; set `SIGN_IDENTITY` to use a certificate.

For the Mac App Store build (sandboxed, with the tip jar), run `scripts/xcode.sh --open` and see [Releasing on the Mac App Store](docs/APP_STORE.md).

## Use

1. Export your edited photos from Lightroom to a folder (JPEG, TIFF, HEIC or PNG).
2. Drop the folder on the window. The app orders the photos by capture time and points out missing, duplicate and damaged ones.
3. Adjust **Deflicker**, add **Exposure Ramp** keyframes, and turn on **Slow pan** if you want movement.
4. Export as HEVC 10-bit, H.264, ProRes 422 HQ or ProRes 4444, at up to 8K.

Your photos are never changed. If you export them again from Lightroom, the app notices when you switch back to it.

A Getting started checklist shows where each step is done and ticks steps off as you do them. Press ⌘K to tell the app what to do in plain words, like "remove the flicker" or "export for Instagram": each change shows up as a card you can undo, and exports wait for your OK. Questions go to the drawer under the preview (⌘?). Commands work everywhere; free questions use Apple's on-device model on macOS 26 or later, and the [guide](docs/HELP.md) otherwise.

| Key | Action |
| --- | --- |
| Space | Play or pause |
| ← → | Move one frame (with Shift, ten) |
| K | Add a keyframe |
| ↑ ↓ | Previous or next keyframe |
| I, O | Start or end the video here |
| B | Compare before and after |
| Delete | Remove the selected keyframe |
| ⌘E | Export |

## Use it from an AI assistant

Claude and other assistants that support MCP can open folders, look for flicker and colour jumps, look at frames, change settings and export. You see every change in the app, and ⌘Z undoes it.

Open **Timelapse Studio → Settings** and copy the command for Claude Code, or the configuration for the Claude desktop app. The app opens by itself when the assistant needs it. If you move the app, connect it again.

Assistants can't change your photos, delete projects or replace an existing video. Only programs running under your own account on this Mac can connect, and you can turn it off in Settings.

## Speed

Measured on an M5 Pro with generated photos, with `timelapse-bench`:

| Photos | Video | Frames per second |
| --- | --- | --- |
| 24 MP JPEG | 4K HEVC 10-bit | 67 |
| 24 MP JPEG, 13 MB each, 4:4:4 | 4K HEVC 10-bit | 41 |
| 24 MP JPEG | 4K ProRes 422 HQ | 83 |
| 45 MP 16-bit TIFF | 4K ProRes 422 HQ | 29 the first time, 42 once the files are in memory |

Reading the photos is the slow part, so larger files take longer. High-quality Lightroom JPEGs are closer to the second row.

## Development

`scripts/test.sh` runs the tests. The code is split so the maths runs anywhere:

- `Sources/TimelapseKit` holds settings, the timeline, deflicker, ramps and pans, in plain Swift. It builds on Linux too.
- `Sources/TimelapseCore` scans, measures, renders and exports on the Mac.
- `Sources/timelapse` and `Sources/TimelapseNative` are a command-line exporter for Linux, in Swift and C++.
- `Sources/TimelapseStudio` is the app. `Sources/TimelapseControl` and `Sources/timelapse-mcp` let assistants control it.

More detail:

- [Architecture](docs/ARCHITECTURE.md): how a frame is made, and how to add a deflicker method or another correction.
- [Deflicker](docs/DEFLICKER.md): how it works, and results on a real sequence.
- [Linux](docs/LINUX.md): building and running the command-line exporter.
- [Guide](docs/HELP.md): the user guide the assistant reads. After editing it, run `scripts/make-help-guide.sh`.
- [Mac App Store](docs/APP_STORE.md): the Xcode project, the App Sandbox, the tip jar and release steps.

Found a bug? Use **Help › Report a Bug…** in the app, or [open an issue](https://github.com/pedrocolon93/timelapse-studio/issues/new/choose).

If you enjoy it, you can [buy Pedro a coffee](https://buymeacoffee.com/pedrocolon93).

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md). You may use, change and share it for any noncommercial purpose. Selling it or using it in a commercial product needs permission. See [CONTRIBUTING.md](CONTRIBUTING.md) before sending changes.
