//
//  SaverGcd.h
//  foo_jl_tidal_mac
//
//  Included before the saver, so that its queue and semaphores run on the
//  test's one thread, and its downloads, its ffmpeg and its temporary folder
//  are the test's.
//

#pragma once

#import <AppKit/AppKit.h>
#include <signal.h>

@interface SaveSemaphore : NSObject {
@public
    long count;
}
@end

@interface SaveDataTask : NSObject
- (void)resume;
- (void)cancel;
@end
@interface SaveSession : NSObject
+ (instancetype)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
- (SaveDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))done;
@end

@interface SavePipe : NSObject
@property (nonatomic, readonly) NSFileHandle *fileHandleForReading;
+ (instancetype)pipe;
@end
@interface SaveTask : NSObject
@property (nonatomic, copy) NSURL *executableURL;
@property (nonatomic, copy) NSArray<NSString *> *arguments;
@property (nonatomic, strong) id standardInput, standardOutput, standardError;
@property (nonatomic, copy) void (^terminationHandler)(SaveTask *);
@property (nonatomic) int processIdentifier, terminationStatus;
@property (nonatomic) NSTaskTerminationReason terminationReason;
- (BOOL)launchAndReturnError:(NSError **)error;
- (void)terminate;
@end

void saveAsync(dispatch_queue_t queue, dispatch_block_t block);
void saveSyncOnMain(dispatch_block_t block);
/// Lets the test go on until there is a signal or the time has passed.
long saveWait(SaveSemaphore *semaphore, uint64_t nanoseconds);
void saveKill(int process);
NSString *saveTemporaryDirectory(void);

#define dispatch_async(queue, ...) saveAsync(queue, __VA_ARGS__)
#define dispatch_sync(queue, ...) saveSyncOnMain(__VA_ARGS__)
#define dispatch_semaphore_t SaveSemaphore *
#define dispatch_semaphore_create(count) [[SaveSemaphore alloc] init]
#define dispatch_semaphore_wait(semaphore, time) saveWait(semaphore, time)
#define dispatch_semaphore_signal(semaphore) (void)++(semaphore)->count
#define dispatch_time(now, delta) static_cast<uint64_t>(delta)
#define NSURLSession SaveSession
#define NSURLSessionDataTask SaveDataTask
#define NSPipe SavePipe
#define NSTask SaveTask
#define NSTemporaryDirectory() saveTemporaryDirectory()
#define kill(process, number) saveKill(process)
