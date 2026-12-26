#pragma once
// Compiled into every file of a test that names it with -include: what the files under test give to a dispatch queue or
// the run loop goes to the test's own executor, which has the time in its hand.

#ifdef __OBJC__
#import <AppKit/AppKit.h>
#endif
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>

// Defined by the test. `nanoseconds` from now.
void fakeAsync(dispatch_queue_t queue, dispatch_block_t block);
void fakeRunLoopBlock(dispatch_block_t block);
void fakeAfter(dispatch_time_t nanoseconds, dispatch_block_t block);

#define dispatch_async(queue, ...) fakeAsync((queue), __VA_ARGS__)
#define dispatch_time(base, nanoseconds) static_cast<dispatch_time_t>(nanoseconds)
#define dispatch_after(when, queue, ...) fakeAfter((when), __VA_ARGS__)
#define CFRunLoopPerformBlock(loop, mode, ...) fakeRunLoopBlock(__VA_ARGS__)
