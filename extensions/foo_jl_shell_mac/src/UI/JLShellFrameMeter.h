//
//  JLShellFrameMeter.h
//  foo_jl_shell
//
//  Measures frame cadence while the shell is being resized and logs one
//  summary line per interaction to the foobar2000 console.
//
//  Method: a display link (macOS 14+, else a 120 Hz timer) runs on the main
//  run loop in common modes. Each callback that follows at least one resize
//  step contributes the interval since the previous callback. A main thread
//  busy laying out or drawing delays the callback, so stalls appear as long
//  intervals. This is a proxy; Instruments' Core Animation FPS stays the
//  reference measurement.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellFrameMeter : NSObject

- (instancetype)initWithView:(NSView*)view;

/// Call on every resize step. Measuring starts on the first call and ends
/// 0.35 s after the last one, then one summary line goes to the console.
/// `source` names the interaction ("window resize", "divider drag").
- (void)noteActivity:(NSString*)source;

/// Stops without reporting, e.g. when the view leaves its window.
- (void)stop;

@end

NS_ASSUME_NONNULL_END
