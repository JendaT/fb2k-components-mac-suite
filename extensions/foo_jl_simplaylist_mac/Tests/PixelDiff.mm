//
//  PixelDiff.mm
//  foo_simplaylist_mac
//
//  Compares two PNGs pixel by pixel, for the reference shots. CoreGraphics and ImageIO only, built
//  with clang++ by Scripts/compare_shots.sh. Not part of the component, and not a *Tests file, so
//  run_tests.sh doesn't pick it up. See docs/OPEN_PATH_PROBE.md, "Reference shots".
//
//  Usage:
//    PixelDiff <reference.png> <new.png> [--name <label>] [--diff <out.png>] [--tolerance <n>]
//              [--mask <file>]...
//    PixelDiff --self-test
//
//  Both images are drawn into an sRGB RGBA8 premultiplied bitmap, so neither the file's colour
//  space nor its alpha encoding counts. A pixel differs when any channel differs by more than the
//  tolerance, 0 by default. Different dimensions are an error, not a difference.
//
//  --mask names a file of rects whose pixels don't count, one "x y w h" per line in image pixels
//  from the top left, with # for a comment. Parts outside the image are cut off. A file that can't
//  be read as that is an error: a mask that silently covers nothing would pass or fail for the
//  wrong reason.
//
//  With --diff, and only when a pixel differs: differing pixels solid red, the rest of the reference
//  at 25% opacity.
//
//  Prints one line, tab-separated: name, differing pixels, pixels compared, percent, bounding box
//  (x,y,w,h, or -), largest channel difference.
//
//  Exit: 0 identical; 1 differs; 2 an error, on stderr.
//

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include <unistd.h>

namespace {

struct Bitmap {
    int width = 0;
    int height = 0;
    std::vector<uint8_t> rgba;  // premultiplied, sRGB, 4 bytes a pixel, rows from the top

    const uint8_t *at(int x, int y) const { return &rgba[((size_t)y * (size_t)width + (size_t)x) * 4]; }
    uint8_t *at(int x, int y) { return &rgba[((size_t)y * (size_t)width + (size_t)x) * 4]; }
};

struct Rect {
    int x, y, w, h;
};

struct Result {
    uint64_t differing = 0;
    uint64_t compared = 0;
    int minX = 0;
    int minY = 0;
    int maxX = -1;
    int maxY = -1;
    int maxDelta = 0;
};

template <typename T>
struct CFHolder {
    T ref;
    explicit CFHolder(T value) : ref(value) {}
    ~CFHolder() {
        if (ref) CFRelease(ref);
    }
    CFHolder(const CFHolder &) = delete;
    CFHolder &operator=(const CFHolder &) = delete;
};

CFURLRef createFileURL(const std::string &path) {
    return CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault, (const UInt8 *)path.c_str(),
                                                   (CFIndex)path.size(), false);
}

