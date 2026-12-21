# Builds the Linux command-line tool. The first stage is also what CI and local testing use.
FROM swift:6.2-noble AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends libturbojpeg0-dev ffmpeg \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
RUN swift build -c release --product timelapse --static-swift-stdlib --scratch-path /build \
 && cp "$(swift build -c release --product timelapse --static-swift-stdlib --scratch-path /build --show-bin-path)/timelapse" /usr/local/bin/

# A small image with just the tool, libturbojpeg and ffmpeg.
FROM ubuntu:24.04
RUN apt-get update \
 && apt-get install -y --no-install-recommends libturbojpeg ffmpeg \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /usr/local/bin/timelapse /usr/local/bin/timelapse
ENTRYPOINT ["timelapse"]
