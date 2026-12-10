//
//  TraktorWatcher.h
//  foo_plorg_mac
//
//  Whether Traktor is running: it saves its collection when it quits, over
//  anything written to it before.
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>

NS_ASSUME_NONNULL_BEGIN

// Asks the system now. Any thread.
BOOL PlorgTraktorIsRunning(void);

// Main thread only.
@interface PlorgTraktorWatcher : NSObject

@property (nonatomic, readonly) BOOL running;

// Called after running changed. openedAt: when Traktor was opened, in seconds
// since 1970; 0 = unknown.
@property (nonatomic, copy, nullable) void (^changed)(BOOL running, int64_t openedAt);

- (void)start;
- (void)stop;

// Asks the system whether it is still as last heard.
- (void)check;

@end

NS_ASSUME_NONNULL_END
