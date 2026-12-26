//
//  LocalNetwork.h
//  foo_jl_biography_mac
//
//  Every URL session of a test program is answered here: nothing reaches the network, and no cache lies in the user's folders.
//

#pragma once

#include "Services.h"
#include "common/Observers.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

/// {"status": 200, "body": text or data} or {"failure": an NSURLErrorDomain code}. nil: the server keeps quiet until answerHeld(). Any thread.
static NSDictionary *(^g_answer)(NSURLRequest *);
static NSURLSessionConfiguration *g_configuration;                 // of the last session made

@interface LocalProtocol : NSURLProtocol
@end

static NSMutableArray<LocalProtocol *> *g_held;

@implementation LocalProtocol {
    NSThread *_thread;
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    _thread = NSThread.currentThread;
    [self answer];
}
- (void)answer {
    NSDictionary *reply = g_answer(self.request);
    if (!reply) {
        @synchronized (LocalProtocol.class) {
            if (!g_held) g_held = [NSMutableArray array];
            [g_held addObject:self];
        }
        return;
    }
    if (reply[@"failure"]) {
        [self.client URLProtocol:self didFailWithError:
            [NSError errorWithDomain:NSURLErrorDomain code:[reply[@"failure"] integerValue]
                            userInfo:@{NSLocalizedDescriptionKey: @"no luck"}]];
        return;
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                                              statusCode:[reply[@"status"] ?: @200 integerValue]
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:@{@"Content-Type": @"application/json"}];
    id body = reply[@"body"] ?: @"";
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[body isKindOfClass:NSData.class] ? body : [body dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)answerNow {
    [self performSelector:@selector(answer) onThread:_thread withObject:nil waitUntilDone:NO];
}
- (void)stopLoading {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    @synchronized (LocalProtocol.class) { [g_held removeObject:self]; }
}
@end

/// Asks g_answer again for all that wait.
[[maybe_unused]] static void answerHeld() {
    NSArray<LocalProtocol *> *held;
    @synchronized (LocalProtocol.class) {
        held = [g_held copy];
        [g_held removeAllObjects];
    }
    for (LocalProtocol *p in held) [p answerNow];
}

static void answerAllSessions() {
    Class meta = object_getClass(NSURLSession.class);
    const auto prepare = ^(NSURLSessionConfiguration *configuration) {
        configuration.protocolClasses = @[LocalProtocol.class];
        configuration.URLCache = nil;                              // the shared one makes a folder in ~/Library/Caches
        g_configuration = configuration;
    };

    SEL whole = @selector(sessionWithConfiguration:delegate:delegateQueue:);
    Method method = class_getInstanceMethod(meta, whole);
    using Make = NSURLSession *(*)(id, SEL, NSURLSessionConfiguration *, id<NSURLSessionDelegate>, NSOperationQueue *);
    Make original = reinterpret_cast<Make>(method_getImplementation(method));
    method_setImplementation(method, imp_implementationWithBlock(^(id self, NSURLSessionConfiguration *configuration, id<NSURLSessionDelegate> delegate,
                                                                   NSOperationQueue *queue) {
        prepare(configuration);
        return original(self, whole, configuration, delegate, queue);
    }));

    SEL plain = @selector(sessionWithConfiguration:);
    Method plainMethod = class_getInstanceMethod(meta, plain);
    using MakePlain = NSURLSession *(*)(id, SEL, NSURLSessionConfiguration *);
    MakePlain plainOriginal = reinterpret_cast<MakePlain>(method_getImplementation(plainMethod));
    method_setImplementation(plainMethod, imp_implementationWithBlock(^(id self, NSURLSessionConfiguration *configuration) {
        prepare(configuration);
        return plainOriginal(self, plain, configuration);
    }));
}

#pragma mark - Whether there is a network

/// What takes the place of the Mac's watcher. Main thread.
struct FakeReachability final : jl::Reachability {
    bool on = true;
    jl::ObserverList<> observers;
    bool online() const override { return on; }
    jl::TimerToken onChange(jl::Task told) override {
        auto token = std::make_shared<jl::ObserverList<>::Token>(observers.add(std::move(told)));
        return jl::TimerToken([token] { token->reset(); });
    }
};
[[maybe_unused]] static const std::shared_ptr<FakeReachability> g_network = std::make_shared<FakeReachability>();
std::shared_ptr<jl::Reachability> jl::makeReachability(std::shared_ptr<jl::Executor>, jl::NetworkWatch) { return g_network; }

[[maybe_unused]] static void setOnline(BOOL online) {
    g_network->on = online;
    g_network->observers.notify();
}
