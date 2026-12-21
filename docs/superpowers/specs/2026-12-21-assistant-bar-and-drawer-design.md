# Assistant: command bar + bottom drawer

Approved by the user on 2026-12-21 from the OpenDesign prototype (concept 4, "Bar + drawer",
project `timelapse-studio-help-chat-placement-da62`).

## Why

The help chat lives in a floating NSPanel beside the window. It hides when the app loses focus, covers
other windows and feels like a pop-up. The user wants the assistant inside the window, and wants to be
able to *tell* it to do things ("remove the flicker", "export for Instagram") so the app is easier to use.

## Goals

- Replace the floating `AskPanel` NSPanel with two in-window surfaces that share one `HelpChat`:
  - **Command bar** (⌘K, and the toolbar "?"): a Spotlight-style field floating at the top of the
    preview. For quick "do this" commands. Shows a one-line answer and one card per change.
  - **Bottom drawer**: a slim "Ask or tell Timelapse Studio…" bar between the preview and the playback
    bar that expands (drag or click, ~40% of the editor height) for questions and follow-ups.
    Tabs: **Ask** and **Getting started n/6**.
- **One conversation.** Messages typed in the bar appear in the drawer too (with a small "From ⌘K" tag).
- **Hand-off.** If a bar reply is longer than one line, is a question back, or the request was a
  question ("how", "why", "what"…), the bar shows "Continued in the drawer ↓", the drawer opens with
  the full answer and takes focus, and the bar closes after ~3 s.
- **Bar collapse.** ~4 s after a reply (timer restarts on interaction; never while a confirm card is
  waiting), or on Esc, the bar shrinks to a pill at the top of the preview:
  "N changes · Undo all · Open in drawer". The pill goes away on its own after ~8 s or when clicked away.
- **The assistant drives the app.** Commands apply immediately as one undo step each, shown as an
  action card ("✓ Turned on Remove flicker  [Undo]"); the changed control gets the existing amber
  highlight for a few seconds.
  - Card **Undo** works for the newest assistant change while nothing else has been edited since
    (check the undo stack). Otherwise it is disabled with the tooltip "Use Edit ▸ Undo (⌘Z)".
  - **Risky actions need one click to confirm**, shown as a confirm card with Confirm / Cancel:
    starting an export, and leaving photos out of the sequence. Nothing happens until Confirm.
- Commands are recognised in code first (`HelpCommand.parse`), like `HelpRouter` does for questions:
  remove/turn off flicker, strength N%, smoothing N frames, method, slow pan on/off, pan easing,
  frame rate, keyframe here / at frame N (±EV), start/end the video at a time or frame (trim),
  output size presets (e.g. "4K", "1080p", "for Instagram" = 1080×1350 if that preset exists, else
  the closest existing preset — do not invent new presets), export (confirm), undo/redo,
  and "leave out the jump frames" after a check (confirm). Anything else goes to the model; in the
  command bar, changes the model proposes via `proposeChange` are applied as cards instead of being
  offered as buttons. In the drawer they stay as buttons (the current behaviour).
- **Getting started tab** replaces the floating Getting started card in the editor (keep the card on
  the start screen, where there is no drawer). Each step row: tap-circle to tick (keep current
  behaviour), title, and one action button: Open… / Play / Fix it / Add it / Show me / Export.
- The section "?" buttons and the jump notice's "Ask about it" open the drawer with the question asked.
- Help menu: "Ask Timelapse Studio…" (⌘?) opens the drawer; new "Command Bar" (⌘K) opens the bar;
  "Timelapse Studio Guide" shows the guide inside the drawer's Ask tab (as the panel did).
- Model unavailable: bar and drawer still work for routed commands/questions; anything needing the
  model shows the existing `availability.message` and a link to the Guide.

## Non-goals

- No new settings, presets or processing features. Only what `AssistantTools` can already do.
- No cloud model. The help assistant uses only the on-device Apple Foundation Model.
- The MCP server and its tools stay as they are.

## Anti-goals

- No pop-up windows, sheets or modal alerts from the assistant. Nothing steals focus except the
  hand-off moving the cursor into the drawer field.
- No change without a visible card and an undo path. No export or leave-out without Confirm.
- No tool names or internal wording in answers (keep `HelpAnswerCleaner`).

## Constraints

- macOS 15 deployment target; FoundationModels behind `#if canImport` + `#available(macOS 26, *)`.
- Matches the app's dark theme and `Color.amber`; Previous/Next etc. unchanged.
- Tests must not open windows or launch the app (`scripts/test.sh`). Logic (parsing, hand-off
  decision, undo-eligibility, collapse timing as pure functions) gets unit tests.
- Keep files small and the existing Help/ layout. Remove `AskPanel`'s NSPanel code once replaced.
- Update `docs/HELP.md` (then `scripts/make-help-guide.sh`), `docs/ARCHITECTURE.md` and README
  mentions of the floating panel.

## Approaches considered

1. Docked tab beside the inspector — hides adjustments while chatting.
2. Command bar only — fast but easy to miss, and covers the photo for long answers.
3. Bottom drawer only — always visible, but far from the inspector and slow for quick commands.
4. **Bar + drawer (chosen)** — bar for quick commands, drawer for questions and follow-ups, one
   shared conversation. Cost: two places to look, softened by the hand-off.

## Left to the builder

Exact sizes, animations, drawer drag handle, where the parser lives, how cards are modelled in
`ChatMessage`, and the time-string parsing for trims ("0:05", "5 seconds", "frame 40").
