//
//  SyncGcd.h
//  foo_jl_tidal_mac
//
//  Included before the playlist sync, so that its queues, groups and
//  semaphores run on the test's one thread, and its files are the test's:
//  the user's own sync map is never touched.
//

#pragma once

#import <AppKit/AppKit.h>
#include <deque>
#include <functional>

@interface SyncGroup : NSObject {
@public
    int count;
    std::deque<std::function<void()>> waiting;
}
@end
@interface SyncSemaphore : NSObject {
@public
    long count;
}
@end

/// On the test's main thread, on its workers, or at once for the queue that guards the map.
void syncAsync(dispatch_queue_t queue, dispatch_block_t block);
void syncLeave(SyncGroup *group);
void syncNotify(SyncGroup *group, dispatch_queue_t queue, dispatch_block_t block);
/// Lets the test go on until there is a place.
void syncWait(SyncSemaphore *semaphore);
SyncSemaphore *syncSemaphore(long count);
NSArray<NSString *> *syncSearchPath(NSSearchPathDirectory directory);

#define dispatch_async(queue, ...) syncAsync(queue, __VA_ARGS__)
#define dispatch_group_t SyncGroup *
#define dispatch_group_create() [[SyncGroup alloc] init]
#define dispatch_group_enter(group) (void)++(group)->count
#define dispatch_group_leave(group) syncLeave(group)
#define dispatch_group_notify(group, queue, ...) syncNotify(group, queue, __VA_ARGS__)
#define dispatch_semaphore_t SyncSemaphore *
#define dispatch_semaphore_create(count) syncSemaphore(count)
#define dispatch_semaphore_wait(semaphore, time) syncWait(semaphore)
#define dispatch_semaphore_signal(semaphore) (void)++(semaphore)->count
#define NSSearchPathForDirectoriesInDomains(directory, mask, expand) syncSearchPath(directory)
