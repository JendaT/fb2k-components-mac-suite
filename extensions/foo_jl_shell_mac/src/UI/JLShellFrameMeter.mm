//
//  JLShellFrameMeter.mm
//  foo_jl_shell
//

#import "JLShellFrameMeter.h"
#import "JLShellHost.h"

#import <QuartzCore/QuartzCore.h>

#include "Bridge.h"
#include "shell/FrameStats.h"

@implementation JLShellFrameMeter {
    __weak NSView* _view;
    jl::shell::FrameMeterSession _session;
    id _ticker;  // CADisplayLink (macOS 14+) or NSTimer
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
    if (_session.note(CACurrentMediaTime())) return;

    NSView* view = _view;
    NSWindow* window = view.window;
    if (!view || !window) return;

    _session.begin(jl::str(source), (int)window.screen.maximumFramesPerSecond);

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
    if (!_session.tick(CACurrentMediaTime())) return;
    [self invalidateTicker];
    if (const auto text = _session.report()) JLShellLog(jl::ns(*text));
}

- (void)stop {
    [self invalidateTicker];
    _session.stop();
}

- (void)invalidateTicker {
    if ([_ticker respondsToSelector:@selector(invalidate)]) {
        [_ticker invalidate];
    }
    _ticker = nil;
}

@end
