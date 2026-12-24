//
//  JLShellFrameMeter.mm
//  foo_jl_shell
//

#import "JLShellFrameMeter.h"
#import "JLShellHost.h"

#import <QuartzCore/QuartzCore.h>

#include "shell/FrameStats.h"

// How long after the last resize step an interaction counts as finished.
static const CFTimeInterval kIdleTimeout = 0.35;
// Interactions shorter than this many measured frames are not reported.
static const size_t kMinimumFrames = 3;

@implementation JLShellFrameMeter {
    __weak NSView* _view;
    jl::shell::FrameStats _stats;
    id _ticker;                      // CADisplayLink (macOS 14+) or NSTimer
    CFTimeInterval _lastActivity;
    CFTimeInterval _previousTick;
    CFTimeInterval _expectedInterval;
    NSString* _source;
    BOOL _running;
}

- (instancetype)initWithView:(NSView*)view {
    if ((self = [super init])) {
        _view = view;
    }
    return self;
}

- (void)dealloc {
    [self invalidateTicker];
}

- (void)noteActivity:(NSString*)source {
    _lastActivity = CACurrentMediaTime();
    if (_running) return;

    NSView* view = _view;
    NSWindow* window = view.window;
    if (!view || !window) return;

    _running = YES;
    _source = [source copy];
    _stats.reset();
    _previousTick = _lastActivity;

    NSInteger fps = window.screen.maximumFramesPerSecond;
    _expectedInterval = 1.0 / (double)(fps > 0 ? fps : 60);

    if (@available(macOS 14.0, *)) {
        CADisplayLink* link = [view displayLinkWithTarget:self selector:@selector(tick:)];
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        _ticker = link;
    } else {
        NSTimer* timer = [NSTimer timerWithTimeInterval:1.0 / 120.0
                                                 target:self
                                               selector:@selector(tick:)
                                               userInfo:nil
                                                repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        _ticker = timer;
    }
}

- (void)tick:(id)sender {
    if (!_running) return;
    const CFTimeInterval now = CACurrentMediaTime();

    // Count the interval only if a resize step happened inside it: idle
    // pauses mid-drag would otherwise dilute the numbers.
    if (_lastActivity > _previousTick) {
        _stats.addInterval(now - _previousTick);
    }
    _previousTick = now;

    if (now - _lastActivity > kIdleTimeout) {
        [self finish];
    }
}

- (void)finish {
    [self invalidateTicker];
    _running = NO;

    const jl::shell::FrameSummary s = _stats.summarize(_expectedInterval);
    if (s.frames < kMinimumFrames) return;

    JLShellLog([NSString stringWithFormat:
        @"%@: %.2f s, %zu frames, %.1f fps on a %.0f Hz display; p95 %.1f ms, worst %.1f ms, %zu slow (> %.1f ms)",
        _source, s.durationSec, s.frames, s.meanFps,
        1000.0 / s.expectedIntervalMs, s.p95IntervalMs, s.worstIntervalMs,
        s.slowFrames, s.expectedIntervalMs * 1.5]);
}

- (void)stop {
    [self invalidateTicker];
    _running = NO;
}

- (void)invalidateTicker {
    if ([_ticker respondsToSelector:@selector(invalidate)]) {
        [_ticker invalidate];
    }
    _ticker = nil;
}

@end
