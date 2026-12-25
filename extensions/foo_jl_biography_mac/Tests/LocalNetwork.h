//
//  LocalNetwork.h
//  foo_jl_biography_mac
//
//  Every URL session of a test program is answered here: nothing reaches the network, and no cache lies in the user's folders.
//

#pragma once

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

/// {"status": 200, "body": text or data}, {"failure": an NSURLErrorDomain code}, or {"drips": YES} for a body without an end. nil: the server keeps quiet until answerHeld(). Any thread.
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
    if (reply[@"drips"]) {
        [self drip];
        return;
    }
    [self.client URLProtocol:self didLoadData:[body isKindOfClass:NSData.class] ? body : [body dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)drip {
    [self.client URLProtocol:self didLoadData:[@" " dataUsingEncoding:NSUTF8StringEncoding]];
    [self performSelector:@selector(drip) withObject:nil afterDelay:2];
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
