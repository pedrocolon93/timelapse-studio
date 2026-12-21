// Decodes with libjpeg-turbo, resamples in linear light and writes planar Y'CbCr for ffmpeg.
#include "TimelapseNative.h"

#include <turbojpeg.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

// MARK: Files and EXIF

bool readFile(const char *path, std::vector<uint8_t> &out) {
    FILE *f = std::fopen(path, "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    long size = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (size <= 0) { std::fclose(f); return false; }
    out.resize(size_t(size));
    bool ok = std::fread(out.data(), 1, out.size(), f) == out.size();
    std::fclose(f);
    return ok;
}

/// A JPEG that is still being written has no end marker yet.
bool looksComplete(const std::vector<uint8_t> &d) {
    if (d.size() < 12 || d[0] != 0xFF || d[1] != 0xD8) return false;
    size_t from = d.size() > 4096 ? d.size() - 4096 : 0;
    for (size_t i = d.size() - 1; i > from; --i)
        if (d[i - 1] == 0xFF && d[i] == 0xD9) return true;
    return false;
}

struct Exif {
    int orientation = 1;
    std::string date, subsec;
};

struct Tiff {
    const uint8_t *p;
    size_t n;
    bool little;
    unsigned u16(size_t o) const { return o + 2 > n ? 0 : little ? p[o] | p[o + 1] << 8 : p[o] << 8 | p[o + 1]; }
    uint32_t u32(size_t o) const {
        if (o + 4 > n) return 0;
        return little ? uint32_t(p[o]) | uint32_t(p[o + 1]) << 8 | uint32_t(p[o + 2]) << 16 | uint32_t(p[o + 3]) << 24
                      : uint32_t(p[o]) << 24 | uint32_t(p[o + 1]) << 16 | uint32_t(p[o + 2]) << 8 | uint32_t(p[o + 3]);
    }
    std::string text(size_t entry) const {
        uint32_t count = u32(entry + 4);
        size_t at = count <= 4 ? entry + 8 : u32(entry + 8);
        if (at >= n) return "";
        std::string s(reinterpret_cast<const char *>(p + at), std::min<size_t>(count, n - at));
        return s.substr(0, s.find('\0'));
    }
};

/// Reads orientation and capture time from the APP1 Exif block.
Exif readExif(const std::vector<uint8_t> &d) {
    Exif e;
    size_t i = 2;
    while (i + 4 <= d.size() && d[i] == 0xFF) {
        uint8_t marker = d[i + 1];
        if (marker == 0xDA || marker == 0xD9) break;
        size_t len = d[i + 2] << 8 | d[i + 3];
        if (marker == 0xE1 && len > 14 && i + 2 + len <= d.size() && std::memcmp(&d[i + 4], "Exif\0\0", 6) == 0) {
            Tiff t{&d[i + 10], len - 8, d[i + 10] == 'I'};
            auto entries = [&](size_t ifd, auto &&visit) {
                unsigned count = t.u16(ifd);
                for (unsigned k = 0; k < count && ifd + 2 + 12 * (k + 1) <= t.n; ++k) visit(ifd + 2 + 12 * k);
            };
            size_t exifIFD = 0;
            entries(t.u32(4), [&](size_t en) {
                unsigned tag = t.u16(en);
                if (tag == 0x0112) e.orientation = int(t.u16(en + 8));
                if (tag == 0x8769) exifIFD = t.u32(en + 8);
            });
            if (exifIFD)
                entries(exifIFD, [&](size_t en) {
                    unsigned tag = t.u16(en);
                    if (tag == 0x9003) e.date = t.text(en);
                    if (tag == 0x9291) e.subsec = t.text(en);
                });
            if (e.orientation < 1 || e.orientation > 8) e.orientation = 1;
            break;
        }
        i += 2 + len;
    }
    return e;
}

// MARK: Decode

struct Image {
    int w = 0, h = 0;
    std::vector<uint8_t> rgb;
};

struct Decoder {
    tjhandle handle = tjInitDecompress();
    ~Decoder() { tjDestroy(handle); }
};
thread_local Decoder decoder;

/// Decodes upright, at 1/2, 1/4 or 1/8 size while the displayed width stays at least `minWidth`.
/// `smallest` instead picks the smallest size whose long edge is at least that many pixels.
bool decode(const char *path, int minWidth, int smallest, Image &out) {
    // Kept per thread: fresh 100 MB buffers for every photo cost more in page faults than the decode itself.
    thread_local std::vector<uint8_t> file;
    thread_local Image raw;
    if (!readFile(path, file) || !looksComplete(file)) return false;
    int w, h, sub, space;
    if (tjDecompressHeader3(decoder.handle, file.data(), file.size(), &w, &h, &sub, &space) != 0) return false;
    Exif exif = readExif(file);
    bool turned = exif.orientation >= 5;
    int shownW = turned ? h : w, longEdge = std::max(w, h), factor = 1;
    for (int f : {8, 4, 2}) {
        if (smallest ? longEdge / f >= smallest : minWidth > 0 && shownW / f >= minWidth) { factor = f; break; }
    }
    tjscalingfactor scale{1, factor};
    int sw = TJSCALED(w, scale), sh = TJSCALED(h, scale);
    // Upright photos decode straight into `out`.
    Image &into = exif.orientation == 1 ? out : raw;
    into.w = sw; into.h = sh;
    into.rgb.resize(size_t(sw) * sh * 3);
    if (tjDecompress2(decoder.handle, file.data(), file.size(), into.rgb.data(), sw, 0, sh, TJPF_RGB, 0) != 0) {
        // Warnings such as extra bytes still give a usable picture.
        if (tjGetErrorCode(decoder.handle) != TJERR_WARNING) return false;
    }
    if (exif.orientation == 1) return true;

    out.w = turned ? sh : sw; out.h = turned ? sw : sh;
    out.rgb.resize(raw.rgb.size());
    const int W = sw, H = sh;
    for (int y = 0; y < out.h; ++y) {
        uint8_t *dst = &out.rgb[size_t(y) * out.w * 3];
        for (int x = 0; x < out.w; ++x) {
            int rx = x, ry = y;
            switch (exif.orientation) {
            case 2: rx = W - 1 - x; break;
            case 3: rx = W - 1 - x; ry = H - 1 - y; break;
            case 4: ry = H - 1 - y; break;
            case 5: rx = y; ry = x; break;
            case 6: rx = y; ry = H - 1 - x; break;
            case 7: rx = W - 1 - y; ry = H - 1 - x; break;
            case 8: rx = W - 1 - y; ry = x; break;
            }
            std::memcpy(dst + x * 3, &raw.rgb[(size_t(ry) * W + rx) * 3], 3);
        }
    }
    return true;
}

// MARK: Colour

struct Tables {
    float linear[256];
    static constexpr int encodeSize = 8192;
    float encode[encodeSize + 2];
    Tables() {
        for (int i = 0; i < 256; ++i) {
            double v = i / 255.0;
            linear[i] = float(v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4));
        }
        for (int i = 0; i <= encodeSize + 1; ++i) {
            double v = std::min(1.0, double(i) / encodeSize);
            encode[i] = float(v <= 0.0031308 ? v * 12.92 : 1.055 * std::pow(v, 1 / 2.4) - 0.055);
        }
    }
    /// Linear 0...1 to sRGB-encoded 0...1.
    float toSRGB(float v) const {
        if (!(v > 0)) return 0;
        if (v >= 1) return 1;
        float x = v * encodeSize;
        int i = int(x);
        float t = x - i;
        return encode[i] + (encode[i + 1] - encode[i]) * t;
    }
};
const Tables tables;