CGContextRef createContext(Bitmap &bitmap) {
    CFHolder<CGColorSpaceRef> sRGB(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
    return CGBitmapContextCreate(bitmap.rgba.data(), (size_t)bitmap.width, (size_t)bitmap.height, 8,
                                 (size_t)bitmap.width * 4, sRGB.ref,
                                 (uint32_t)kCGImageAlphaPremultipliedLast | (uint32_t)kCGBitmapByteOrder32Big);
}

bool loadBitmap(const std::string &path, Bitmap *out, std::string *error) {
    CFHolder<CFURLRef> url(createFileURL(path));
    if (!url.ref) {
        *error = "not a path: " + path;
        return false;
    }
    CFHolder<CGImageSourceRef> source(CGImageSourceCreateWithURL(url.ref, nullptr));
    if (!source.ref || CGImageSourceGetCount(source.ref) == 0) {
        *error = "can't read: " + path;
        return false;
    }
    CFHolder<CGImageRef> image(CGImageSourceCreateImageAtIndex(source.ref, 0, nullptr));
    if (!image.ref) {
        *error = "can't decode: " + path;
        return false;
    }
    out->width = (int)CGImageGetWidth(image.ref);
    out->height = (int)CGImageGetHeight(image.ref);
    out->rgba.assign((size_t)out->width * (size_t)out->height * 4, 0);
    CFHolder<CGContextRef> context(createContext(*out));
    if (!context.ref) {
        *error = "can't make a bitmap for: " + path;
        return false;
    }
    CGContextSetBlendMode(context.ref, kCGBlendModeCopy);
    CGContextSetInterpolationQuality(context.ref, kCGInterpolationNone);
    CGContextDrawImage(context.ref, CGRectMake(0, 0, out->width, out->height), image.ref);
    return true;
}

bool savePNG(const std::string &path, Bitmap &bitmap, std::string *error) {
    CFHolder<CGContextRef> context(createContext(bitmap));
    if (!context.ref) {
        *error = "can't make a bitmap for: " + path;
        return false;
    }
    CFHolder<CGImageRef> image(CGBitmapContextCreateImage(context.ref));
    CFHolder<CFURLRef> url(createFileURL(path));
    if (!image.ref || !url.ref) {
        *error = "can't write: " + path;
        return false;
    }
    CFHolder<CGImageDestinationRef> destination(
        CGImageDestinationCreateWithURL(url.ref, CFSTR("public.png"), 1, nullptr));
    if (!destination.ref) {
        *error = "can't write: " + path;
        return false;
    }
    CGImageDestinationAddImage(destination.ref, image.ref, nullptr);
    if (!CGImageDestinationFinalize(destination.ref)) {
        *error = "can't write: " + path;
        return false;
    }
    return true;
}

bool loadMask(const std::string &path, std::vector<Rect> *out, std::string *error) {
    std::ifstream file(path);
    if (!file) {
        *error = "can't read the mask: " + path;
        return false;
    }
    std::string line;
    int number = 0;
    while (std::getline(file, line)) {
        number++;
        const size_t first = line.find_first_not_of(" \t\r");
        if (first == std::string::npos || line[first] == '#') continue;
        std::istringstream fields(line);
        Rect rect;
        std::string extra;
        if (!(fields >> rect.x >> rect.y >> rect.w >> rect.h) || (fields >> extra) || rect.w < 0 || rect.h < 0) {
            *error = "not x y w h at " + path + ":" + std::to_string(number);
            return false;
        }
        out->push_back(rect);
    }
    return true;
}

// One byte per pixel, 1 where it doesn't count. Rects are cut to the image.
std::vector<uint8_t> maskPixels(const std::vector<Rect> &rects, int width, int height) {
    std::vector<uint8_t> masked((size_t)width * (size_t)height, 0);
    for (const Rect &rect : rects) {
        const int left = std::max(rect.x, 0);
        const int top = std::max(rect.y, 0);
        const int right = (int)std::min<int64_t>((int64_t)rect.x + rect.w, width);
        const int bottom = (int)std::min<int64_t>((int64_t)rect.y + rect.h, height);
        for (int y = top; y < bottom; y++) {
            for (int x = left; x < right; x++) masked[(size_t)y * (size_t)width + (size_t)x] = 1;
        }
    }
    return masked;
}

// Both the same size. differs, if not null, gets one byte per pixel.
Result comparePixels(const Bitmap &a, const Bitmap &b, int tolerance, const std::vector<uint8_t> &masked,
                     std::vector<uint8_t> *differs) {
    Result result;
    result.minX = a.width;
    result.minY = a.height;
    if (differs) differs->assign((size_t)a.width * (size_t)a.height, 0);
    for (int y = 0; y < a.height; y++) {
        for (int x = 0; x < a.width; x++) {
            const size_t index = (size_t)y * (size_t)a.width + (size_t)x;
            if (masked[index]) continue;
            result.compared++;
            const uint8_t *pa = a.at(x, y);
            const uint8_t *pb = b.at(x, y);
            int largest = 0;
            for (int channel = 0; channel < 4; channel++) {
                largest = std::max(largest, std::abs((int)pa[channel] - (int)pb[channel]));
            }
            result.maxDelta = std::max(result.maxDelta, largest);
            if (largest <= tolerance) continue;
            result.differing++;
            result.minX = std::min(result.minX, x);
            result.minY = std::min(result.minY, y);
            result.maxX = std::max(result.maxX, x);
            result.maxY = std::max(result.maxY, y);
            if (differs) (*differs)[index] = 1;
        }
    }
    return result;
}

Bitmap diffImage(const Bitmap &reference, const std::vector<uint8_t> &differs) {
    Bitmap out;
    out.width = reference.width;
    out.height = reference.height;
    out.rgba.resize(reference.rgba.size());
    for (int y = 0; y < reference.height; y++) {
        for (int x = 0; x < reference.width; x++) {
            uint8_t *pixel = out.at(x, y);
            if (differs[(size_t)y * (size_t)reference.width + (size_t)x]) {
                pixel[0] = 255;
                pixel[1] = 0;
                pixel[2] = 0;
                pixel[3] = 255;
            } else {
                const uint8_t *source = reference.at(x, y);
                // Premultiplied, so a quarter of every channel is a quarter of the opacity.
                for (int channel = 0; channel < 4; channel++) pixel[channel] = (uint8_t)(source[channel] / 4);
            }
        }
    }
    return out;
}

struct Options {
    std::string reference;
    std::string fresh;
    std::string name;
    std::string diffPath;
    int tolerance = 0;
    std::vector<std::string> masks;
};

// 0, 1 or 2, as the program exits. line gets what it prints.
int run(const Options &options, std::string *line, std::string *error) {
    Bitmap reference;
    Bitmap fresh;
    if (!loadBitmap(options.reference, &reference, error)) return 2;
    if (!loadBitmap(options.fresh, &fresh, error)) return 2;
    if (reference.width != fresh.width || reference.height != fresh.height) {
        *error = "different dimensions: " + std::to_string(reference.width) + "x" + std::to_string(reference.height) +
                 " against " + std::to_string(fresh.width) + "x" + std::to_string(fresh.height);
        return 2;
    }
    std::vector<Rect> rects;
    for (const std::string &mask : options.masks) {
        if (!loadMask(mask, &rects, error)) return 2;
    }
    std::vector<uint8_t> differs;
    const Result result =
        comparePixels(reference, fresh, options.tolerance, maskPixels(rects, reference.width, reference.height), &differs);

    char bbox[64] = "-";
    if (result.differing > 0) {
        snprintf(bbox, sizeof(bbox), "%d,%d,%d,%d", result.minX, result.minY, result.maxX - result.minX + 1,
                 result.maxY - result.minY + 1);
    }
    const double percent = result.compared > 0 ? 100.0 * (double)result.differing / (double)result.compared : 0.0;
    char text[512];
    snprintf(text, sizeof(text), "%s\t%llu\t%llu\t%.4f\t%s\t%d", options.name.c_str(),
             (unsigned long long)result.differing, (unsigned long long)result.compared, percent, bbox, result.maxDelta);
    *line = text;

    if (result.differing == 0) return 0;
    if (!options.diffPath.empty()) {
        Bitmap image = diffImage(reference, differs);
        if (!savePNG(options.diffPath, image, error)) return 2;
    }
    return 1;
}

// --- Self-test: generated images in a temporary folder. ---

int g_failures = 0;
int g_checks = 0;

void check(bool condition, const std::string &what) {
    g_checks++;
    if (condition) return;
    g_failures++;
    fprintf(stderr, "FAIL: %s\n", what.c_str());
}

Bitmap solid(int width, int height, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    Bitmap bitmap;
    bitmap.width = width;
    bitmap.height = height;
    bitmap.rgba.resize((size_t)width * (size_t)height * 4);
    for (size_t i = 0; i < bitmap.rgba.size(); i += 4) {
        bitmap.rgba[i] = r;
        bitmap.rgba[i + 1] = g;
        bitmap.rgba[i + 2] = b;
        bitmap.rgba[i + 3] = a;
    }
    return bitmap;
}

void setPixel(Bitmap &bitmap, int x, int y, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    uint8_t *pixel = bitmap.at(x, y);
    pixel[0] = r;
    pixel[1] = g;
    pixel[2] = b;
    pixel[3] = a;
}

bool fileExists(const std::string &path) {
    return access(path.c_str(), F_OK) == 0;
}

void writeText(const std::string &path, const std::string &text) {
    std::ofstream file(path);
    file << text;
}

int selfTest() {
    const char *parent = getenv("TMPDIR");
    std::string folderTemplate = std::string(parent && parent[0] ? parent : "/tmp") + "/pixeldiff.XXXXXX";
    if (!mkdtemp(&folderTemplate[0])) {
        fprintf(stderr, "can't make a temporary folder: %s\n", strerror(errno));
        return 2;
    }
    const std::string folder = folderTemplate;
    const auto path = [&](const char *name) { return folder + "/" + name; };
    std::string error;
    std::string line;

    Bitmap base = solid(8, 6, 40, 80, 120, 255);
    check(savePNG(path("base.png"), base, &error), "write base: " + error);
    check(savePNG(path("same.png"), base, &error), "write same");

    Bitmap roundTrip;
    check(loadBitmap(path("base.png"), &roundTrip, &error), "read base back");
    check(roundTrip.width == 8 && roundTrip.height == 6, "dimensions survive");
    check(!roundTrip.rgba.empty() && roundTrip.at(3, 2)[0] == 40 && roundTrip.at(3, 2)[1] == 80 &&
              roundTrip.at(3, 2)[2] == 120 && roundTrip.at(3, 2)[3] == 255,
          "pixels survive in sRGB");
    const std::vector<uint8_t> nothingMasked = maskPixels({}, 8, 6);

    // Identical.
    Options options;
    options.reference = path("base.png");
    options.fresh = path("same.png");
    options.name = "a";
    options.diffPath = path("identical-diff.png");
    int status = run(options, &line, &error);
    check(status == 0, "identical: exit 0");
    check(line == "a\t0\t48\t0.0000\t-\t0", "identical: line, got " + line);
    check(!fileExists(options.diffPath), "identical: no diff image");

    // One pixel, in the fourth column of the third row from the top.
    Bitmap onePixel = base;
    setPixel(onePixel, 3, 2, 41, 80, 120, 255);
    check(savePNG(path("one.png"), onePixel, &error), "write one");
    options.fresh = path("one.png");
    options.diffPath = path("one-diff.png");
    status = run(options, &line, &error);
    check(status == 1, "one pixel: exit 1");
    check(line == "a\t1\t48\t2.0833\t3,2,1,1\t1", "one pixel: line, got " + line);
    check(fileExists(options.diffPath), "one pixel: a diff image");

    Bitmap diff;
    check(loadBitmap(options.diffPath, &diff, &error), "read the diff image");
    if (diff.width == 8 && diff.height == 6) {
        check(diff.at(3, 2)[0] == 255 && diff.at(3, 2)[1] == 0 && diff.at(3, 2)[2] == 0 && diff.at(3, 2)[3] == 255,
              "diff image: the pixel is solid red");
        check(diff.at(0, 0)[3] == 63 && diff.at(0, 0)[0] == 10, "diff image: the rest at 25% opacity");
    } else {
        check(false, "diff image: dimensions");
    }

    // Tolerance: the same pixel, off by 1.
    options.diffPath.clear();
    options.tolerance = 1;
    status = run(options, &line, &error);
    check(status == 0, "tolerance 1: a difference of 1 passes");
    check(line == "a\t0\t48\t0.0000\t-\t1", "tolerance 1: max_delta still says it, got " + line);
    options.tolerance = 0;

    // A difference in alpha alone counts.
    Bitmap alpha = base;
    setPixel(alpha, 0, 0, 40, 80, 120, 254);
    check(savePNG(path("alpha.png"), alpha, &error), "write alpha");
    options.fresh = path("alpha.png");
    check(run(options, &line, &error) == 1, "alpha alone differs");

    // Bounding box over several.
    Bitmap two = base;
    setPixel(two, 1, 1, 0, 0, 0, 255);
    setPixel(two, 6, 4, 255, 255, 255, 255);
    check(savePNG(path("two.png"), two, &error), "write two");
    options.fresh = path("two.png");
    status = run(options, &line, &error);
    check(status == 1 && line.find("\t2\t48\t") != std::string::npos, "two pixels counted, got " + line);
    check(line.find("\t1,1,6,4\t") != std::string::npos, "two pixels: bounding box, got " + line);

    // Mask: covers the first, then both, one rect partly outside the image.
    writeText(path("mask-one.tsv"), "# x y w h\n\n1\t1\t1\t1\n");
    options.masks = {path("mask-one.tsv")};
    status = run(options, &line, &error);
    check(status == 1 && line.find("\t1\t47\t") != std::string::npos, "mask: one left of 47 compared, got " + line);
    writeText(path("mask-two.tsv"), "6 4 100 100\n");
    options.masks = {path("mask-one.tsv"), path("mask-two.tsv")};
    status = run(options, &line, &error);
    check(status == 0, "mask: two files together cover both");
    check(line.find("\t0\t43\t") != std::string::npos, "mask: cut at the image, 2 x 2 + 1 masked, got " + line);
    writeText(path("mask-all.tsv"), "-5 -5 100 100\n");
    options.masks = {path("mask-all.tsv")};
    status = run(options, &line, &error);
    check(status == 0 && line.find("\t0\t0\t0.0000\t") != std::string::npos, "mask: all of it, got " + line);
    writeText(path("mask-empty.tsv"), "# no art in this shot\n");
    options.masks = {path("mask-empty.tsv")};
    check(run(options, &line, &error) == 1, "mask: an empty file covers nothing");

    // Errors.
    writeText(path("mask-bad.tsv"), "1 2 three 4\n");
    options.masks = {path("mask-bad.tsv")};
    check(run(options, &line, &error) == 2, "mask: not numbers is an error");
    writeText(path("mask-long.tsv"), "1 2 3 4 5\n");
    options.masks = {path("mask-long.tsv")};
    check(run(options, &line, &error) == 2, "mask: too many fields is an error");
    writeText(path("mask-negative.tsv"), "1 2 -3 4\n");
    options.masks = {path("mask-negative.tsv")};
    check(run(options, &line, &error) == 2, "mask: a negative width is an error");
    options.masks = {path("no-such-mask.tsv")};
    check(run(options, &line, &error) == 2, "mask: a missing file is an error");
    options.masks.clear();

    Bitmap wider = solid(9, 6, 40, 80, 120, 255);
    check(savePNG(path("wider.png"), wider, &error), "write wider");
    options.fresh = path("wider.png");
    error.clear();
    check(run(options, &line, &error) == 2, "size mismatch: exit 2");
    check(error.find("different dimensions") != std::string::npos, "size mismatch: says so");

    options.fresh = path("no-such.png");
    check(run(options, &line, &error) == 2, "a missing file: exit 2");
    writeText(path("not-an-image.png"), "text");
    options.fresh = path("not-an-image.png");
    check(run(options, &line, &error) == 2, "not an image: exit 2");

    for (const char *name : {"base.png", "same.png", "one.png", "one-diff.png", "alpha.png", "two.png", "wider.png",
                             "not-an-image.png", "mask-one.tsv", "mask-two.tsv", "mask-all.tsv", "mask-empty.tsv",
                             "mask-bad.tsv", "mask-long.tsv", "mask-negative.tsv"}) {
        unlink(path(name).c_str());
    }
    rmdir(folder.c_str());

    printf("PixelDiff self-test: %d checks, %d failed\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 2;
}

int usage() {
    fprintf(stderr,
            "usage: PixelDiff <reference.png> <new.png> [--name <label>] [--diff <out.png>] [--tolerance <n>] "
            "[--mask <file>]...\n       PixelDiff --self-test\n");
    return 2;
}

}  // namespace

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--self-test") == 0) return selfTest();

    Options options;
    std::vector<std::string> paths;
    for (int i = 1; i < argc; i++) {
        const std::string arg = argv[i];
        const bool hasValue = i + 1 < argc;
        if (arg == "--name" && hasValue) {
            options.name = argv[++i];
        } else if (arg == "--diff" && hasValue) {
            options.diffPath = argv[++i];
        } else if (arg == "--mask" && hasValue) {
            options.masks.push_back(argv[++i]);
        } else if (arg == "--tolerance" && hasValue) {
            char *end = nullptr;
            const long value = strtol(argv[++i], &end, 10);
            if (!end || *end != '\0' || value < 0 || value > 255) return usage();
            options.tolerance = (int)value;
        } else if (arg.rfind("--", 0) == 0) {
            return usage();
        } else {
            paths.push_back(arg);
        }
    }
    if (paths.size() != 2) return usage();
    options.reference = paths[0];
    options.fresh = paths[1];
    if (options.name.empty()) {
        const size_t slash = options.fresh.rfind('/');
        options.name = slash == std::string::npos ? options.fresh : options.fresh.substr(slash + 1);
    }

    std::string line;
    std::string error;
    const int status = run(options, &line, &error);
    if (status == 2) {
        fprintf(stderr, "PixelDiff: %s\n", error.c_str());
        return 2;
    }
    printf("%s\n", line.c_str());
    return status;
}
