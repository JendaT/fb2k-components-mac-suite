//
//  ViewReferenceTests.mm
//  foo_wave_seekbar_mac
//
//  The real view against what it drew and how it read its settings when
//  Tests/fixtures/reference was recorded: an image of every style in every
//  channel mode, every cursor effect, the overlays, scales and zoom, and the
//  state each stored setting value gives. The track is a recorded analysis
//  (core's SyntheticTrack.h), the clock stands still, foobar2000 is FakeHost.h.
//
//  On the macOS the images were recorded on (system.txt) every pixel must be
//  equal. On another one antialiasing may differ a little, so every tile of
//  8x8 pixels may differ by a small mean. The mean of a whole image wouldn't
//  do: a missing effect changes it by less than 0.4. An image that differs is
//  written to build/tests/reference-actual.
//
//  WAVESEEK_RECORD=1 build/tests/ViewReferenceTests records anew. Only for a
//  change of the looks that is meant, or for a macOS that draws differently;
//  then from a commit that passed on the old one.
//
// TEST_SDK: yes
// TEST_DEPS: src/UI/SeekbarPainter.mm ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm ../../shared/mac/MacText.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -framework Accelerate -framework ImageIO -lz
//

#include "ReferenceView.h"

namespace {

namespace config = waveform_config;

bool g_record = false;
bool g_sameSystem = false;

NSString *referencePath(NSString *name) {
    NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
    return [[here stringByAppendingPathComponent:@"fixtures/reference"] stringByAppendingPathComponent:name];
}

// The analysis of SyntheticTrack.h, recorded beside core's tests
NSData *analysisFixture(NSString *name) {
    NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
    return [NSData dataWithContentsOfFile:[[here stringByAppendingPathComponent:@"../../../core/wave_seekbar/tests/fixtures"]
                                              stringByAppendingPathComponent:name]];
}

std::string readText(NSString *name) {
    NSString *text = [NSString stringWithContentsOfFile:referencePath(name) encoding:NSUTF8StringEncoding error:nil];
    return text ? text.UTF8String : "";
}

void compareText(NSString *name, const std::string &text) {
    if (g_record) {
        [@(text.c_str()) writeToFile:referencePath(name) atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    // Line by line, so a failure names the setting
    const std::string recorded = readText(name);
    NSArray<NSString *> *a = [@(text.c_str()) componentsSeparatedByString:@"\n"];
    NSArray<NSString *> *b = [@(recorded.c_str()) componentsSeparatedByString:@"\n"];
    CHECK(a.count == b.count && a.count > 1, "as many lines as recorded");
    for (NSUInteger i = 0; i < std::min(a.count, b.count); ++i) {
        CHECK([a[i] isEqualToString:b[i]],
              ([NSString stringWithFormat:@"%@: got '%@', recorded '%@'", name, a[i], b[i]].UTF8String));
    }
}

// MARK: - Settings

void resetStore() {
    fakehost::store.values.clear();
}

void store(const char *key, int64_t value) {
    config::settingsStore().setInt(key, value);
}

// The recorded lines name some keys without the component's prefix
std::string shortKey(const char *key) {
    const std::string full = key, prefix = "foo_wave_seekbar.";
    CHECK(full.compare(0, prefix.size(), prefix) == 0, key);
    return full.substr(prefix.size());
}

// What the settings decide, by the names it was recorded with
std::vector<std::string> stateOf(ReferenceView *view) {
    const config::SeekbarSettings &s = [view scene].options();
    const double text = s.textSize;
    const std::pair<const char *, double> values[] = {
        { "style", s.style }, { "mono", s.mono }, { "split", s.split }, { "shadePlayedPortion", s.shadePlayed },
        { "playedDimming", s.playedDimming }, { "cursorEffect", s.cursorEffect }, { "bpmSync", s.bpmSync },
        { "showCursorTime", s.cursorTime }, { "gradientBands", s.gradientBands }, { "tintStrength", s.bodyTintStrength },
        { "showReadout", s.hoverReadout }, { "readoutPosition", s.readoutPosition }, { "summaryMode", s.summaryMode },
        { "showClipMarkers", s.clipMarkers }, { "clipMarkerOpacity", s.clipMarkerOpacity }, { "textScale", text / 10.0 },
        { "showTimeRuler", s.timeRuler }, { "showLevelScale", s.levelScale }, { "glassBackground", s.glassBackground },
        { "zoomEnabled", s.zoomEnabled }, { "phraseMarkers", s.phraseMarkers }, { "phraseLength", s.phraseLength },
        { "phraseBreakColours", s.phraseBreakColours }, { "phraseFollowGrid", s.phraseFollowGrid },
        { "controlsMode", s.controlsMode }, { "followMode", s.zoomFollow }, { "beatSize", [view scene].mixer().beatSize() },
        { "snapToBeat", [view scene].mixer().snap() },
        { "overlayFont", text }, { "overlayBoldFont", text }, { "chipFont", text },
    };
    std::vector<std::string> out;
    char line[96];
    for (const auto &[name, value] : values) {
        std::snprintf(line, sizeof line, "%s=%.9g", name, value);
        out.push_back(line);
    }
    std::snprintf(line, sizeof line, "waveform=%08X", [view scene].colours().wave);
    out.push_back(line);
    std::snprintf(line, sizeof line, "background=%08X", [view scene].colours().background);
    out.push_back(line);
    return out;
}

ReferenceView *makeView(CGFloat width, CGFloat height, CGFloat scale, bool dark) {
    ReferenceView *view = [[ReferenceView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    view.screenScale = scale;
    view.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [view scene].reloadColours();
    return view;
}

std::string joined(const std::vector<std::string> &parts) {
    std::string out;
    for (const std::string &p : parts) out += (out.empty() ? "" : " ") + p;
    return out;
}

void testSettings() {
    TEST_CASE("settings");
    std::string text;
    auto line = [&](const std::string &s) { text += s + "\n"; };

    // Keys and defaults, in the order the view asks for them
    resetStore();
    fakehost::store.reads.clear();
    ReferenceView *light = makeView(320, 96, 1, false);
    ReferenceView *dark = makeView(320, 96, 1, true);
    line("# keys the view reads, with their defaults");
    std::vector<std::pair<std::string, int64_t>> read = fakehost::store.reads;
    for (const auto &[key, def] : read) line(key + " " + std::to_string(def));
    line("# state without stored settings");
    line("light " + joined(stateOf(light)));
    line("dark " + joined(stateOf(dark)));

    // Each key alone, with values inside and outside its range
    line("# what a stored value changes");
    const std::vector<std::string> normal = stateOf(dark);
    const int64_t values[] = { INT64_MIN, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15, 16, 19, 20, 24, 32, 33,
                               67, 99, 100, 101, 1LL << 32, (1LL << 32) + 1, INT64_MAX };
    for (const auto &[key, def] : read) {
        if (key.find("color_") != std::string::npos) continue;
        for (int64_t value : values) {
            resetStore();
            fakehost::store.values[key] = value;
            [dark reloadSettings];
            const std::vector<std::string> state = stateOf(dark);
            std::vector<std::string> changed;
            for (size_t i = 0; i < state.size(); ++i) {
                if (state[i] != normal[i]) changed.push_back(state[i]);
            }
            line(key + "=" + std::to_string(value) + ": " + joined(changed));
        }
    }

    // Colours, and the settings that other files read
    line("# colours");
    for (const char *key : { config::kKeyWaveColorLight, config::kKeyBgColorLight, config::kKeyWaveColorDark,
                             config::kKeyBgColorDark }) {
        resetStore();
        store(key, 0x80123456);
        [light reloadSettings];
        [dark reloadSettings];
        const std::vector<std::string> l = stateOf(light), d = stateOf(dark);   // the colours come last
        line(shortKey(key) + " light " + joined({ l.end() - 2, l.end() }) + " dark " + joined({ d.end() - 2, d.end() }));
    }
    line("# defaults of the other settings");
    const std::pair<const char *, int64_t> others[] = {
        { config::kKeyColorMode, config::kDefaultColorMode },
        { config::kKeyMixerOutputBufferMs, config::kDefaultMixerOutputBufferMs },
        { config::kKeyCacheSizeMB, config::kDefaultCacheSizeMB },
        { config::kKeyCacheRetentionDays, config::kDefaultCacheRetentionDays },
        { config::kKeyZoomDetail, config::kDefaultZoomDetail },
        { config::kKeyLockRelative, config::kDefaultLockRelative },
        { config::kKeyLockWidth, 0 }, { config::kKeyLockHeight, 0 }, { config::kKeyLockedWidth, 0 },
        { config::kKeyLockedHeight, 0 }, { config::kKeyLockedWidthShare, 0 }, { config::kKeyLockedHeightShare, 0 },
        { config::kKeyMixerSavedBufferMs, 0 }, { config::kKeyGridMode, 0 },
    };
    for (const auto &[key, def] : others) line(shortKey(key) + " " + std::to_string(def));
    line("# cursor effects: stored, drawn, animates, syncs");
    for (int stored = -1; stored <= 11; ++stored) {
        const int e = config::cursorEffectFromStored(stored);
        line(std::to_string(stored) + " " + std::to_string(e) + " " + std::to_string(config::cursorEffectAnimates(e))
             + " " + std::to_string(config::cursorEffectSyncsToBeat(e)));
    }

    line("# themes: what choosing one stores, and the one found again");
    for (int i = -1; i <= config::kThemeCount; ++i) {
        resetStore();
        config::applyTheme(config::settingsStore(), i);
        std::string stored = i >= 0 && i < config::kThemeCount ? config::kThemes[i].name : "-";
        for (const auto &[key, value] : fakehost::store.values) stored += " " + key + "=" + std::to_string(value);
        line(std::to_string(i) + " " + stored + " found " + std::to_string(config::matchingTheme(config::settingsStore())));
    }
    std::string order;
    for (int i : config::kThemeMenuOrder) order += " " + std::to_string(i);
    line("menu" + order);
    compareText(@"settings.txt", text);
    resetStore();
}

// MARK: - Images

struct Pixels {
    size_t width = 0, height = 0;
    std::vector<uint8_t> rgb;
};

Pixels pixelsOf(CGImageRef image) {
    Pixels p;
    if (!image || CGImageGetBitsPerComponent(image) != 8) return p;
    const size_t step = CGImageGetBitsPerPixel(image) / 8, stride = CGImageGetBytesPerRow(image);
    if (step < 3) return p;
    p.width = CGImageGetWidth(image);
    p.height = CGImageGetHeight(image);
    NSData *data = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    const auto *bytes = (const uint8_t *)data.bytes;
    p.rgb.reserve(p.width * p.height * 3);
    for (size_t y = 0; y < p.height; ++y) {
        for (size_t x = 0; x < p.width; ++x) p.rgb.insert(p.rgb.end(), bytes + y * stride + x * step, bytes + y * stride + x * step + 3);
    }
    return p;
}

CGImageRef newImageOf(ReferenceView *view, int frames) {
    const CGFloat scale = view.screenScale;
    const size_t w = (size_t)std::lround(view.bounds.size.width * scale), h = (size_t)std::lround(view.bounds.size.height * scale);
    CGImageRef image = NULL;
    for (int f = 0; f < frames; ++f) {
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, space,
                                                 (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        // Shows through where the view fills nothing
        CGContextSetRGBFillColor(ctx, 0.25, 0.3, 0.45, 1.0);
        CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
        CGContextScaleCTM(ctx, scale, scale);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
        [view.appearance performAsCurrentDrawingAppearance:^{ [view drawRect:view.bounds]; }];
        [NSGraphicsContext restoreGraphicsState];
        CGImageRelease(image);
        image = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        g_now += 1.0 / 60.0;
    }
    return image;
}

void writePng(CGImageRef image, NSString *path) {
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                                CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(out, image, NULL);
    CGImageDestinationFinalize(out);
    CFRelease(out);
}

int g_images = 0;
std::vector<std::pair<std::string, Pixels>> g_references;

// The most a tile may differ on another system. The two references that are
// most alike differ by 13.2 in one (testReferencesDiffer).
constexpr double kTileLimit = 4.0;
constexpr size_t kTile = 8;

struct Difference {
    size_t values = 0, worst = 0;
    double tile = 0.0;      // the largest mean of a tile
};

// Of two images of one size
Difference differenceOf(const Pixels &a, const Pixels &b) {
    Difference out;
    for (size_t top = 0; top < a.height; top += kTile) {
        for (size_t left = 0; left < a.width; left += kTile) {
            const size_t bottom = std::min(a.height, top + kTile), right = std::min(a.width, left + kTile);
            size_t sum = 0;
            for (size_t y = top; y < bottom; ++y) {
                for (size_t i = (y * a.width + left) * 3; i < (y * a.width + right) * 3; ++i) {
                    const size_t d = (size_t)std::abs((int)a.rgb[i] - (int)b.rgb[i]);
                    out.values += d > 0;
                    out.worst = std::max(out.worst, d);
                    sum += d;
                }
            }
            out.tile = std::max(out.tile, (double)sum / (double)((bottom - top) * (right - left) * 3));
        }
    }
    return out;
}

bool passes(const Difference &d, bool sameSystem) {
    return sameSystem ? d.values == 0 : d.tile <= kTileLimit;
}

// Draws `frames` frames, 1/60 s apart, and compares the last
void compare(const std::string &name, ReferenceView *view, int frames = 1) {
    TEST_CASE("image " + name);
    g_images++;
    g_now = 1000.0;
    CGImageRef image = newImageOf(view, frames);
    NSString *file = [@(name.c_str()) stringByAppendingString:@".png"];
    if (g_record) writePng(image, referencePath(file));

    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:referencePath(file)], NULL);
    CGImageRef recorded = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    const Pixels a = pixelsOf(image), b = pixelsOf(recorded);
    CHECK(!a.rgb.empty() && a.width == b.width && a.height == b.height, "recorded at this size");
    if (a.rgb.size() == b.rgb.size() && !a.rgb.empty()) {
        const Difference d = differenceOf(a, b);
        const bool ok = passes(d, g_sameSystem);
        char what[160];
        std::snprintf(what, sizeof what, "%zu of %zu values differ, by up to %zu, a tile by %.3f on average", d.values,
                      a.rgb.size(), d.worst, d.tile);
        CHECK(ok, what);
        if (!ok) {
            NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
            writePng(image, [[here stringByAppendingPathComponent:@"../build/tests/reference-actual"]
                                stringByAppendingPathComponent:file]);
        }
    }
    g_references.emplace_back(name, b);
    CGImageRelease(recorded);
    if (source) CFRelease(source);
    CGImageRelease(image);
}

// Another system's limit must still tell any two of the images apart, or a
// style or effect that draws like another one would pass there
void testReferencesDiffer() {
    TEST_CASE("references differ");
    int pairs = 0;
    for (size_t i = 0; i < g_references.size(); ++i) {
        for (size_t j = i + 1; j < g_references.size(); ++j) {
            const auto &[nameA, a] = g_references[i];
            const auto &[nameB, b] = g_references[j];
            if (a.width != b.width || a.height != b.height || a.rgb.empty()) continue;
            pairs++;
            const Difference d = differenceOf(a, b);
            CHECK(!passes(d, false), (nameA + " and " + nameB + " differ by only " + std::to_string(d.tile)).c_str());
        }
    }
    CHECK(pairs == 572, ("every pair of one size compared: " + std::to_string(pairs)).c_str());
}

// Two minutes of beats in one: 120 a minute, a phrase of each state
waveseek::PhraseGrid testGrid() {
    waveseek::PhraseGrid g;
    g.summary.bpm = 120.0;
    g.summary.anchor_seconds = 0.25;
    g.summary.tempo_strength = 0.9f;
    g.summary.bar_phase = 0;
    g.summary.phrase_phase_bars = 0;
    g.summary.phrase_confidence = 0.8f;
    g.summary.source = jl_beatgrid_source_classic;
    for (int bar = 0; bar < 29; ++bar) {
        jl_bar_stat s{ 0, 4, 64, 0 };
        switch (bar / 4) {
            case 0: s = { 0, 0, 0, 0 }; break;                      // no pulse
            case 2: s = { 14, 3, 64, 0 }; break;                    // drifting
            case 3: s = { 60, 1, 64, 0 }; break;                    // broken
            case 5: if (bar == 21) s.flags = jl_bar_region_start; break;
        }
        g.bars.push_back(s);
    }
    return g;
}

struct Track {
    WaveformData data, mono;
    WaveformDetail detail;
    waveseek::PhraseGrid grid = testGrid();
};

ReferenceView *playing(const Track &track, CGFloat width, CGFloat height, CGFloat scale = 1, bool dark = true) {
    g_now = 1000.0;
    ReferenceView *view = makeView(width, height, scale, dark);
    view.waveformData = &track.data;
    view.trackDuration = track.data.duration;
    view.playing = YES;
    view.playbackPosition = 0.4;
    return view;
}

void testImages(const Track &track) {
    // Styles by channel mode, without scales
    const char *const styles[] = { "solid", "heatmap", "rainbow", "layered", "twotone", "glow", "heat" };
    const char *const channels[] = { "stereo", "mono", "split" };
    for (int s = 0; s < config::StyleCount; ++s) {
        for (int c = 0; c < config::ChannelModeCount; ++c) {
            resetStore();
            store(config::kKeyWaveformStyle, s);
            store(config::kKeyDisplayMode, c);
            store(config::kKeyLevelScale, 0);
            compare(std::string("style-") + styles[s] + "-" + channels[c], playing(track, 240, 72));
        }
        // A track with one channel
        resetStore();
        store(config::kKeyWaveformStyle, s);
        store(config::kKeyLevelScale, 0);
        ReferenceView *view = playing(track, 160, 60);
        view.waveformData = &track.mono;
        compare(std::string("onechannel-") + styles[s], view);
    }

    // What changes a style's colours: bands, tint, theme, appearance, glass
    resetStore();
    store(config::kKeyLevelScale, 0);
    store(config::kKeyWaveformStyle, config::StyleSolid);
    store(config::kKeyGradientBands, 0);
    compare("solid-flat", playing(track, 160, 60));
    store(config::kKeyGradientBands, 32);
    compare("solid-32", playing(track, 160, 60));
    store(config::kKeyWaveformStyle, config::StyleLayered);
    for (int tint : { config::BodyTintSubtle, config::BodyTintStrong }) {
        store(config::kKeyBodyTint, tint);
        compare("layered-tint-" + std::to_string(tint), playing(track, 160, 60));
    }
    resetStore();
    store(config::kKeyLevelScale, 0);
    config::applyTheme(config::settingsStore(), 12);
    compare("theme-amber-dark", playing(track, 160, 60));
    compare("theme-amber-light", playing(track, 160, 60, 1, false));
    store(config::kKeyGlassBackground, 1);
    compare("glass", playing(track, 160, 60));

    // Cursor effects: the fire's and the sparks' state builds up over frames
    const char *const effects[] = { "none", "gradient", "glow", "scanline", "pulse", "", "shimmer", "particles",
                                    "firewall", "earthcrusher" };
    for (int e = 0; e < config::CursorEffectCount; ++e) {
        if (e == config::CursorEffectTrail) continue;
        resetStore();
        store(config::kKeyLevelScale, 0);
        store(config::kKeyCursorEffect, e);
        store(config::kKeyPlayedDimming, 60);
        compare(std::string("effect-") + effects[e], playing(track, 200, 80), 30);
        if (!config::cursorEffectAnimates(e)) continue;
        // On the beat grid
        store(config::kKeyBpmSync, 1);
        ReferenceView *view = playing(track, 160, 60);
        view.phraseGrid = &track.grid;
        compare(std::string("effect-") + effects[e] + "-beat", view, 10);
    }
    resetStore();
    store(config::kKeyLevelScale, 0);
    store(config::kKeyCursorEffect, config::CursorEffectGlow);
    store(config::kKeyBpmSync, 1);
    ReferenceView *tagged = playing(track, 160, 60);
    tagged.trackBpm = 174.0;
    compare("effect-glow-tag", tagged, 10);

    // Scales, the time chip, phrase markers
    resetStore();
    store(config::kKeyTimeRuler, 1);
    store(config::kKeyCursorTime, 1);
    compare("scales-linear", playing(track, 360, 120));
    store(config::kKeyWaveformStyle, config::StyleLayered);
    store(config::kKeyTextSize, 10);
    store(config::kKeyPhraseMarkers, 1);
    store(config::kKeyPhraseLength, 16);
    ReferenceView *phrases = playing(track, 360, 120);
    phrases.phraseGrid = &track.grid;
    compare("scales-layered-phrases", phrases);
    store(config::kKeyPhraseBreakColours, 0);
    phrases = playing(track, 320, 96, 1, false);
    phrases.phraseGrid = &track.grid;
    compare("phrases-neutral-light", phrases);

    // Under the mouse: readout and summary, then the bar
    resetStore();
    store(config::kKeyControlsMode, config::ControlsAnalytics);
    store(config::kKeySummaryMode, config::SummaryAlways);
    store(config::kKeyTextSize, 10);
    ReferenceView *hovered = playing(track, 440, 150);
    compare("summary", hovered);
    [hovered mouseEntered:eventAt(180, 90)];
    compare("readout", hovered);
    [hovered mouseMoved:eventAt(370, 90)];
    compare("readout-right", hovered);
    store(config::kKeyReadoutPosition, config::ReadoutBottomRight);
    [hovered reloadSettings];
    compare("readout-bottom", hovered);
    resetStore();
    store(config::kKeyControlsMode, config::ControlsMixer);
    // Snap draws in the system's accent colour, which is the user's
    store(config::kKeySnapToBeat, 0);
    ReferenceView *mixer = playing(track, 480, 90);
    mixer.phraseGrid = &track.grid;
    [mixer mouseEntered:eventAt(200, 60)];
    compare("mixer-bar", mixer);
    store(config::kKeySnapToBeat, 1);

    // Zoomed: columns finer than the analysis, with and without the detail
    resetStore();
    store(config::kKeyWaveformStyle, config::StyleLayered);
    store(config::kKeyLevelScale, 0);
    for (bool detail : { false, true }) {
        ReferenceView *view = playing(track, 240, 72);
        if (detail) view.waveformDetail = &track.detail;
        FakeEvent *pinch = (FakeEvent *)eventAt(96, 40);
        pinch.magnification = 3.0;
        [view magnifyWithEvent:(NSEvent *)pinch];
        compare(detail ? "zoom-detail" : "zoom", view);
        CHECK(view.zoomFactor > 1.0, "zoomed in");
    }
    store(config::kKeyZoomFollow, config::FollowCentre);
    store(config::kKeyWaveformStyle, config::StyleRainbow);
    ReferenceView *centred = playing(track, 240, 72);
    centred.playbackPosition = 0.02;
    FakeEvent *wheel = (FakeEvent *)eventAt(100, 40);
    wheel.scrollingDeltaY = 8.0;
    [centred scrollWheel:(NSEvent *)wheel];
    g_now += 1.0;
    compare("zoom-centred", centred);

    // Two pixels a point
    for (int style : { config::StyleSolid, config::StyleLayered, config::StyleTwoTone }) {
        resetStore();
        store(config::kKeyWaveformStyle, style);
        store(config::kKeyLevelScale, 0);
        compare(std::string("retina-") + styles[style], playing(track, 120, 60, 2));
    }

    // The loop and the line Snap jumps to. The loop is set in a wide view; in a
    // narrow one the bar is the cog alone, without the user's accent colour
    resetStore();
    store(config::kKeyControlsMode, config::ControlsMixer);
    store(config::kKeySnapToBeat, 1);
    store(config::kKeyBeatSize, 16);
    store(config::kKeyLevelScale, 0);
    ReferenceView *loop = playing(track, 600, 90);
    waveseek::PhraseGrid steady = testGrid();
    steady.bars.assign(29, jl_bar_stat{ 0, 4, 64, 0 });
    loop.phraseGrid = &steady;
    [loop mouseMoved:eventAt(530, 14)];     // on Loop
    [loop mouseDown:eventAt(530, 14)];
    [loop mouseUp:eventAt(530, 14)];
    CHECK([loop scene].mixer().loop().active(), "a loop is set");
    [loop mouseExited:eventAt(0, 0)];
    [loop setFrameSize:NSMakeSize(150, 90)];
    compare("loop", loop);
    [loop mouseEntered:eventAt(40, 70)];
    compare("loop-snap-line", loop);
    loop.phraseGrid = nullptr;
    store(config::kKeySnapToBeat, 0);
    for (const auto &[width, name] : { std::pair{ 380.0, "mixer-bar-380" }, { 280.0, "mixer-bar-280" }, { 210.0, "mixer-bar-210" } }) {
        ReferenceView *view = playing(track, width, 64);
        view.phraseGrid = &track.grid;
        [view mouseEntered:eventAt(20, 50)];
        compare(name, view);
    }

    // The time chip has no room on its usual side
    resetStore();
    store(config::kKeyCursorTime, 1);
    ReferenceView *late = playing(track, 300, 70);
    late.playbackPosition = 0.97;
    compare("chip-late", late);

    // Zoomed: ruler, scales, the way back and its hover, phrases in the readout
    resetStore();
    store(config::kKeyControlsMode, config::ControlsAnalytics);
    store(config::kKeySummaryMode, config::SummaryOff);
    store(config::kKeyTimeRuler, 1);
    store(config::kKeyPhraseMarkers, 1);
    store(config::kKeyDisplayMode, config::ChannelsSplit);
    store(config::kKeyWaveformStyle, config::StyleLayered);
    ReferenceView *zoomed = playing(track, 420, 140);
    zoomed.phraseGrid = &track.grid;
    FakeEvent *closer = (FakeEvent *)eventAt(170, 70);
    closer.magnification = 1.4;
    [zoomed magnifyWithEvent:(NSEvent *)closer];
    g_now += 1.0;
    [zoomed mouseEntered:eventAt(120, 80)];
    compare("zoom-readout", zoomed);
    [zoomed mouseMoved:eventAt(372, 28)];
    compare("zoom-reset", zoomed);

    // Too low for the readout's usual place
    resetStore();
    store(config::kKeyControlsMode, config::ControlsAnalytics);
    store(config::kKeySummaryMode, config::SummaryAlways);
    for (CGFloat height : { 30.0, 46.0, 84.0 }) {
        ReferenceView *low = playing(track, 380, height);
        [low mouseEntered:eventAt(90, height / 2)];
        compare("readout-low-" + std::to_string((int)height), low);
    }

    // While the view is being resized the drawn waveform is stretched
    resetStore();
    store(config::kKeyLevelScale, 0);
    ReferenceView *sized = playing(track, 200, 64);
    CGImageRelease(newImageOf(sized, 1));
    sized.resizing = YES;
    [sized setFrameSize:NSMakeSize(310, 78)];
    compare("resizing", sized);
    sized.resizing = NO;
    [sized viewDidEndLiveResize];
    compare("resized", sized);

    // Effects on a light background and in part of the track
    for (int e : { config::CursorEffectGradient, config::CursorEffectScanline, config::CursorEffectShimmer,
                   config::CursorEffectParticles, config::CursorEffectFirewall, config::CursorEffectEarthcrusher }) {
        resetStore();
        store(config::kKeyLevelScale, 0);
        store(config::kKeyCursorEffect, e);
        ReferenceView *view = playing(track, 190, 58, 1, false);
        FakeEvent *in = (FakeEvent *)eventAt(76, 30);
        in.magnification = 1.0;
        [view magnifyWithEvent:(NSEvent *)in];
        compare(std::string("effect-") + effects[e] + "-light-zoom", view, 12);
    }

    // Translucent colours on glass
    resetStore();
    store(config::kKeyGlassBackground, 1);
    store(config::kKeyBgColorDark, 0x60204060);
    store(config::kKeyWaveColorDark, 0xA0FFC040);
    store(config::kKeyWaveformStyle, config::StyleSolid);
    compare("glass-translucent", playing(track, 170, 66));

    // Hosts and empty views
    resetStore();
    ReferenceView *bar = playing(track, 320, 44);
    [bar setHostPresentation:waveseek::presentationFor(jl::HostSlot::Bar)];
    compare("host-bar", bar);
    ReferenceView *top = playing(track, 320, 120);
    [top setHostPresentation:waveseek::presentationFor(jl::HostSlot::Top)];
    compare("host-top", top);
    ReferenceView *empty = makeView(200, 60, 1, true);
    compare("empty", empty);
    empty.analyzing = YES;
    compare("analyzing", empty);
    resetStore();
}

// The recorded analysis; recorded with the analyzer when asked to
Track loadTrack() {
    Track t;
    NSData *data = analysisFixture(@"waveform.bin");
    NSData *detail = analysisFixture(@"detail.bin");
    const auto w = WaveformData::decompress((const uint8_t *)data.bytes, data.length);
    const auto d = WaveformDetail::decompress((const uint8_t *)detail.bytes, detail.length);
    CHECK(w && d, "the recorded analysis reads");
    if (!w || !d) return t;
    t.data = *w;
    t.detail = *d;
    CHECK(t.detail.matches(t.data), "the detail belongs to it");
    // One channel of it
    t.mono = t.data;
    t.mono.channelCount = 1;
    t.mono.blockMin[1].clear();
    t.mono.blockMax[1].clear();
    t.mono.blockRms[1].clear();
    t.mono.hopKms[1].clear();
    t.mono.hopMs[1].clear();
    t.mono.hopLR.clear();
    CHECK(t.mono.isValid(), "as a track with one channel");
    return t;
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        fakeservices::clock = std::make_shared<StandingClock>();
        g_record = getenv("WAVESEEK_RECORD") != nullptr;
        const NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
#if defined(__arm64__)
        const char *processor = "arm64";
#else
        const char *processor = "x86_64";
#endif
        NSString *system = [NSString stringWithFormat:@"macOS %ld.%ld %s\n", (long)os.majorVersion, (long)os.minorVersion, processor];
        if (g_record) [system writeToFile:referencePath(@"system.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
        g_sameSystem = readText(@"system.txt") == system.UTF8String;
        if (!g_sameSystem) printf("Images compared with a tolerance: they were recorded on %s", readText(@"system.txt").c_str());

        const Track track = loadTrack();
        testSettings();
        const int before = testsupport::g_failures;
        if (track.data.isValid()) testImages(track);
        if (!g_sameSystem && testsupport::g_failures > before) {
            printf("This system isn't the recorded one. If a commit that passed there fails here too, record again "
                   "from that commit with WAVESEEK_RECORD=1.\n");
        }
        testReferencesDiffer();
        TEST_CASE("coverage");
        CHECK(g_images == 90, ("every image compared: " + std::to_string(g_images)).c_str());
    }
    return testsupport::summarize("ViewReferenceTests");
}
