# Deflicker

![Deflicker off and on](media/deflicker-before-after.gif)

## How it works

The app measures each photo's average brightness and works in log2, so 1 unit is 1 EV. A method draws a smooth curve through those values, and each frame gets an exposure correction that moves it toward the curve: `(curve − measured) × strength`, capped at ±4 EV.

**Strength** is how far each frame moves: 1 lands on the curve, 0.8 keeps a fifth of the flicker. **Window** is how many frames the curve looks across: wider is smoother but follows fast changes less closely.

Methods (`Sources/TimelapseKit/Deflicker.swift`):

- **Trend line** (default) fits a weighted straight line around each frame, then fits again ignoring frames far from the first fit, such as a passing car's headlights.
- **Median** takes the middle value of the frames around each one.

![Measured brightness and the deflickered curve](media/deflicker-brightness.png)

## Results on a real sequence

323 JPEGs of a New York sunset. The light falls about 3.5 EV, and the second half flickers by up to ±0.4 EV between frames.

- **Jitter** is the frame-to-frame unevenness left after correction, in EV (RMS second difference ÷ √6, so random flicker of N EV reads as about N, and a smooth fade reads near 0).
- **Visible jumps** is how many frames `SequenceCheck.brightnessJumps` still flags, meaning a step of more than 0.06 EV against the steps around it.
- **Trend error** comes from a made-up sunset with known flicker: the RMS distance in EV between the corrected frames and the true curve. It shows how much a method bends the real fade.

| Method | Strength | Window | Jitter EV | Visible jumps | Trend error EV |
|---|---|---|---|---|---|
| off | – | – | 0.101 | 125 | – |
| trend line | 0.8 | 15 | 0.020 | 29 | 0.037 |
| trend line | 0.8 | 25 | 0.020 | 28 | 0.031 |
| trend line | 1.0 | 9 | 0.006 | 9 | 0.048 |
| trend line | 1.0 | 15 | 0.003 | 0 | 0.037 |
| **trend line** | **1.0** | **25** | **0.001** | **0** | **0.031** |
| trend line | 1.0 | 41 | 0.001 | 0 | 0.032 |
| median | 0.8 | 25 | 0.023 | 36 | 0.038 |
| median | 1.0 | 15 | 0.012 | 14 | 0.044 |
| median | 1.0 | 25 | 0.010 | 8 | 0.038 |
| median | 1.0 | 41 | 0.009 | 6 | 0.042 |
| Gaussian (tried, not added) | 1.0 | 25 | 0.001 | 0 | 0.029 |

What this shows:

- **Trend line beats median.** The median curve moves in small steps from frame to frame, so some flicker stays visible at every window.
- **Strength matters more than window.** At the default strength of 0.8, a fifth of a 0.4 EV flicker is still about 0.08 EV, so 28 frames still show a jump. At 1.0 none do. For footage that flickers this much, use strength 1.0.
- **Window 15 to 25 is the best range.** Below 15, some flicker gets through. Above 25, the curve smooths over the real bends in the fade.
- A Gaussian average of log brightness, with the same outlier pass, scored the same as the trend line here, so it was not added.

The GIF at the top compares deflicker off with trend line at strength 1.0, window 25, both exported at 1080p by the app's `Exporter`. It covers frames 140 to 322 and keeps every other frame. [MP4 version](media/deflicker-before-after.mp4).

## Run it yourself

```sh
swift build -c release --product timelapse-eval
.build/release/timelapse-eval table  <folder>                  # the table above
.build/release/timelapse-eval curve  <folder> curve.csv        # brightness per frame
.build/release/timelapse-eval export <folder> on.mp4 1         # 1080p H.264, strength 1 ("off" turns deflicker off)
python3 scripts/deflicker-chart.py curve.csv chart.png
```

## Adding a method

1. Write a type that conforms to `DeflickerCurve`. Its `target(_:window:)` method gets one log2 brightness per frame and returns one target per frame.
2. Add a case to `DeflickerMethod` and return your type from `curve`. The raw value is stored in project files, so don't rename it once it has shipped.
3. The tests in `Tests/TimelapseKitTests` that take `DeflickerMethod.allCases` as arguments then run against the new case automatically. Try it in `timelapse-eval` first; `GaussianCurve` there shows how.
