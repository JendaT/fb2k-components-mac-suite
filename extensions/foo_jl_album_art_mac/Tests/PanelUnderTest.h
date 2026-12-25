//
//  PanelUnderTest.h
//  foo_jl_album_art_mac
//
//  The controller itself for AlbumArtControllerTests, and how the test gets at
//  its decodes, its network and its thumbnails.
//

#pragma once

#include "PanelFakes.h"
#include "../src/UI/AlbumArtController.mm"

#import <objc/runtime.h>

@protocol HasMenu
- (NSMenu *)contextMenu;
@end

@implementation JLNetworkReachability
+ (JLNetworkReachability *)sharedInstance {
    static JLNetworkReachability *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ one = class_createInstance(self, 0); });
    return one;
}
- (BOOL)isReachable { return fakes::online; }
@end

@interface FakeTask : NSObject
@property (nonatomic, copy) void (^done)(NSData *, NSURLResponse *, NSError *);
@property (nonatomic) BOOL cancelled;
@end
static NSMutableArray<FakeTask *> *tasks;
static std::vector<std::string> asked;
@implementation FakeTask
- (void)resume {}
- (void)cancel { self.cancelled = YES; }
@end
@interface FakeSession : NSObject
@end
@implementation FakeSession
- (id)dataTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))done {
    FakeTask *task = [FakeTask new];
    task.done = done;
    [tasks addObject:task];
    asked.push_back("'" + jl::str(url.absoluteString) + "'");
    return task;
}
@end

static void prepare() {
    tasks = [NSMutableArray array];
    FakeSession *session = [FakeSession new];
    method_setImplementation(class_getClassMethod(AlbumArtController.class, @selector(thumbnailSession)), imp_implementationWithBlock(^(id) { return session; }));
}

static void waitForDecodes() {
    for (AlbumArtController *controller in fakes::controllers()) {
        dispatch_queue_t queue = object_getIvar(controller, class_getInstanceVariable(AlbumArtController.class, "_decodeQueue"));
        dispatch_sync(queue, ^{});
    }
}

static std::vector<std::string> newRequests() { return std::exchange(asked, {}); }
static size_t cancelledRequests() {
    size_t n = 0;
    for (FakeTask *task in tasks) n += task.cancelled;
    return n;
}
static void answerRequest(const jl::SharedBytes &bytes) {
    FakeTask *task = tasks.firstObject;
    if (!task) printf("FAIL no thumbnail was asked for\n"), exit(1);
    [tasks removeObjectAtIndex:0];
    const BOOL failed = !bytes || task.cancelled;
    void (^done)(NSData *, NSURLResponse *, NSError *) = task.done;
    task.done = nil;                                               // it holds the task and the controller
    done(failed ? nil : jl::data(bytes), nil, failed ? [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil] : nil);
}