void xyFromTemperature(double T, double &x, double &y) {
    T = std::min(25000.0, std::max(1667.0, T));
    double t = 1e3 / T, t2 = t * t, t3 = t2 * t;
    x = T <= 4000 ? -0.2661239 * t3 - 0.2343589 * t2 + 0.8776956 * t + 0.179910
                  : -3.0258469 * t3 + 2.1070379 * t2 + 0.2226347 * t + 0.240390;
    double x2 = x * x, x3 = x2 * x;
    y = T <= 2222   ? -1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683
        : T <= 4000 ? -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867
                    : 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483;
}

/// White point for a temperature and tint. Positive tint moves it toward green, as Adobe's tint does.
void whitePoint(double T, double tint, double xyz[3]) {
    double x, y, x1, y1;
    xyFromTemperature(T, x, y);
    xyFromTemperature(T + 10, x1, y1);
    auto uv = [](double x, double y, double &u, double &v) {
        double d = -2 * x + 12 * y + 3;
        u = 4 * x / d; v = 6 * y / d;
    };
    double u, v, u1, v1;
    uv(x, y, u, v); uv(x1, y1, u1, v1);
    // Unit normal to the locus, pointing toward green (higher v).
    double du = u1 - u, dv = v1 - v, len = std::hypot(du, dv);
    double nu = -dv / len, nv = du / len;
    if (nv < 0) { nu = -nu; nv = -nv; }
    u += nu * tint / 3000; v += nv * tint / 3000;
    double d = 2 * u - 8 * v + 4;
    x = 3 * u / d; y = 2 * v / d;
    xyz[0] = x / y; xyz[1] = 1; xyz[2] = (1 - x - y) / y;
}

