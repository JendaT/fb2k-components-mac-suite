//
//  StubURLProtocol.h
//  foo_jl_tidal_mac
//
//  NSURLProtocol stub for the request-pipeline tests. A client built with
//  -[JLTidalAPI initWithSessionConfiguration:] and this class in the
//  configuration's protocolClasses never reaches the network: every request is
//  recorded and answered by the installed responder, or held open until the
//  test releases it or the task is cancelled. Header-only; include it from one
//  test file per binary.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../src/API/TidalAPITesting.h"
#import "../src/API/TidalAPIPrivate.h"

typedef NS_ENUM(NSInteger, StubMode) {
    StubModeRespond = 0,  // answer at once with status and body
    StubModeHang,         // hold the request open (releaseHung or a cancel ends it)
    StubModeFail,         // fail at once with an NSURLErrorDomain code
};

@interface StubReply : NSObject
@property (nonatomic) StubMode mode;
@property (nonatomic) NSInteger status;
@property (nonatomic, copy) NSData *body;
@property (nonatomic) NSInteger errorCode;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *headers;  // besides Content-Type
+ (instancetype)status:(NSInteger)status json:(id)json;
+ (instancetype)hang;
+ (instancetype)failWithCode:(NSInteger)code;
@end

@implementation StubReply
+ (instancetype)status:(NSInteger)status json:(id)json {
    StubReply *r = [StubReply new];
    r.mode = StubModeRespond;
    r.status = status;
    r.body = json ? [NSJSONSerialization dataWithJSONObject:json options:0 error:nil] : [NSData data];
    return r;
}
+ (instancetype)hang {
    StubReply *r = [StubReply new];
    r.mode = StubModeHang;
    return r;
}
+ (instancetype)failWithCode:(NSInteger)code {
    StubReply *r = [StubReply new];
    r.mode = StubModeFail;
    r.errorCode = code;
    return r;
}
@end

/// Picks the reply for the n-th request of the run (0-based).
typedef StubReply * (^StubResponder)(NSURLRequest *request, NSInteger index);

@interface StubURLProtocol : NSURLProtocol
+ (void)resetWithResponder:(StubResponder)responder;
/// Every request seen, in arrival order (final URLs, countryCode included).
+ (NSArray<NSURL *> *)requests;
/// Hung requests ended by a cancel (stopLoading before any answer).
+ (NSInteger)stoppedCount;
/// Answers every request still hung with `status` and `json`.
+ (void)releaseHungWithStatus:(NSInteger)status json:(id)json;
@end

static NSMutableArray<NSURL *> *g_stubRequests;
static NSMutableArray<StubURLProtocol *> *g_stubHung;
static StubResponder g_stubResponder;
static NSInteger g_stubStopped;
static NSObject *g_stubLock;

@implementation StubURLProtocol {
    CFRunLoopRef _runLoop;  // the loading thread's; client calls must happen there
    BOOL _finished;         // answered or stopped (loading thread only)
}

+ (void)initialize {
    if (self == [StubURLProtocol class]) g_stubLock = [NSObject new];
}

+ (void)resetWithResponder:(StubResponder)responder {
    @synchronized (g_stubLock) {
        g_stubRequests = [NSMutableArray array];
        g_stubHung = [NSMutableArray array];
        g_stubResponder = [responder copy];
        g_stubStopped = 0;
    }
}

+ (NSArray<NSURL *> *)requests {
    @synchronized (g_stubLock) { return [g_stubRequests copy]; }
}

+ (NSInteger)stoppedCount {
    @synchronized (g_stubLock) { return g_stubStopped; }
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (void)answerWithStatus:(NSInteger)status body:(NSData *)body headers:(NSDictionary *)headers {
    if (_finished) return;
    _finished = YES;
    NSMutableDictionary *fields = [@{@"Content-Type": @"application/json"} mutableCopy];
    if (headers) [fields addEntriesFromDictionary:headers];
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                                              statusCode:status
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:fields];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    if (body.length) [self.client URLProtocol:self didLoadData:body];
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)startLoading {
    _runLoop = CFRunLoopGetCurrent();
    StubReply *reply = nil;
    @synchronized (g_stubLock) {
        NSInteger index = (NSInteger)g_stubRequests.count;
        [g_stubRequests addObject:self.request.URL];
        reply = g_stubResponder ? g_stubResponder(self.request, index) : nil;
        if (reply.mode == StubModeHang) [g_stubHung addObject:self];
    }
    if (!reply) reply = [StubReply status:500 json:nil];
    if (reply.mode == StubModeRespond) [self answerWithStatus:reply.status body:reply.body headers:reply.headers];
    if (reply.mode == StubModeFail) {
        _finished = YES;
        [self.client URLProtocol:self
                didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:reply.errorCode userInfo:nil]];
    }
}

- (void)stopLoading {
    BOOL wasHung = NO;
    @synchronized (g_stubLock) {
        if ([g_stubHung containsObject:self]) {
            [g_stubHung removeObject:self];
            wasHung = YES;
        }
    }
    if (wasHung && !_finished) {
        @synchronized (g_stubLock) { ++g_stubStopped; }
    }
    _finished = YES;
}

+ (void)releaseHungWithStatus:(NSInteger)status json:(id)json {
    NSArray<StubURLProtocol *> *hung;
    @synchronized (g_stubLock) {
        hung = [g_stubHung copy];
        [g_stubHung removeAllObjects];
    }
    NSData *body = json ? [NSJSONSerialization dataWithJSONObject:json options:0 error:nil] : [NSData data];
    for (StubURLProtocol *p in hung) {
        CFRunLoopPerformBlock(p->_runLoop, kCFRunLoopCommonModes, ^{
            [p answerWithStatus:status body:body headers:nil];
        });
        CFRunLoopWakeUp(p->_runLoop);
    }
}

@end

#pragma mark - Test helpers

[[maybe_unused]] static JLTidalAPI *makeStubbedAPI(void) {
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.protocolClasses = @[[StubURLProtocol class]];
    JLTidalAPI *api = [[JLTidalAPI alloc] initWithSessionConfiguration:config];
    [api updateSession:[[JLTidalSession alloc] initWithAccessToken:@"test-access"
                                                      refreshToken:@"test-refresh"
                                                         expiresIn:3600
                                                            userId:@"1"
                                                          username:nil
                                                       countryCode:@"US"]];
    return api;
}

/// Spins the main run loop (main-queue deliveries run there) until `done`
/// says YES or `timeout` passes. Returns whether `done` became YES.
[[maybe_unused]] static BOOL waitUntil(NSTimeInterval timeout, BOOL (^done)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!done()) {
        if ([deadline timeIntervalSinceNow] <= 0) return NO;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    }
    return YES;
}

/// Spins the main run loop for `seconds`.
[[maybe_unused]] static void spin(NSTimeInterval seconds) {
    waitUntil(seconds, ^BOOL { return NO; });
}

/// What a completion reported, written from any thread.
@interface Outcome : NSObject
@property (atomic) int calls;
@property (atomic, strong) id value;
@property (atomic, strong) NSError *error;
@property (atomic) BOOL onMain;
- (void)record:(id)value error:(NSError *)error;
@end

@implementation Outcome
- (void)record:(id)value error:(NSError *)error {
    @synchronized (self) {
        self.value = value;
        self.error = error;
        self.onMain = [NSThread isMainThread];
        self.calls = self.calls + 1;
    }
}
@end
