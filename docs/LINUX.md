# Linux

`timelapse` is a command-line tool that turns a folder of JPEGs into a video on Linux. It uses the same timeline code as the Mac app (`TimelapseKit`), so deflicker, exposure and white-balance keyframes, pan and trim give the same frames.

## What works

- JPEG folders, sorted by capture time from EXIF and then by name, with EXIF orientation applied.
- Deflicker, keyframes, pan and zoom, trim and excluded photos, read from a project file saved by the Mac app.
- H.264 (libx264), HEVC 10-bit (libx265), ProRes 422 HQ and 4444 (prores_ks), or any ffmpeg encoder with `--encoder`.
- Not yet: TIFF, PNG and HEIC photos; the result cache that the Mac app keeps; the app itself.

## How it works

Swift reads the folder and asks `TimelapseKit` for each frame's exposure, white balance and crop. A small C++ library (`Sources/TimelapseNative`) decodes each photo with libjpeg-turbo, at 1/2, 1/4 or 1/8 size when the output is small enough. It then scales the crop in linear light with a Catmull-Rom filter, applies exposure and white balance, and writes Rec. 709 Y'CbCr. Every core renders a frame at once, and the frames are piped in order to ffmpeg, which only encodes.

We chose libjpeg-turbo and ffmpeg because they are the fastest common tools for this job and every distribution ships them. libvips and OpenImageIO would add a large dependency for work that is a few hundred lines here. Halide would add a compiler to the build.

## Build

On Ubuntu 24.04 with Swift 6.2 (the version tested):

```sh
sudo apt-get install libturbojpeg0-dev ffmpeg
swift build -c release --product timelapse
```

Or build a small image with everything in it:

```sh
docker build -t timelapse .
```

`swift test` runs the `TimelapseKit` tests. `scripts/linux-e2e.sh` makes 30 flickering photos, renders them in each codec, and checks that the flicker drops and that orientation is applied. CI runs both (`.github/workflows/ci.yml`).

## Run

```sh
timelapse ~/Photos/Sunset -s 3840x2160 -r 24 -o sunset.mp4
timelapse ~/Photos/Sunset -p Sunset.json -c hevc10
docker run --rm -v ~/Photos/Sunset:/photos:ro -v "$PWD":/out timelapse /photos -o /out/sunset.mp4
```

`timelapse --help` lists the options. Without a project the output is 4K H.264 at 24 fps. `--render-only` renders without encoding, to measure speed.

## Speed

Measured in Docker on an M5 Pro (18 cores, 8 GB given to Docker), with 323 photos of 6240x4160:

| Output | Frames per second |
| --- | --- |
| 1080p, render only | 73 |
| 1080p H.264 | 43 |
| 4K, render only | 33 |
| 4K H.264 | 17 |
| 4K ProRes 422 HQ | 7.7 |
| 1080p HEVC 10-bit | 8 |

At 4K the encoder takes most of the time. libx265 is especially slow on ARM, so prefer H.264, or a hardware encoder such as `--encoder hevc_nvenc` or `--encoder hevc_vaapi` where the machine has one. The hardware encoders are passed straight to ffmpeg and have not been tested.

## Colour

Photos are treated as sRGB. Their values are written unchanged into Rec. 709 video, which is how most players show them, so the video looks like the photos. White balance follows Core Image's temperature and tint filter to within about 1%.