void multiply(const double a[9], const double b[9], double out[9]) {
    double r[9];
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j) r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
    std::memcpy(out, r, sizeof r);
}

// MARK: Resampling

/// Catmull-Rom: sharp, with little ringing.
double cubic(double x) {
    x = std::fabs(x);
    if (x < 1) return 1.5 * x * x * x - 2.5 * x * x + 1;
    if (x < 2) return -0.5 * x * x * x + 2.5 * x * x - 4 * x + 2;
    return 0;
}

/// Weights for each output pixel. Taps past the edge are folded onto the edge pixel.
struct Taps {
    std::vector<int> start, count;
    std::vector<float> weight;
    int stride = 0;

    Taps(int src, int out, double offset, double scale) {
        double filter = std::max(1.0, scale), support = 2 * filter;
        stride = int(std::ceil(support)) * 2 + 3;
        start.resize(out); count.resize(out); weight.assign(size_t(out) * stride, 0);
        std::vector<double> w;
        for (int i = 0; i < out; ++i) {
            double center = offset + (i + 0.5) * scale;
            int lo = int(std::floor(center - support)), hi = int(std::ceil(center + support));
            int first = std::clamp(lo, 0, src - 1), last = std::clamp(hi, 0, src - 1);
            w.assign(size_t(last - first + 1), 0);
            double sum = 0;
            for (int j = lo; j <= hi; ++j) {
                double k = cubic((j + 0.5 - center) / filter);
                w[size_t(std::clamp(j, 0, src - 1) - first)] += k;
                sum += k;
            }
            // Drop zero weights at the ends so the loops stay short.
            int a = 0, b = int(w.size()) - 1;
            while (a < b && w[a] == 0) ++a;
            while (b > a && w[b] == 0) --b;
            start[i] = first + a;
            count[i] = std::min(b - a + 1, stride);
            for (int k = 0; k < count[i]; ++k) weight[size_t(i) * stride + k] = float(w[a + k] / (sum != 0 ? sum : 1));
        }
    }
};

struct Frame {
    std::vector<uint8_t> bytes;
};

