//
//  ReferenceView.h
//  foo_wave_seekbar_mac
//
//  The real seekbar view without a window, on a screen of a given scale, with
//  a clock that stands still, foobar2000 as in FakeHost.h and no loop DSP in
//  the playback chain. For tests that need in TEST_DEPS and TEST_LIBS what
//  ViewReferenceTests has there; one file per program includes it.
//

#pragma once

#include "FakeHost.h"
#include "FakeServices.h"
#include "TestSupport.h"

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>

static CFAbsoluteTime g_now = 1000.0;
static CFAbsoluteTime standingTime() { return g_now; }
#define CFAbsoluteTimeGetCurrent standingTime
#include "../src/UI/WaveformSeekbarView.mm"
#undef CFAbsoluteTimeGetCurrent
[[maybe_unused]] static const bool g_measures = (fakeservices::text = jl::makeTextMeasurer()) != nullptr;

struct StandingClock final : jl::Clock {
    jl::WallTime wall() const override { return jl::fromUnixSeconds(g_now + NSTimeIntervalSince1970); }
    jl::MonoTime awake() const override { return std::chrono::nanoseconds(std::llround(g_now * 1e9)); }
    jl::MonoTime continuous() const override { return awake(); }
};

// The loop DSP isn't in the playback chain
[[maybe_unused]] static void (*g_deckLetGo)() = nullptr;     // told when a seekbar no longer asks for a reserve
namespace jl::wave_seekbar::beatloop {
bool running() { return false; }
uint64_t armSeek(double, const LoopAction *, double) { return 0; }
uint64_t act(LoopAction) { return 0; }
void sync(uint64_t, double) {}
Status status() { return {}; }
double playedSinceSeek() { return NAN; }
void releaseClock() {}
void setLowLatency(const void *, bool) {}
void setReserve(const void *, double, double) {}
void clearReserve(const void *) { if (g_deckLetGo) g_deckLetGo(); }
int outputBufferMs() { return 0; }
}

@interface WaveformSeekbarView (Reference)
- (jl::wave_seekbar::SeekbarScene &)scene;
@end
@implementation WaveformSeekbarView (Reference)
- (jl::wave_seekbar::SeekbarScene &)scene { return *_scene; }
@end

// A pointer event without a window
@interface FakeEvent : NSObject
@property NSPoint locationInWindow;
@property CGFloat magnification;
@property NSEventModifierFlags modifierFlags;
@property CGFloat scrollingDeltaX, scrollingDeltaY;
@property BOOL hasPreciseScrollingDeltas, isDirectionInvertedFromDevice;
@property NSEventPhase momentumPhase;
@end
@implementation FakeEvent
@end

[[maybe_unused]] static NSEvent *eventAt(CGFloat x, CGFloat y) {
    FakeEvent *e = [FakeEvent new];
    e.locationInWindow = NSMakePoint(x, y);
    return (NSEvent *)e;
}

// The view on a screen of a given scale, without a window
@interface ReferenceView : WaveformSeekbarView
@property (nonatomic) CGFloat screenScale;
@property (nonatomic) BOOL resizing;        // as during a live resize
@end
@implementation ReferenceView
- (CGFloat)backingScale { return _screenScale; }
- (BOOL)inLiveResize { return _resizing; }
- (NSSize)convertSizeToBacking:(NSSize)size {
    return NSMakeSize(size.width * _screenScale, size.height * _screenScale);
}
- (NSRect)backingAlignedRect:(NSRect)r options:(NSAlignmentOptions)options {
    (void)options;
    auto snap = [&](CGFloat v) { return std::round(v * _screenScale) / _screenScale; };
    const CGFloat x = snap(NSMinX(r)), y = snap(NSMinY(r));
    return NSMakeRect(x, y, snap(NSMaxX(r)) - x, snap(NSMaxY(r)) - y);
}
@end
