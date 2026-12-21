// Fast JPEG decode, measuring and frame rendering for the Linux command-line tool.
// Plain C so Swift can call it without C++ interop.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /// Pixel size as displayed, after EXIF orientation.
    int width, height;
    /// EXIF orientation 1...8.
    int orientation;
    /// EXIF DateTimeOriginal and SubSecTimeOriginal, empty when missing.
    char capture_date[32];
    char subsec[16];
} tl_photo_info;

/// Reads only the file header. Returns 0 on success.
int tl_probe(const char *path, tl_photo_info *info);

/// Mean linear Rec.709 luma (0...1) of each photo, decoded at reduced size. Unreadable photos get -1.
void tl_measure(const char *const *paths, int count, int threads, double *luminance);

/// Planar Y'CbCr layouts written by tl_render, matching ffmpeg's yuv420p, yuv420p10le, yuv422p10le and yuv444p10le.
typedef enum { TL_YUV420P8 = 0, TL_YUV420P10 = 1, TL_YUV422P10 = 2, TL_YUV444P10 = 3 } tl_pixel_format;

typedef struct {
    const char *path;
    double exposure_ev, temperature, tint;
    /// Fractions of the photo as displayed, origin top left.
    double crop_x, crop_y, crop_w, crop_h;
} tl_frame;

typedef struct {
    int width, height;
    tl_pixel_format format;
    /// JPEGs are decoded at 1/2, 1/4 or 1/8 size only while they stay at least this wide.
    int min_width;
    int threads;
} tl_render_options;

typedef void (*tl_progress)(int done, int total);

/// Bytes of one output frame.
int64_t tl_frame_bytes(int width, int height, tl_pixel_format format);

/// Renders the frames on several threads and writes them to `fd` in order.
/// Returns 0, the 1-based index of a frame that could not be read, or -1 if writing failed.
int tl_render(const tl_frame *frames, int count, const tl_render_options *options, int fd, tl_progress progress);

/// The linear-RGB matrix for a white balance, row major. 6500 K and tint 0 give the identity.
void tl_white_balance(double temperature, double tint, double matrix[9]);

#ifdef __cplusplus
}
#endif