/// Scales the crop to the output size in linear light, grades it, and writes Y'CbCr.
void render(const Image &img, const tl_frame &p, const tl_render_options &o, std::vector<uint8_t> &out) {
    const int W = o.width, H = o.height;
    const double cx = p.crop_x * img.w, cy = p.crop_y * img.h;
    Taps tx(img.w, W, cx, p.crop_w * img.w / W);
    Taps ty(img.h, H, cy, p.crop_h * img.h / H);

    double wb[9], m[9];
    tl_white_balance(p.temperature, p.tint, wb);
    double gain = std::exp2(p.exposure_ev);
    for (int i = 0; i < 9; ++i) m[i] = wb[i] * gain;
    const float m0 = float(m[0]), m1 = float(m[1]), m2 = float(m[2]), m3 = float(m[3]), m4 = float(m[4]),
                m5 = float(m[5]), m6 = float(m[6]), m7 = float(m[7]), m8 = float(m[8]);

    // Columns of the photo the crop touches, so only those are converted to linear.
    const int colLo = tx.start[0], colHi = tx.start[W - 1] + tx.count[W - 1];
    std::vector<float> lin(size_t(colHi - colLo) * 3);

    // Rows already scaled across, kept in a ring as the output moves down the photo.
    const int ring = ty.stride;
    std::vector<float> rows(size_t(ring) * W * 3);
    std::vector<int> rowOf(ring, -1);
    auto scaledRow = [&](int r) -> const float * {
        float *dst = &rows[size_t(r % ring) * W * 3];
        if (rowOf[r % ring] == r) return dst;
        rowOf[r % ring] = r;
        const uint8_t *src = &img.rgb[(size_t(r) * img.w + colLo) * 3];
        for (size_t k = 0; k < lin.size(); ++k) lin[k] = tables.linear[src[k]];
        for (int x = 0; x < W; ++x) {
            const float *w = &tx.weight[size_t(x) * tx.stride];
            const float *s = &lin[size_t(tx.start[x] - colLo) * 3];
            float r0 = 0, g0 = 0, b0 = 0;
            for (int k = 0; k < tx.count[x]; ++k) { r0 += w[k] * s[3 * k]; g0 += w[k] * s[3 * k + 1]; b0 += w[k] * s[3 * k + 2]; }
            dst[3 * x] = r0; dst[3 * x + 1] = g0; dst[3 * x + 2] = b0;
        }
        return dst;
    };

    const bool ten = o.format != TL_YUV420P8;
    const int cw = o.format == TL_YUV444P10 ? W : (W + 1) / 2;
    const int ch = o.format == TL_YUV420P8 || o.format == TL_YUV420P10 ? (H + 1) / 2 : H;
    const int bytes = ten ? 2 : 1;
    out.resize(size_t(W * H + 2 * cw * ch) * bytes);
    uint8_t *planeY = out.data(), *planeU = planeY + size_t(W) * H * bytes, *planeV = planeU + size_t(cw) * ch * bytes;
    const float yScale = ten ? 876 : 219, yOff = ten ? 64 : 16, cScale = ten ? 896 : 224, cOff = ten ? 512 : 128;
    const float top = ten ? 1023 : 255;
    // A 4x4 ordered dither keeps 8-bit skies from banding.
    static const float bayer[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};
    auto put = [&](uint8_t *plane, size_t i, float v, float dither) {
        float q = std::min(top, std::max(0.f, std::floor(v + dither)));
        if (ten) { uint16_t s = uint16_t(q); std::memcpy(plane + 2 * i, &s, 2); }
        else plane[i] = uint8_t(q);
    };

    std::vector<float> row(size_t(W) * 3), cb(W, 0.f), cr(W, 0.f), accB(W, 0.f), accR(W, 0.f);
    for (int y = 0; y < H; ++y) {
        // Vertical pass.
        std::fill(row.begin(), row.end(), 0.f);
        const float *w = &ty.weight[size_t(y) * ty.stride];
        for (int k = 0; k < ty.count[y]; ++k) {
            const float *s = scaledRow(ty.start[y] + k);
            const float wk = w[k];
            for (int i = 0; i < W * 3; ++i) row[i] += wk * s[i];
        }
        // Grade and convert.
        for (int x = 0; x < W; ++x) {
            float r = row[3 * x], g = row[3 * x + 1], b = row[3 * x + 2];
            float R = tables.toSRGB(m0 * r + m1 * g + m2 * b);
            float G = tables.toSRGB(m3 * r + m4 * g + m5 * b);
            float B = tables.toSRGB(m6 * r + m7 * g + m8 * b);
            float Y = 0.2126f * R + 0.7152f * G + 0.0722f * B;
            float d = ten ? 0.5f : (bayer[(y & 3) * 4 + (x & 3)] + 0.5f) / 16;
            put(planeY, size_t(y) * W + x, yOff + yScale * Y, d);
            cb[x] = (B - Y) / 1.8556f;
            cr[x] = (R - Y) / 1.5748f;
        }
        // Chroma, averaged down where the layout is subsampled.
        float d = ten ? 0.5f : (bayer[(y & 3) * 4 + 1] + 0.5f) / 16;
        if (o.format == TL_YUV444P10) {
            for (int x = 0; x < W; ++x) {
                put(planeU, size_t(y) * W + x, cOff + cScale * cb[x], d);
                put(planeV, size_t(y) * W + x, cOff + cScale * cr[x], d);
            }
            continue;
        }
        for (int x = 0; x < cw; ++x) {
            int x1 = std::min(2 * x + 1, W - 1);
            cb[x] = (cb[2 * x] + cb[x1]) / 2;
            cr[x] = (cr[2 * x] + cr[x1]) / 2;
        }
        if (o.format == TL_YUV422P10) {
            for (int x = 0; x < cw; ++x) {
                put(planeU, size_t(y) * cw + x, cOff + cScale * cb[x], d);
                put(planeV, size_t(y) * cw + x, cOff + cScale * cr[x], d);
            }
            continue;
        }
        if (y % 2 == 0 && y + 1 < H) {
            std::copy(cb.begin(), cb.begin() + cw, accB.begin());
            std::copy(cr.begin(), cr.begin() + cw, accR.begin());
            continue;
        }
        bool paired = y % 2 == 1;
        for (int x = 0; x < cw; ++x) {
            float b = paired ? (accB[x] + cb[x]) / 2 : cb[x], r = paired ? (accR[x] + cr[x]) / 2 : cr[x];
            put(planeU, size_t(y / 2) * cw + x, cOff + cScale * b, d);
            put(planeV, size_t(y / 2) * cw + x, cOff + cScale * r, d);
        }
    }
}

