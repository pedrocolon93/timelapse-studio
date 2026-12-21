# Architecture

Timelapse Studio is a Swift package with three layers. The maths is in plain Swift, separate from the parts that decode, draw and encode, so it can run anywhere.

```
TimelapseKit      plain Swift: settings, timeline, deflicker, ramp, pan, jump checks   (macOS and Linux)
   │
TimelapseCore     Mac back end: scan, measure, render with Core Image, encode with AVFoundation
   │
TimelapseStudio   SwiftUI app          TimelapseControl + timelapse-mcp   AI assistant access (MCP)
```

## How a frame is made

1. **Scan.** `FolderScanner` reads only file headers and puts the photos in capture order. It also finds gaps, duplicates and damaged files.
2. **Measure.** `Analyzer` records each photo's mean brightness and saves a small playback copy. Both are cached per file.
3. **Plan.** `Timeline` combines the photos, their brightness and the `ProjectSettings` into one `FrameParameters` per output frame: exposure, white balance and crop. The preview and the export both read it, so they always match.
4. **Render.** `FrameRenderer` crops, scales and grades in linear light on the GPU.
5. **Encode.** `Exporter` decodes several photos at once and passes them to the hardware encoder in order.

Only steps 1, 2, 4 and 5 depend on Apple frameworks. A back end for another platform has to do those four steps and can reuse `Timeline` as it is.

## Adding a deflicker method

1. In `Sources/TimelapseKit/Deflicker.swift`, write a type that conforms to `DeflickerCurve`. It gets each frame's log2 brightness and returns the smooth curve they should follow.
2. Add a case to `DeflickerMethod` and return your type from `curve`. Give it a `name` for the app.
3. Add tests in `Tests/TimelapseKitTests`. The tests that run over `DeflickerMethod.allCases` pick up the new case automatically.

The app's method menu and the assistant tools also list every case, so nothing else needs to change. Projects store the method's raw value. Projects with an unknown value fall back to the default, so don't rename existing cases.

## Adding other corrections

Per-frame corrections belong in `FrameParameters`. Work them out in `Timeline.parameters(at:)` and apply them in `FrameRenderer.graded`. Add a field to `ProjectSettings` for the user's choices. Its decoder keeps old projects opening, so new fields need a default.

## Assistant access

`timelapse-mcp` is a small helper that assistants start. It speaks MCP on stdin and stdout, and passes each tool call to the running app over a Unix socket that only the same user can open. In the sandboxed App Store build the socket is in the App Group folder the two share. The tool list is in `Sources/TimelapseControl/Tool.swift`, and the app carries the calls out in `Sources/TimelapseStudio/AssistantTools.swift`.

## Getting started and help

`Sources/TimelapseStudio/Help` holds the checklist and the built-in assistant. Controls register with `.tutorialTarget(_:)`, and `Tutorial.highlight(_:)` rings one and shows a tip beside it. `TutorialProgress` ticks steps off from the app's state.

The assistant lives inside the window, in two places that share one `HelpChat`: the ⌘K `CommandBar` at the top of the preview, and the `AssistantDrawer` between the preview and the playback bar (tabs Ask and Getting started). `HelpUI` holds which is open, the hand-off from bar to drawer and the bar's collapse timer; `BarRules` has the pure rules for both. Each request is tried in order: `HelpCommand.parse` recognises commands ("remove the flicker", "strength 90%", "start at 0:05", "make it 1080p", "export for Instagram", "undo"…) and `HelpChat+Commands` carries them out through `AssistantTools`, one undo step each, shown as an `ActionCard`. A card's Undo works while `AppModel.revision` still matches, so only for the newest change; exporting and leaving photos out first show a `ConfirmCard`. Next, `HelpRouter` recognises common questions (check, fix flicker, where is, start, export, shortcuts) and `HelpRoutes` works them out in code; the model only words the facts. Anything else goes to Apple's Foundation Models (macOS 26 or later) with read-only tools built on `AssistantTools`, `showMe`, `searchHelp`, `readScreen` (the app's own accessibility tree, merged with the registered controls and `HelpState`) and `proposeChange`. In the drawer a proposal is a button; for a request typed in the bar it is made straight away as a card. The guide is `docs/HELP.md`, copied into the app by `scripts/make-help-guide.sh`. `HelpState` gives each question the current frame, selected keyframe and open sections, and picks the suggestions.

## Tests

`scripts/test.sh` runs everything on a Mac. On Linux, `swift test` runs the TimelapseKit tests (it needs `libturbojpeg0-dev`); `docs/LINUX.md` has the rest.
