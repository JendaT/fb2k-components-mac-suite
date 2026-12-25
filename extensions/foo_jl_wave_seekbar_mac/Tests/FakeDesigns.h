//
//  FakeDesigns.h
//  foo_wave_seekbar_mac
//
//  The GPU designs without a GPU: three designs, and a GpuWaveView that only
//  notes what it is told. In place of GpuEngine.mm, GpuWaveView.mm and core's
//  DesignTable.cpp and LiveData.cpp; one file per program includes it.
//

#pragma once

#include "../src/UI/GpuEngine.h"
#include "../src/UI/GpuWaveView.h"
#include "wave_seekbar/fb2k/LiveData.h"

#include <functional>
#include <string>

namespace fakedesigns {
inline std::function<void(const std::string &)> note = [](const std::string &) {};
inline bool noGpu = false;
inline int audio = 0;               // LiveData alive

template <class... A> void notef(const char *format, A... a) {
    char text[300];
    std::snprintf(text, sizeof text, format, a...);
    note(text);
}
}  // namespace fakedesigns

JL_COMPONENT_BEGIN(wave_seekbar)

std::span<const DesignSource> designSources() {
    static constexpr DesignSource kSources[] = {
        { 3, "ripple", R"({"title":"Ripple","tagline":"Rings on dark water.","category":"Light",
            "params":[{"name":"depth","label":"Depth","min":0,"max":5,"default":1}]})", false, true, true, false, false },
        { 21, "moon", R"({"title":"Hollow Moon","tagline":"A moon with its core removed, lit from inside by what plays now.","category":"Cosmos",
            "params":[{"name":"tilt","label":"Tilt of the whole orbit against the listener","min":-90,"max":90,"default":12.5},
                      {"name":"glow","label":"Glow","min":0,"max":1,"default":0.1},
                      {"name":"grain","label":"Grain","min":0,"max":0.125,"default":0.0625}]})", true, true, false, false, false },
        { 24, "dawn", R"({"title":"Dawn","tagline":"A horizon.","category":"Cosmos","nativeResolution":true})", false, false, false, false, false },
    };
    return kSources;
}
id<MTLDevice> sharedDevice(std::string *reason) {
    if (fakedesigns::noGpu && reason) *reason = "too old";
    return fakedesigns::noGpu ? nil : (id<MTLDevice>)[NSObject new];
}
void compileProgramAsync(const std::string &slug, std::function<bool()>, std::function<void(CompiledDesignPtr, const std::string &)>) {
    fakedesigns::notef("  design: compile %s", slug.c_str());
}

struct LiveData::State {};
LiveData::LiveData() { ++fakedesigns::audio; }
LiveData::~LiveData() { --fakedesigns::audio; }
bool LiveData::read(float *, float *) { return true; }
void LiveData::release() { fakedesigns::note("  design: audio released"); }
void LiveData::shutdown() { fakedesigns::note("  design: audio shut down"); }

JL_COMPONENT_END

@implementation GpuWaveView
// What an owner repeats says nothing new
- (void)told:(NSString *)what as:(NSString *)value {
    static NSMutableDictionary *last = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%p %@", (void *)self, what];
    if ([last[key] isEqual:value]) return;
    last[key] = value;
    fakedesigns::notef("  design: %s %s", what.UTF8String, value.UTF8String);
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:NSZeroRect];
    if (self) fakedesigns::note("  design: made");
    return self;
}
- (void)setFrame:(NSRect)f {
    [super setFrame:f];
    if (!NSIsEmptyRect(f)) [self told:@"at" as:[NSString stringWithFormat:@"%g %g %g %g", f.origin.x, f.origin.y, f.size.width, f.size.height]];
}
- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    [self told:@"is" as:hidden ? @"hidden" : @"shown"];
}
- (void)setDesign:(const std::string &)slug params:(const std::vector<float> &)params {
    NSMutableString *all = [NSMutableString stringWithFormat:@"%s", slug.c_str()];
    for (float p : params) [all appendFormat:@" %g", p];
    [self told:@"draws" as:[all stringByAppendingFormat:@"%s%s", _reducedQuality ? ", normal" : ", high", _liveData ? ", audio" : ""]];
}
- (void)setParams:(const std::vector<float> &)params {
    NSMutableString *all = [NSMutableString string];
    for (float p : params) [all appendFormat:@" %g", p];
    fakedesigns::notef("  design: params%s", all.UTF8String);
}
- (void)setFeatures:(jl::wave_seekbar::FeaturesPtr)features {
    [self told:@"features" as:features ? [NSString stringWithFormat:@"%g BPM", features->bpm] : @"none"];
}
- (void)setTrackDuration:(double)seconds {
    _trackDuration = seconds;
    [self told:@"duration" as:[NSString stringWithFormat:@"%g", seconds]];
}
- (void)setPosition:(double)seconds playing:(BOOL)playing {
    [self told:@"position" as:[NSString stringWithFormat:@"%.3f%s", seconds, playing ? "" : " still"]];
}
- (void)seekFrom:(double)from to:(double)to { fakedesigns::notef("  design: seek %.3f to %.3f", from, to); }
- (void)jumpTo:(double)seconds { fakedesigns::notef("  design: jump to %.3f", seconds); }
- (void)setMousePoint:(NSPoint)point { [self told:@"mouse" as:[NSString stringWithFormat:@"%g %g", point.x, point.y]]; }
- (void)clearMouse { [self told:@"mouse" as:@"none"]; }
- (void)setBackgroundColor:(NSColor *)background waveColor:(NSColor *)wave highlightColor:(NSColor *)highlight {
    const auto name = [](NSColor *c) {
        NSColor *p3 = [c colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
        return [NSString stringWithFormat:@"%02x%02x%02x", (int)std::lround(p3.redComponent * 255), (int)std::lround(p3.greenComponent * 255),
                                          (int)std::lround(p3.blueComponent * 255)];
    };
    [self told:@"colours" as:[NSString stringWithFormat:@"%@ on %@%s", name(wave), name(background), highlight ? ", highlight" : ""]];
}
- (void)setBeatGridBpm:(double)bpm anchor:(double)anchor { [self told:@"grid" as:[NSString stringWithFormat:@"%g from %g", bpm, anchor]]; }
- (void)shutdown { [self told:@"has" as:@"ended"]; }
@end
