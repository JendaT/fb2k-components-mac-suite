//
//  GpuEngineRender.mm
//  foo_wave_seekbar_mac
//
//  Renders every GPU design through the shipped engine on synthetic tracks,
//  and exercises GpuWaveView. Built and run by Scripts/render_designs.sh, not
//  by run_tests.sh: it needs a GPU and opens a small window.
//
//    GpuEngineRender check [--png folder] [--only slug]
//    GpuEngineRender settle [--only slug]
//    GpuEngineRender time  [--only slug]
//    GpuEngineRender view
//    GpuEngineRender frames  folder [--only slug]
//    GpuEngineRender compare folder [--only slug]
//    GpuEngineRender quality folder [--only slug]
//
//  frames writes the pictures of a fixed sequence for each design, compare
//  renders the sequence again and holds it against them: run frames before a
//  change that must not be seen, compare after it. quality writes a PNG of each
//  design at high and at reduced quality.
//

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>

#include <algorithm>
#include <numeric>
#include <cmath>
#include <cstdio>
#include <map>
#include <string>
#include <vector>

#include "UI/GpuEngine.h"
#import "UI/GpuWaveView.h"

using namespace waveseek::gpu;

@interface GpuWaveView (Test)
- (BOOL)isTicking;
@end

namespace {

int g_failures = 0;
void fail(const std::string& what) {
    ++g_failures;
    printf("FAIL %s\n", what.c_str());
    fflush(stdout);
}

// ---------- a track made up from its length: 120 bpm, eight parts of different loudness ----------

struct TrackKind {
    double seconds = 240;
    double rate = 60;
    bool mono = false;          // both channels the same
    bool quiet = false;         // barely above silence, no hits, silent right channel
};

float noise(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return (float)(x >> 8) / 16777216.0f;
}

const float kPartLoud[8] = {0.25f, 0.6f, 0.95f, 0.35f, 0.7f, 1.0f, 0.85f, 0.2f};
const float kPartKind[8] = {0, 1, 2, 3, 1, 2, 2, 0};

std::shared_ptr<const TrackFeatures> makeTrack(const TrackKind& kind) {
    auto f = std::make_shared<TrackFeatures>();
    f->duration = kind.seconds;
    f->bpm = 120;
    f->beatOffset = 0.1;
    f->fineRate = kind.rate;
    f->fineCount = (size_t)(kind.seconds * kind.rate) + 1;
    f->segmentCount = 8;
    const float gain = kind.quiet ? 0.004f : 1.0f;
    const auto part = [&](double pos) { return (size_t)std::clamp(pos * 8, 0.0, 7.0); };

    // Frames at 60 a second, pooled by maximum to the track's own rate
    f->fineFeat.assign(f->fineCount * 4, 0);
    f->fineSpec.assign(f->fineCount * kFineBands, 0);
    const size_t all = (size_t)(kind.seconds * 60) + 1;
    for (size_t i = 0; i < all; ++i) {
        const size_t out = std::min((size_t)((double)i * kind.rate / 60.0), f->fineCount - 1);
        const double t = (double)i / 60.0, beat = (t - 0.1) * 2, phase = beat - std::floor(beat), eighth = beat * 2 - std::floor(beat * 2);
        const float loud = kPartLoud[part(t / kind.seconds)];
        const bool drums = !kind.quiet && loud > 0.5f;
        const float v[4] = {
            (drums ? std::exp((float)-phase * 5) : 0.25f) * loud,
            (0.3f + 0.3f * (float)std::sin(t * 1.7)) * loud,
            (drums ? 0.8f * std::exp((float)-eighth * 7) : 0.1f) * loud,
            drums ? (phase < 0.034 ? 0.95f : eighth < 0.068 ? 0.35f : 0.0f) : (!kind.quiet && i % 97 == 0 ? 0.4f : 0.0f)};
        for (size_t k = 0; k < 4; ++k) f->fineFeat[out * 4 + k] = std::max(f->fineFeat[out * 4 + k], v[k]);
        for (size_t b = 0; b < kFineBands; ++b) {
            const float x = (float)b / kFineBands, s = (x < 0.2f ? v[0] : x < 0.65f ? v[1] : v[2]) * (0.6f + 0.4f * noise((uint32_t)(i / 8 * 64 + b)));
            uint8_t& to = f->fineSpec[out * kFineBands + b];
            to = std::max(to, (uint8_t)std::lround(std::clamp(s, 0.0f, 1.0f) * 255));
        }
    }

    f->track.assign(kTrackRows * kTrackColumns * 4, 0);
    f->spec.assign(kSpecBands * kTrackColumns, 0);
    f->chroma.assign(kChromaBands * kTrackColumns, 0);
    const auto set = [&](size_t row, size_t c, float a, float b, float d, float e) {
        float* p = &f->track[(row * kTrackColumns + c) * 4];
        p[0] = a; p[1] = b; p[2] = d; p[3] = e;
    };
    float energy = 0, total = 0;
    for (size_t c = 0; c < kTrackColumns; ++c) total += kPartLoud[part((double)c / kTrackColumns)];
    for (size_t c = 0; c < kTrackColumns; ++c) {
        const double pos = ((double)c + 0.5) / kTrackColumns;
        const size_t p = part(pos);
        const float loud = kPartLoud[p], n = noise((uint32_t)c), m = noise((uint32_t)c + 9999);
        const float peak = std::min(1.0f, loud * (0.7f + 0.35f * n)) * gain, right = kind.mono ? peak : kind.quiet ? 0 : std::min(1.0f, loud * (0.7f + 0.35f * m));
        set(0, c, -peak, peak * 0.95f, peak * 0.35f, 0.24f);
        set(1, c, -right, right * 0.95f, right * 0.35f, kind.quiet ? 0.0f : kind.mono ? 1.0f : 0.4f + 0.3f * m);
        const size_t from = std::min((size_t)(pos * (double)f->fineCount), f->fineCount - 1);
        float feat[4] = {0, 0, 0, 0};
        for (size_t i = from; i < std::min(f->fineCount, from + std::max<size_t>(1, f->fineCount / kTrackColumns)); ++i)
            for (size_t k = 0; k < 4; ++k) feat[k] = std::max(feat[k], f->fineFeat[i * 4 + k]);
        set(2, c, feat[0], feat[1], feat[2], loud * (0.9f + 0.1f * n));
        const double inPart = pos * 8 - (double)p;
        set(3, c, feat[3], 0.35f + 0.3f * loud, 0.1f + 0.3f * loud, p > 0 && inPart < 0.01 ? 0.9f : 0.02f);
        const float key = (float)(kPartKind[p] * 1.3);
        set(4, c, std::cos(key) * 0.6f, std::sin(key) * 0.6f, kind.quiet ? 0.0f : 0.6f, kPartKind[p] / 64);
        energy += loud;
        set(5, c, loud, loud, loud * 0.8f + 0.1f, energy / total);
        for (size_t b = 0; b < kSpecBands; ++b) {
            const float x = (float)b / kSpecBands, partial = b % 11 == (size_t)(kPartKind[p]) * 2 ? 1.0f : 0.5f;
            f->spec[b * kTrackColumns + c] = gain < 1 ? 0.02f * noise((uint32_t)(b * 4096 + c)) : std::clamp(loud * (1.0f - 0.6f * x) * partial * (0.7f + 0.3f * noise((uint32_t)(b * 4096 + c))), 0.0f, 1.0f);
        }
        for (size_t b = 0; b < kChromaBands; ++b)
            f->chroma[b * kTrackColumns + c] = kind.quiet ? 0 : (b * 7 + (size_t)kPartKind[p] * 2) % 12 < 3 ? 1.0f : 0.2f;
    }
    f->ssm.assign(kSsmSize * kSsmSize, 0);
    for (size_t y = 0; y < kSsmSize; ++y)
        for (size_t x = 0; x < kSsmSize; ++x) {
            const bool same = kPartKind[y / 64] == kPartKind[x / 64];
            const bool repeat = (x + 512 - y) % 16 == 0;
            f->ssm[y * kSsmSize + x] = std::clamp((same ? 0.72f : 0.45f) + (repeat ? 0.2f : 0.0f) + 0.05f * noise((uint32_t)(std::min(x, y) * 512 + std::max(x, y))), 0.0f, 1.0f);
        }
    f->segments.assign(kMaxSegments * 4, 0);
    for (size_t p = 0; p < 8; ++p) {
        f->segments[p * 4] = (float)p / 8;
        f->segments[p * 4 + 1] = (float)(p + 1) / 8;
        f->segments[p * 4 + 2] = kPartKind[p];
        f->segments[p * 4 + 3] = kPartLoud[p];
    }
    return f;
}

void fillLive(const TrackFeatures& f, double t, float* bands, float* stereo) {
    const size_t i = std::min((size_t)(t * f.fineRate), f.fineCount - 1);
    for (size_t b = 0; b < kLiveBands; ++b) bands[b] = f.fineSpec[i * kFineBands + b / 8] / 255.0f;
    for (size_t k = 0; k < kLiveSamples; ++k) {
        const float s = f.fineFeat[i * 4] * std::sin((float)k * 0.05f);
        stereo[2 * k] = s;
        stereo[2 * k + 1] = s * 0.8f;
    }
}

// ---------- rendering ----------

struct Size { int w, h; const char* name; };     // points, drawn at 2x
const Size kSizes[] = {{2000, 130, "2000x130"}, {900, 60, "900x60"}, {300, 40, "300x40"}};
constexpr float kScale = 2;

struct Picture {
    size_t w = 0, h = 0;
    std::vector<uint8_t> rgba;      // sRGB
    size_t bad = 0;                 // NaN or inf values
    double spread = 0;              // standard deviation of the brightness, 0..255
};

uint8_t encoded(float v) {
    v = std::clamp(v, 0.0f, 1.0f);
    return (uint8_t)std::lround((v <= 0.0031308f ? 12.92f * v : 1.055f * std::pow(v, 1 / 2.4f) - 0.055f) * 255);
}

Picture read(id<MTLTexture> texture) {
    static const std::vector<uint8_t> table = [] {
        std::vector<uint8_t> t(65536);
        for (size_t i = 0; i < t.size(); ++i) {
            const uint16_t bits = (uint16_t)i;
            __fp16 half;
            memcpy(&half, &bits, 2);
            t[i] = std::isfinite((float)half) ? encoded(half) : 0;
        }
        return t;
    }();
    Picture p;
    p.w = texture.width;
    p.h = texture.height;
    std::vector<uint16_t> half(p.w * p.h * 4);
    [texture getBytes:half.data() bytesPerRow:p.w * 8 fromRegion:MTLRegionMake2D(0, 0, p.w, p.h) mipmapLevel:0];
    p.rgba.resize(half.size());
    double sum = 0, squares = 0;
    for (size_t i = 0; i < half.size(); i += 4) {
        for (size_t c = 0; c < 4; ++c) if ((half[i + c] & 0x7c00) == 0x7c00) ++p.bad;
        for (size_t c = 0; c < 3; ++c) p.rgba[i + c] = table[half[i + c]];
        p.rgba[i + 3] = 255;
        const double y = 0.3 * p.rgba[i] + 0.6 * p.rgba[i + 1] + 0.1 * p.rgba[i + 2];
        sum += y;
        squares += y * y;
    }
    const double n = (double)(p.w * p.h);
    p.spread = std::sqrt(std::max(0.0, squares / n - sum / n * sum / n));
    return p;
}

// Share of the pixels that clearly differ
double changed(const Picture& a, const Picture& b) {
    size_t n = 0;
    for (size_t i = 0; i < a.rgba.size() && i < b.rgba.size(); i += 4) {
        int d = 0;
        for (size_t c = 0; c < 3; ++c) d = std::max(d, std::abs((int)a.rgba[i + c] - (int)b.rgba[i + c]));
        n += d > 12;
    }
    return (double)n / (double)(a.w * a.h);
}

// Pictures under each other
void savePng(const std::vector<Picture>& pictures, NSString* path) {
    if (pictures.empty()) return;
    const size_t w = pictures[0].w, gap = 8;
    size_t h = 0;
    for (const Picture& p : pictures) h += p.h + gap;
    std::vector<uint8_t> all(w * h * 4, 128);
    size_t y = 0;
    for (const Picture& p : pictures) {
        if (p.w == w) memcpy(&all[y * w * 4], p.rgba.data(), p.rgba.size());
        y += p.h + gap;
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(all.data(), w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.png"), 1, nullptr);
    if (out) {
        CGImageDestinationAddImage(out, image, nullptr);
        if (!CGImageDestinationFinalize(out)) printf("cannot write %s\n", path.UTF8String);
        CFRelease(out);
    }
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
}

// One design playing one track into one texture
class Player {
public:
    Player(id<MTLDevice> device, id<MTLCommandQueue> queue, ProgramPtr program, const Size& size, bool dark,
           std::shared_ptr<const TrackFeatures> track, std::string label, float scale = kScale)
        : _queue(queue), _program(std::move(program)), _track(std::move(track)), _renderer(device), _label(std::move(label)) {
        MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:kScreenFormat
            width:(NSUInteger)((float)size.w * scale) height:(NSUInteger)((float)size.h * scale) mipmapped:NO];
        d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        d.storageMode = MTLStorageModeShared;
        _target = [device newTextureWithDescriptor:d];
        in.dark = dark;
        in.scale = scale;
        if (!dark) {
            in.background = {{0.86f, 0.87f, 0.89f}};
            in.accent = {{0.03f, 0.18f, 0.62f}};
            in.hot = {{0.85f, 0.18f, 0.02f}};
        }
    }
    void setDesign(const Design& design) {
        for (size_t i = 0; i < design.params.size(); ++i) in.params[i] = design.params[i].defaultValue;
    }
    void seek(double to) {
        in.seekFrom = in.position / _track->duration;
        in.sinceSeek = 0;
        in.position = to;
    }
    bool run(int frames, bool playing, double fps = 60) {
        in.playing = playing;
        for (int i = 0; i < frames && !_broken; ++i) @autoreleasepool {
            in.dt = 1 / fps;
            in.sinceSeek += in.dt;
            if (playing) in.position = std::min(in.position + in.dt, _track->duration);
            if (playing) fillLive(*_track, in.position, in.liveSpec.data(), in.liveWave.data());
            id<MTLCommandBuffer> commands = [_queue commandBuffer];
            std::string error;
            if (!_renderer.encode(commands, _target, _program, _track, in, error)) {
                fail(_label + ": " + error);
                _broken = true;
                break;
            }
            [commands commit];
            [commands waitUntilCompleted];
            for (id<MTLFunctionLog> log in commands.logs) {
                if (!_broken) fail(_label + ": shader validation: " + (log.description.UTF8String ?: ""));
                _broken = true;
            }
            if (commands.error) { fail(_label + ", frame " + std::to_string(gpuMs.size() + 1) + ": " + commands.error.localizedDescription.UTF8String); _broken = true; }
            gpuMs.push_back((commands.GPUEndTime - commands.GPUStartTime) * 1000);
            if (slowest) *slowest = std::max(*slowest, gpuMs.back());
        }
        return !_broken;
    }
    // The picture now, checked by itself
    Picture look(const char* moment) {
        Picture p = read(_target);
        if (_broken) return p;
        if (p.bad) fail(_label + ", " + moment + ": " + std::to_string(p.bad) + " values are NaN or inf");
        if (p.spread < 2.0) fail(_label + ", " + moment + ": the picture is blank");
        return p;
    }
    id<MTLTexture> target() const { return _target; }
    Renderer& renderer() { return _renderer; }
    FrameInput in;
    std::vector<double> gpuMs;
    double* slowest = nullptr;      // longest frame so far

private:
    id<MTLCommandQueue> _queue;
    ProgramPtr _program;
    std::shared_ptr<const TrackFeatures> _track;
    Renderer _renderer;
    std::string _label;
    id<MTLTexture> _target;
    bool _broken = false;
};

void mustDiffer(const Picture& early, const Picture& late, const std::string& label) {
    const double share = changed(early, late);
    if (share < 0.02) fail(label + ": early and late look the same (" + std::to_string(share * 100) + "% of the pixels differ)");
}

// ---------- the same sequence before and after a change ----------

const Size kFrameSizes[] = {{1000, 120, "1000x120"}, {300, 40, "300x40"}, {250, 400, "250x400"}};

// A picture as the design left it: linear half floats, also above white
struct Shot {
    std::string moment;
    size_t w = 0, h = 0;
    std::vector<uint16_t> rgba;
};

Shot shoot(const Player& player, const char* moment) {
    id<MTLTexture> t = player.target();
    Shot shot{moment, t.width, t.height, std::vector<uint16_t>(t.width * t.height * 4)};
    [t getBytes:shot.rgba.data() bytesPerRow:shot.w * 8 fromRegion:MTLRegionMake2D(0, 0, shot.w, shot.h) mipmapLevel:0];
    return shot;
}

// Opening with a setting changed during it, the other settings, a seek, a new
// tempo, the light theme, the mouse while paused, at rest
std::vector<Shot> sequence(Player& player, const Design& design) {
    std::vector<Shot> shots;
    const auto run = [&](int frames, bool playing, const char* moment) {
        player.run(frames, playing);
        shots.push_back(shoot(player, moment));
    };
    const auto other = [&](size_t i) { player.in.params[i] = design.params[i].minValue * 0.4f + design.params[i].maxValue * 0.6f; };
    player.setDesign(design);
    player.in.position = 60;
    run(1, true, "first");
    run(11, true, "opening");
    if (!design.params.empty()) other(0);
    run(3, true, "a setting changed");
    run(125, true, "open");
    for (size_t i = 1; i < design.params.size(); ++i) other(i);
    run(3, true, "all settings changed");
    run(100, true, "settled on them");
    player.seek(190);
    run(3, true, "just after a seek");
    run(30, true, "after a seek");
    player.in.bpm = 133;
    player.in.beatAnchor = 0.3;
    run(40, true, "another tempo");
    player.in.dark = false;
    player.in.background = {{0.86f, 0.87f, 0.89f}};
    run(5, true, "light");
    player.in.mouseX = (float)player.target().width * 0.3f;
    player.in.mouseY = 20;
    player.in.hover = 1;
    run(6, false, "paused");
    player.in.hover = 0;
    run(90, false, "at rest");
    return shots;
}

// Of 255 sRGB levels. share: pixels off by more than 2. coarse: between the averages of 20 x 20 pixels.
struct Difference { double mean = 0, most = 0, share = 0, coarse = 0; };

Difference difference(const Shot& a, const Shot& b) {
    static const std::vector<float> levels = [] {
        std::vector<float> t(65536);
        for (size_t i = 0; i < t.size(); ++i) {
            const uint16_t bits = (uint16_t)i;
            __fp16 half;
            memcpy(&half, &bits, 2);
            const float v = std::isfinite((float)half) ? std::clamp((float)half, 0.0f, 4.0f) : 100.0f;
            t[i] = (v <= 0.0031308f ? 12.92f * v : 1.055f * std::pow(v, 1 / 2.4f) - 0.055f) * 255;
        }
        return t;
    }();
    Difference d;
    if (a.rgba.size() != b.rgba.size() || a.rgba.empty()) return {255, 255, 1, 255};
    constexpr size_t kBlock = 20;
    const size_t across = (a.w + kBlock - 1) / kBlock, down = (a.h + kBlock - 1) / kBlock;
    std::vector<double> blocks(across * down);
    size_t off = 0;
    for (size_t i = 0; i < a.rgba.size(); i += 4) {
        float worst = 0, sum = 0;
        for (size_t c = 0; c < 3; ++c) {
            const float by = levels[a.rgba[i + c]] - levels[b.rgba[i + c]];
            worst = std::max(worst, std::fabs(by));
            sum += by / 3;
        }
        blocks[i / 4 / a.w / kBlock * across + i / 4 % a.w / kBlock] += sum;
        d.mean += worst;
        d.most = std::max(d.most, (double)worst);
        off += worst > 2;
    }
    const double pixels = (double)(a.rgba.size() / 4);
    d.mean /= pixels;
    for (double block : blocks) d.coarse += std::fabs(block) / pixels;
    d.share = (double)off / pixels;
    return d;
}

// Two runs of the same code are the same to the bit, but for Rhyme Vault: which
// arcs it keeps depends on the order the GPU's threads run in, so only its
// overall look is held against the other run.
bool matches(const Design& design, const Difference& d) {
    return design.slug == "rhyme-vault" ? d.mean < 16 && d.coarse < 7 : d.mean <= 0.02;
}

void checkErrorLimit() {
    const auto good = [](ErrorLimit& limit, uint64_t start, int frames) { for (int i = 0; i < frames; ++i) limit.succeeded(start); };
    {
        ErrorLimit limit;
        const uint64_t first = limit.start();
        if (limit.failed(first, false) || limit.start() == first) fail("errors: one error must start over, not give up");
        if (limit.failed(first, false) || limit.failed(first, false)) fail("errors: frames that fail with the first one count once");
        good(limit, first, 1000);                       // encoded before the error, finished after it
        if (limit.failed(limit.start(), false)) fail("errors: given up after two");
        good(limit, limit.start(), 40);                 // a design that fails a little later each time
        if (!limit.failed(limit.start(), false)) fail("errors: not given up after three");
    }
    {
        ErrorLimit limit;
        for (int i = 0; i < 10; ++i) {
            if (limit.failed(limit.start(), false)) fail("errors: far apart they must not add up");
            good(limit, limit.start(), 200);
        }
        if (!limit.failed(limit.start(), true)) fail("errors: a certain one gives up at once");
        limit.clear();
        if (limit.failed(limit.start(), false)) fail("errors: another design starts with none");
    }
}

int check(NSString* pngFolder, const std::string& only) {
    checkErrorLimit();
    std::string reason;
    id<MTLDevice> device = sharedDevice(&reason);
    if (!device) { printf("no GPU: %s\n", reason.c_str()); return 1; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    if (pngFolder) [NSFileManager.defaultManager createDirectoryAtPath:pngFolder withIntermediateDirectories:YES attributes:nil error:nil];

    const auto usual = makeTrack({240, 60}), pooled = makeTrack({240, 15}), tiny = makeTrack({5, 60, true}),
               longOne = makeTrack({7200, 15}), quiet = makeTrack({60, 60, false, true});
    for (const auto& track : {usual, pooled, tiny, longOne, quiet})
        if (!track->isValid()) { fail("a test track is not valid"); return 1; }

    for (const Design& design : designs()) {
        if (!only.empty() && design.slug != only) continue;
        const CFTimeInterval began = CACurrentMediaTime();
        std::string error;
        ProgramPtr program = compileProgram(design.slug, error);
        if (!program) { fail(design.slug + ": " + error); continue; }
        std::map<std::string, std::vector<Picture>> sheets;     // by size
        double slowest = 0;
        const auto play = [&](const Size& size, bool dark, const std::shared_ptr<const TrackFeatures>& track, const std::string& what) {
            auto player = std::make_unique<Player>(device, queue, program, size, dark, track, design.slug + " " + size.name + (dark ? " dark " : " light ") + what);
            player->setDesign(design);
            player->slowest = &slowest;
            return player;
        };
        for (const Size& size : kSizes) {
            for (const bool dark : {true, false}) {
                // Playing early, just after a seek, playing late, paused, back at the start
                const std::string label = design.slug + " " + size.name + (dark ? " dark" : " light");
                auto player = play(size, dark, usual, "240 s");
                player->in.position = 60;
                player->run(size.w > 300 ? 16 : 40, true);     // long enough once for designs that open slowly
                const Picture early = player->look("early");
                player->seek(190);
                player->run(4, true);
                const Picture seeking = player->look("just after a seek");
                player->run(24, true, 30);
                const Picture late = player->look("late");
                player->in.mouseX = (float)size.w * kScale * 0.4f;
                player->in.mouseY = (float)size.h * kScale * 0.5f;
                player->in.hover = 1;
                player->run(8, false);
                const Picture paused = player->look("paused");
                player->in.hover = 0;
                player->seek(20);
                player->run(2, false);
                player->look("after a seek back");
                mustDiffer(early, late, label);
                for (const Picture* p : {&early, &seeking, &late, &paused}) sheets[size.name].push_back(*p);
            }
        }
        // Other tracks: 5 s mono up to its end, 2 hours, few frames a second, near silence
        {
            auto player = play(kSizes[2], true, tiny, "5 s");
            player->run(40, true);
            const Picture early = player->look("early");
            player->in.position = 4.7;
            player->run(12, true, 40);
            mustDiffer(early, player->look("at the end"), design.slug + " 5 s");
        }
        {
            auto player = play(kSizes[0], false, tiny, "5 s");
            player->in.position = 2;
            player->run(20, true);
            sheets["2000x130"].push_back(player->look("middle"));
        }
        {
            auto player = play(kSizes[0], true, longOne, "2 h");
            player->in.position = 1800;
            player->run(16, true);
            const Picture early = player->look("early");
            player->in.position = 6000;
            player->run(20, true, 40);
            const Picture late = player->look("late");
            mustDiffer(early, late, design.slug + " 2 h");
            sheets["2000x130"].push_back(late);
        }
        {
            auto player = play(kSizes[1], true, pooled, "15 frames a second");
            player->in.position = 60;
            player->run(24, true);
            sheets["900x60"].push_back(player->look("early"));
        }
        {
            auto player = play(kSizes[1], true, quiet, "near silence");
            player->in.position = 0;
            player->run(20, true);
            Picture p = player->look("start");
            sheets["900x60"].push_back(p);
        }
        // Shapes at the ends of what the view allows: tables laid out in strip heights run out of columns, or get none
        for (const Size& size : {Size{300, 600, "300x600"}, Size{4096, 8, "4096x8"}, Size{2560, 10, "2560x10"}}) {
            auto player = play(size, true, usual, "extreme shape");
            player->in.position = 60;
            player->run(22, true);
            sheets[size.name].push_back(player->look("early"));
            player->seek(190);
            player->run(12, true);
            sheets[size.name].push_back(player->look("late"));
        }
        // Reduced quality
        for (const Size& size : kSizes) {
            Player player(device, queue, program, size, true, usual, design.slug + " " + size.name + " at 1.5x", 1.5f);
            player.setDesign(design);
            player.slowest = &slowest;
            player.in.position = 60;
            player.run(size.w > 300 ? 12 : 30, true, 30);
            const Picture early = player.look("early");
            player.seek(190);
            player.run(20, true, 30);
            mustDiffer(early, player.look("late"), design.slug + " " + size.name + " at 1.5x");
        }
        // A damaged beat grid: the design must neither hang nor count wrong, but take the track's own
        {
            const auto grid = [&](double bpm, double anchor) {
                Player player(device, queue, program, kSizes[2], true, usual, design.slug + " with a far beat anchor");
                player.setDesign(design);
                player.in.position = 60;
                player.in.bpm = bpm;
                player.in.beatAnchor = anchor;
                player.run(20, true);
                return shoot(player, "");
            };
            const Shot own = grid(0, 0);
            for (const double anchor : {1e9, -1e9, 1e300})
                if (!matches(design, difference(own, grid(133, anchor)))) fail(design.slug + ": a beat anchor far outside the track is used");
        }
        for (const auto& [size, pictures] : sheets)
            if (pngFolder) savePng(pictures, [pngFolder stringByAppendingFormat:@"/%02d-%s-%s.png", design.number, design.slug.c_str(), size.c_str()]);
        printf("%02d %-16s %.1f s, slowest frame %.0f ms on the GPU with validation\n", design.number, design.slug.c_str(), CACurrentMediaTime() - began, slowest);
        fflush(stdout);
    }
    return g_failures ? 1 : 0;
}

// Checks a pair of sequences and prints the worst of it
void mustMatch(const Design& design, const std::string& label, const std::vector<Shot>& expected, const std::vector<Shot>& got) {
    Difference worst;
    std::string where;
    for (size_t i = 0; i < expected.size() && i < got.size(); ++i) {
        const Difference d = difference(expected[i], got[i]);
        if (d.mean >= worst.mean) { const double coarse = worst.coarse; worst = d; worst.coarse = coarse; where = got[i].moment; }
        worst.coarse = std::max(worst.coarse, d.coarse);
        if (matches(design, d)) continue;
        char text[200];
        snprintf(text, sizeof(text), ", %s: %.3f levels off on average, %.0f at most, %.2f%% of the pixels, %.2f coarsely",
                 got[i].moment.c_str(), d.mean, d.most, d.share * 100, d.coarse);
        fail(label + text);
    }
    if (expected.size() != got.size()) fail(label + ": not the same number of pictures");
    if (worst.most > 0) printf("     %s: at most %.4f levels off on average, %.1f in one pixel (%s), %.3f coarsely\n",
                                label.c_str(), worst.mean, worst.most, where.c_str(), worst.coarse);
}

int frames(NSString* folder, bool comparing, const std::string& only) {
    std::string reason;
    id<MTLDevice> device = sharedDevice(&reason);
    if (!device) { printf("no GPU: %s\n", reason.c_str()); return 1; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    if (!comparing && ![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil]) {
        printf("cannot make %s\n", folder.UTF8String);
        return 1;
    }
    const auto track = makeTrack({240, 60});
    for (const Design& design : designs()) {
        if (!only.empty() && design.slug != only) continue;
        std::string error;
        ProgramPtr program = compileProgram(design.slug, error);
        if (!program) { fail(design.slug + ": " + error); continue; }
        for (const Size& size : kFrameSizes) @autoreleasepool {
            const std::string label = design.slug + " " + size.name;
            Player player(device, queue, program, size, true, track, label);
            const std::vector<Shot> shots = sequence(player, design);
            std::vector<Shot> before;
            for (size_t i = 0; i < shots.size(); ++i) {
                NSString* path = [folder stringByAppendingFormat:@"/%02d-%s-%s-%02zu.half", design.number, design.slug.c_str(), size.name, i + 1];
                const NSUInteger bytes = shots[i].rgba.size() * 2;
                NSData* data = nil;
                if (comparing) {
                    data = [[NSData dataWithContentsOfFile:path] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:nil];
                    if (data.length != bytes) { fail(label + ": no picture " + path.UTF8String); break; }
                    before.push_back(shots[i]);
                    memcpy(before.back().rgba.data(), data.bytes, bytes);
                } else {
                    data = [[NSData dataWithBytesNoCopy:(void*)shots[i].rgba.data() length:bytes freeWhenDone:NO] compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:nil];
                    if (![data writeToFile:path atomically:YES]) { fail(std::string("cannot write ") + path.UTF8String); return 1; }
                }
            }
            if (comparing) mustMatch(design, label, before, shots);
        }
        printf("%02d %s\n", design.number, design.slug.c_str());
        fflush(stdout);
    }
    return g_failures ? 1 : 0;
}

// A picture stretched to another size as the layer does it: bilinear, in linear light
Picture stretched(id<MTLTexture> texture, size_t w, size_t h) {
    const size_t tw = texture.width, th = texture.height;
    std::vector<uint16_t> half(tw * th * 4);
    [texture getBytes:half.data() bytesPerRow:tw * 8 fromRegion:MTLRegionMake2D(0, 0, tw, th) mipmapLevel:0];
    const auto at = [&](size_t x, size_t y, size_t c) {
        __fp16 v;
        memcpy(&v, &half[(y * tw + x) * 4 + c], 2);
        return (float)v;
    };
    Picture p;
    p.w = w;
    p.h = h;
    p.rgba.assign(w * h * 4, 255);
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x) {
            const float fx = std::clamp(((float)x + 0.5f) * (float)tw / (float)w - 0.5f, 0.0f, (float)(tw - 1));
            const float fy = std::clamp(((float)y + 0.5f) * (float)th / (float)h - 0.5f, 0.0f, (float)(th - 1));
            const size_t x0 = (size_t)fx, y0 = (size_t)fy, x1 = std::min(x0 + 1, tw - 1), y1 = std::min(y0 + 1, th - 1);
            const float rx = fx - (float)x0, ry = fy - (float)y0;
            for (size_t c = 0; c < 3; ++c)
                p.rgba[(y * w + x) * 4 + c] = encoded((at(x0, y0, c) * (1 - rx) + at(x1, y0, c) * rx) * (1 - ry) + (at(x0, y1, c) * (1 - rx) + at(x1, y1, c) * rx) * ry);
        }
    return p;
}

// Every design at both qualities, paused after 3 s, for somebody to look at
int qualities(NSString* folder, const std::string& only) {
    std::string reason;
    id<MTLDevice> device = sharedDevice(&reason);
    if (!device) { printf("no GPU: %s\n", reason.c_str()); return 1; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    const auto track = makeTrack({240, 60});
    const Size& size = kFrameSizes[0];
    for (const Design& design : designs()) {
        if (!only.empty() && design.slug != only) continue;
        std::string error;
        ProgramPtr program = compileProgram(design.slug, error);
        if (!program) { fail(design.slug + ": " + error); continue; }
        for (const bool reduced : {false, true}) {
            Player player(device, queue, program, size, true, track, design.slug, reduced && !design.nativeResolution ? 1.5f : kScale);
            player.setDesign(design);
            player.in.position = 97;
            player.run(reduced ? 90 : 180, true, reduced ? 30 : 60);
            player.run(reduced ? 45 : 90, false, reduced ? 30 : 60);
            savePng({stretched(player.target(), (size_t)size.w * 2, (size_t)size.h * 2)},
                    [folder stringByAppendingFormat:@"/%02d-%s-%s.png", design.number, design.slug.c_str(), reduced ? "reduced" : "high"]);
        }
    }
    return g_failures ? 1 : 0;
}

// Two things nobody sees until a shader or its approach.json is edited: a pass
// that settles too early, and a setting that a design's own bake overlooks.
// Settings of what has grown or moved until now: the picture rightly remembers them.
const char* const kRemembered[] = {"reference-beam ringSpeed", "plasmodium reach", "plasmodium prune", "plasmodium agents"};

int settling(const std::string& only) {
    std::string reason;
    id<MTLDevice> device = sharedDevice(&reason);
    if (!device) { printf("no GPU: %s\n", reason.c_str()); return 1; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    const auto track = makeTrack({240, 60});
    const Size sizes[] = {{4096, 60, "4096x60"}, {300, 40, "300x40"}}, one = {500, 60, "500x60"};   // the widest one bakes longest
    for (const Design& design : designs()) {
        if (!only.empty() && design.slug != only) continue;
        std::string error;
        ProgramPtr program = compileProgram(design.slug, error);
        if (!program) { fail(design.slug + ": " + error); continue; }
        for (const Size& size : sizes) @autoreleasepool {
            const std::string label = design.slug + " " + size.name + ", settled passes";
            Player all(device, queue, program, size, true, track, label), settled(device, queue, program, size, true, track, label);
            all.renderer().ignoreSettles(true);
            mustMatch(design, label, sequence(all, design), sequence(settled, design));
        }
        // Every setting: changed while it runs, or there from the start
        const auto last = [&](size_t index, int changeAt) {
            Player player(device, queue, program, one, true, track, design.slug + ", settings");
            player.setDesign(design);
            player.in.position = 60;
            if (changeAt > 0) player.run(changeAt, true);
            if (index < design.params.size()) {
                const DesignParam& p = design.params[index];
                player.in.params[index] = p.defaultValue - p.minValue > p.maxValue - p.defaultValue ? p.minValue : p.maxValue;
            }
            player.run(120 - changeAt, true);
            return shoot(player, "");
        };
        const Shot usual = last(kMaxParams, 0);
        for (size_t i = 0; i < design.params.size(); ++i) @autoreleasepool {
            const Shot from = last(i, 0), live = last(i, 20);
            const Difference effect = difference(usual, from), left = difference(from, live);
            const std::string name = design.slug + " " + design.params[i].name;
            const bool same = left.mean <= std::max(0.5, 0.15 * effect.mean) || (design.slug == "rhyme-vault" && left.coarse <= 1.5);
            if (same || std::find(std::begin(kRemembered), std::end(kRemembered), name) != std::end(kRemembered)) continue;
            char text[200];
            snprintf(text, sizeof(text), ": changed while running it ends %.2f levels from a start with it, which itself makes %.2f", left.mean, effect.mean);
            fail(name + text);
        }
        printf("%02d %s\n", design.number, design.slug.c_str());
        fflush(stdout);
    }
    return g_failures ? 1 : 0;
}

// GPU time a frame, without validation. The lowest of three medians: other work on the GPU only adds.
int timing(const std::string& only) {
    id<MTLDevice> device = sharedDevice();
    if (!device) { printf("no GPU\n"); return 1; }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    const auto track = makeTrack({240, 60});
    printf("GPU ms a frame, playing, at 2x: median (95th percentile)\n%-19s", "");
    for (const Size& size : kSizes) printf("%16s", size.name);
    printf("\n");
    for (const Design& design : designs()) {
        if (!only.empty() && design.slug != only) continue;
        std::string error;
        ProgramPtr program = compileProgram(design.slug, error);
        if (!program) { fail(design.slug + ": " + error); continue; }
        printf("%02d %-16s", design.number, design.slug.c_str());
        for (const Size& size : kSizes) {
            Player player(device, queue, program, size, true, track, design.slug);
            player.setDesign(design);
            player.in.position = 100;
            player.run(30, true);
            double median = 1e9, high = 1e9;
            for (int round = 0; round < 3; ++round) {
                player.gpuMs.clear();
                player.run(60, true);
                std::vector<double> ms = player.gpuMs;
                if (ms.empty()) break;
                std::sort(ms.begin(), ms.end());
                median = std::min(median, ms[ms.size() / 2]);
                high = std::min(high, ms[ms.size() * 95 / 100]);
            }
            printf("    %5.2f (%5.2f)", median, high);
        }
        printf("\n");
        // What a design builds when it starts: its slowest frame among the first 90, the lowest of three starts
        for (const Size& size : {Size{2000, 130, "2000x130"}, Size{4096, 366, "4096x366"}, Size{4096, 24, "4096x24"}}) {
            double slowest = 1e9, sum = 1e9;
            for (int start = 0; start < 3; ++start) {
                Player player(device, queue, program, size, true, track, design.slug);
                player.setDesign(design);
                player.in.position = 100;
                player.run(90, true);
                if (player.gpuMs.empty()) break;
                slowest = std::min(slowest, *std::max_element(player.gpuMs.begin(), player.gpuMs.end()));
                sum = std::min(sum, std::accumulate(player.gpuMs.begin(), player.gpuMs.end(), 0.0));
            }
            printf("   start at %s: slowest frame %.1f, first 90 together %.0f\n", size.name, slowest, sum);
        }
        fflush(stdout);
    }
    return g_failures ? 1 : 0;
}

// ---------- the view ----------

void spin(double seconds) {
    NSDate* end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) @autoreleasepool {
        NSEvent* event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
}

double footprintMB() {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return (double)info.phys_footprint / 1048576.0;
}

void expect(bool ok, const char* what) {
    if (ok) printf("ok   %s\n", what);
    else fail(what);
    fflush(stdout);
}

int viewCheck() {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    // The Mac's own screen when it has one, so the window's place doesn't
    // depend on which screen is in use
    NSScreen* shownOn = NSScreen.screens.firstObject;
    for (NSScreen* s in NSScreen.screens)
        if (CGDisplayIsBuiltin([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue])) shownOn = s;
    const NSRect screen = shownOn.visibleFrame;
    NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(screen) + 20, NSMinY(screen) + 20, 600, 80)
                                                   styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.level = NSFloatingWindowLevel;
    [window orderFrontRegardless];
    spin(0.3);
    if (!(window.occlusionState & NSWindowOcclusionStateVisible)) { printf("SKIP the window is not visible (locked screen?)\n"); return 2; }

    const auto track = makeTrack({240, 60}), other = makeTrack({30, 60});
    __block int frames = 0, failures = 0;
    __block NSString* message = nil;
    GpuWaveView* (^make)(NSRect) = ^(NSRect frame) {
        GpuWaveView* view = [[GpuWaveView alloc] initWithFrame:frame];
        view.liveData = ^BOOL(float* bands, float* stereo) {
            ++frames;
            fillLive(*track, 60, bands, stereo);
            return YES;
        };
        view.onFailure = ^(NSString* text) { ++failures; message = text; };
        [view setBackgroundColor:NSColor.blackColor waveColor:NSColor.systemBlueColor highlightColor:nil];
        return view;
    };

    @autoreleasepool {
        GpuWaveView* view = make(window.contentView.bounds);
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [window.contentView addSubview:view];
        spin(0.3);
        expect(!view.isTicking, "without design and track it shows the background and stops");
        expect([view hitTest:NSMakePoint(10, 10)] == nil, "the mouse goes through");

        [view setPosition:60 playing:YES];
        [view setFeatures:track];
        for (const Design& design : designs()) {        // every design draws
            [view setDesign:design.slug params:{}];
            spin(0.1);
            for (int i = 0; i < 40 && frames == 0; ++i) spin(0.05);
            frames = 0;
            spin(0.15);
            if (frames < 3) fail("view: " + design.slug + " drew " + std::to_string(frames) + " frames in 0.15 s");
        }
        frames = 0;
        spin(1.0);
        printf("     %d frames in a second\n", frames);
        const double hz = window.screen.maximumFramesPerSecond > 0 ? window.screen.maximumFramesPerSecond : 60;
        const double rate = hz / std::max(1.0, std::round(hz / 60));
        expect(frames >= rate * 0.67 && frames <= rate + 2, "about 60 frames a second, not more");

        // Reduced quality and back, playing
        CAMetalLayer* layer = (CAMetalLayer*)view.layer;
        const double backing = window.backingScaleFactor, lower = std::min(backing, 1.5);
        const auto drawsAt = [&](double scale) { return layer.drawableSize.width == std::floor(600 * scale) && layer.drawableSize.height == std::floor(80 * scale); };
        [view setDesign:"light-cone" params:{}];
        spin(0.5);
        view.reducedQuality = YES;
        spin(0.4);
        expect(drawsAt(lower), "reduced quality: at most 1.5 pixels a point at once");
        frames = 0;
        spin(1.0);
        printf("     %d frames in a second\n", frames);
        expect(frames >= rate * 0.33 && frames <= rate / 2 + 2, "reduced quality: half the frames");
        [view setDesign:"reference-beam" params:{}];
        spin(0.4);
        expect(drawsAt(backing), "reduced quality: a design in device pixels keeps them");
        [view setDesign:"light-cone" params:{}];
        spin(0.4);
        expect(drawsAt(lower), "reduced quality: and the next one does not");
        view.reducedQuality = NO;
        spin(0.4);
        frames = 0;
        spin(1.0);
        expect(drawsAt(backing) && frames >= rate * 0.67, "high quality again: all pixels, all frames");
        for (int i = 0; i < 40; ++i) {
            view.reducedQuality = !view.reducedQuality;
            spin(i % 4 ? 0.005 : 0.05);
        }
        spin(0.4);
        expect(drawsAt(backing) && failures == 0, "quality switched back and forth");

        [view seekFrom:60 to:200];
        [view seekFrom:60 to:200];
        spin(0.1);
        [view jumpTo:10];
        [view setMousePoint:NSMakePoint(100, 20)];
        spin(0.2);
        [view clearMouse];

        [view setPosition:12 playing:NO];
        spin(1.0);
        expect(view.isTicking, "paused: still settling after 1 s");
        spin(2.6);
        expect(!view.isTicking, "paused: at rest after 3 s");
        [view setMousePoint:NSMakePoint(200, 20)];
        expect(view.isTicking, "paused: the mouse wakes it");
        [view setPosition:12 playing:YES];
        spin(0.2);

        view.hidden = YES;
        expect(!view.isTicking, "hidden: stopped");
        view.hidden = NO;
        frames = 0;
        spin(0.3);
        expect(frames > 5, "shown again: draws");
        [window orderOut:nil];
        spin(0.3);
        expect(!view.isTicking, "window out: stopped");
        [window orderFrontRegardless];
        frames = 0;
        spin(0.4);
        expect(frames > 5, "window back: draws");

        const std::vector<Design>& all = designs();
        for (size_t i = 0; i < 120; ++i) {
            [view setDesign:all[(i * 7) % all.size()].slug params:{1, 1, 1}];
            [view setFeatures:i % 3 ? track : other];
            spin(i % 5 ? 0.004 : 0.03);
        }
        [view setFeatures:track];
        frames = 0;
        spin(0.5);
        expect(frames > 5 && failures == 0, "quick switches of design and track");
        for (int i = 0; i < 60; ++i) {
            [window setContentSize:NSMakeSize(100 + i * 37 % 1100, 20 + i * 23 % 180)];
            spin(i % 6 ? 0.008 : 0.13);
        }
        [window setContentSize:NSMakeSize(1, 1)];
        spin(0.2);
        [window setContentSize:NSMakeSize(600, 80)];
        frames = 0;
        spin(0.5);
        expect(frames > 5 && failures == 0, "resizing");

        [view setDesign:"no-such-design" params:{}];
        spin(0.3);
        expect(failures == 1 && message.length > 0 && !view.isTicking, "an unknown design is reported once and the view stops");
        [view setDesign:all[0].slug params:{}];
        frames = 0;
        spin(0.4);
        expect(frames > 5, "and the next design draws again");
        [view setFeatures:nullptr];
        spin(0.2);
        expect(!view.isTicking, "no track: background, stopped");
        [view setFeatures:track];
        spin(0.1);
        [view shutdown];
        frames = 0;
        spin(0.2);
        expect(frames == 0 && !view.isTicking, "shut down: stopped");
        [view removeFromSuperview];
    }

    // Views that go away with frames in flight
    static int alive = 0;
    const auto cycle = [&](int i) {
        @autoreleasepool {
            GpuWaveView* view = make(NSMakeRect(0, 0, 600, 80));
            [view setPosition:60 playing:YES];
            [view setFeatures:track];
            [view setDesign:designs()[(size_t)i % designs().size()].slug params:{}];
            [window.contentView addSubview:view];
            spin(0.02 + 0.007 * (i % 6));
            __weak GpuWaveView* weak = view;
            [view removeFromSuperview];
            view = nil;
            dispatch_async(dispatch_get_main_queue(), ^{ alive += weak != nil; });
        }
        spin(0.005);
    };
    failures = 0;
    for (int i = 0; i < 60; ++i) cycle(i);
    spin(1.0);
    const double before = footprintMB();
    for (int i = 0; i < 120; ++i) cycle(i);
    spin(1.0);
    const double after = footprintMB();
    printf("     memory %.0f MB after 60 views, %.0f MB after 180; %d alive\n", before, after, alive);
    expect(alive == 0, "every view was deallocated");
    expect(after - before < 40, "memory stays level");
    expect(failures == 0, "no failure on the way");
    [window close];
    return g_failures ? 1 : 0;
}

}  // namespace

int main(int argc, char** argv) {
    @autoreleasepool {
        const std::string mode = argc > 1 ? argv[1] : "check";
        NSString* png = nil;
        std::string only;
        const bool pictures = mode == "frames" || mode == "compare" || mode == "quality";
        for (int i = pictures ? 3 : 2; i + 1 < argc; i += 2) {
            const std::string option = argv[i];
            if (option == "--png") png = @(argv[i + 1]);
            else if (option == "--only") only = argv[i + 1];
        }
        int result = 1;
        if (mode == "check") result = check(png, only);
        else if (mode == "time") result = timing(only);
        else if (mode == "view") result = viewCheck();
        else if (mode == "settle") result = settling(only);
        else if (mode == "quality" && argc > 2) result = qualities(@(argv[2]), only);
        else if (pictures && argc > 2) result = frames(@(argv[2]), mode == "compare", only);
        else printf("usage: GpuEngineRender check|settle|time|view [--png folder] [--only slug] | frames|compare|quality folder [--only slug]\n");
        if (g_failures) printf("%d failures\n", g_failures);
        return result;
    }
}