bool writeAll(int fd, const uint8_t *p, size_t n) {
    while (n > 0) {
        ssize_t k = ::write(fd, p, n);
        if (k < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        p += k; n -= size_t(k);
    }
    return true;
}

int threadCount(int requested, int count) {
    int n = requested > 0 ? requested : int(std::thread::hardware_concurrency());
    return std::max(1, std::min(n, count));
}

} // namespace

// MARK: C API

extern "C" {

int tl_probe(const char *path, tl_photo_info *info) {
    std::vector<uint8_t> file;
    if (!readFile(path, file) || !looksComplete(file)) return 1;
    int w, h, sub, space;
    if (tjDecompressHeader3(decoder.handle, file.data(), file.size(), &w, &h, &sub, &space) != 0 || w <= 0 || h <= 0) return 1;
    Exif e = readExif(file);
    info->orientation = e.orientation;
    info->width = e.orientation >= 5 ? h : w;
    info->height = e.orientation >= 5 ? w : h;
    std::snprintf(info->capture_date, sizeof info->capture_date, "%s", e.date.c_str());
    std::snprintf(info->subsec, sizeof info->subsec, "%s", e.subsec.c_str());
    return 0;
}

void tl_measure(const char *const *paths, int count, int threads, double *luminance) {
    std::atomic<int> next{0};
    auto work = [&] {
        Image img;
        for (int i; (i = next++) < count;) {
            if (!decode(paths[i], 0, 400, img)) { luminance[i] = -1; continue; }
            double r = 0, g = 0, b = 0;
            const size_t n = size_t(img.w) * img.h;
            for (size_t k = 0; k < n; ++k) {
                r += tables.linear[img.rgb[3 * k]];
                g += tables.linear[img.rgb[3 * k + 1]];
                b += tables.linear[img.rgb[3 * k + 2]];
            }
            luminance[i] = (0.2126 * r + 0.7152 * g + 0.0722 * b) / double(n);
        }
    };
    std::vector<std::thread> pool;
    for (int t = 0; t < threadCount(threads, count); ++t) pool.emplace_back(work);
    for (auto &t : pool) t.join();
}

int64_t tl_frame_bytes(int width, int height, tl_pixel_format format) {
    int64_t luma = int64_t(width) * height;
    switch (format) {
    case TL_YUV420P8: return luma + 2 * int64_t((width + 1) / 2) * ((height + 1) / 2);
    case TL_YUV420P10: return 2 * (luma + 2 * int64_t((width + 1) / 2) * ((height + 1) / 2));
    case TL_YUV422P10: return 2 * (luma + 2 * int64_t((width + 1) / 2) * height);
    case TL_YUV444P10: return 2 * 3 * luma;
    }
    return 0;
}

int tl_render(const tl_frame *frames, int count, const tl_render_options *options, int fd, tl_progress progress) {
    const tl_render_options o = *options;
    const int workers = threadCount(o.threads, count);
    // Workers may run this many frames ahead of the writer. That bounds memory.
    const int slots = workers + 2;
    std::vector<std::vector<uint8_t>> buffers(slots);
    std::vector<char> ready(size_t(count), 0);
    std::mutex lock;
    std::condition_variable changed;
    std::atomic<int> next{0};
    int written = 0, failed = 0;

    auto work = [&] {
        Image img;
        std::vector<uint8_t> frame;
        for (int i; (i = next++) < count;) {
            {
                std::unique_lock<std::mutex> l(lock);
                changed.wait(l, [&] { return failed || i < written + slots; });
                if (failed) return;
            }
            bool ok = decode(frames[i].path, o.min_width, 0, img);
            if (ok) render(img, frames[i], o, frame);
            std::lock_guard<std::mutex> l(lock);
            if (!ok) { if (!failed || i + 1 < failed) failed = i + 1; }
            else { std::swap(buffers[i % slots], frame); ready[i] = 1; }
            changed.notify_all();
        }
    };
    std::vector<std::thread> pool;
    for (int t = 0; t < workers; ++t) pool.emplace_back(work);

    int result = 0;
    for (int i = 0; i < count; ++i) {
        std::vector<uint8_t> frame;
        {
            std::unique_lock<std::mutex> l(lock);
            changed.wait(l, [&] { return ready[i] || (failed && failed <= i + 1); });
            if (!ready[i]) { result = failed; break; }
            std::swap(frame, buffers[i % slots]);
        }
        if (!writeAll(fd, frame.data(), frame.size())) { result = -1; break; }
        {
            std::lock_guard<std::mutex> l(lock);
            written = i + 1;
            std::swap(frame, buffers[i % slots]); // hand the memory back for reuse
            changed.notify_all();
        }
        if (progress) progress(i + 1, count);
    }
    if (result) {
        std::lock_guard<std::mutex> l(lock);
        if (!failed) failed = count + 1;
        changed.notify_all();
    }
    for (auto &t : pool) t.join();
    return result;
}

void tl_white_balance(double temperature, double tint, double matrix[9]) {
    // Linear sRGB to XYZ (D65), its inverse, and the Bradford cone response.
    static const double toXYZ[9] = {0.4124564, 0.3575761, 0.1804375, 0.2126729, 0.7151522, 0.0721750, 0.0193339, 0.1191920, 0.9503041};
    static const double toRGB[9] = {3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252};
    static const double bradford[9] = {0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296};
    static const double inverse[9] = {0.9869929, -0.1470543, 0.1599627, 0.4323053, 0.5183603, 0.0492912, -0.0085287, 0.0400428, 0.9684867};
    if (std::fabs(temperature - 6500) <= 0.5 && std::fabs(tint) <= 0.05) {
        const double identity[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
        std::memcpy(matrix, identity, sizeof identity);
        return;
    }
    // The light the photo was taken in is mapped to 6500 K. A higher temperature therefore warms the picture.
    double src[3], dst[3], a[3], b[3];
    whitePoint(temperature, tint, src);
    whitePoint(6500, 0, dst);
    for (int i = 0; i < 3; ++i) {
        a[i] = bradford[i * 3] * src[0] + bradford[i * 3 + 1] * src[1] + bradford[i * 3 + 2] * src[2];
        b[i] = bradford[i * 3] * dst[0] + bradford[i * 3 + 1] * dst[1] + bradford[i * 3 + 2] * dst[2];
    }
    double scale[9] = {b[0] / a[0], 0, 0, 0, b[1] / a[1], 0, 0, 0, b[2] / a[2]};
    double m[9];
    multiply(scale, bradford, m);
    multiply(inverse, m, m);
    multiply(m, toXYZ, m);
    multiply(toRGB, m, matrix);
}

} // extern "C"
