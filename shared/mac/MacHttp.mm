#import <Foundation/Foundation.h>
#include "ObjcName.h"
#include "Services.h"
#include "common/Text.h"
#include <algorithm>
#include <ctime>
#include <map>
#include <mutex>
using jl::CancelToken, jl::Error, jl::ErrorKind, jl::HttpRequest, jl::HttpResponse, jl::Millis, jl::RedirectChain, jl::Result;

namespace {
constexpr std::int64_t kMuch = 1 << 20;                            // of a body that waits for its sink; then the download pauses
constexpr NSTimeInterval kNoTimeout = 1e8;                         // ours are kept here: the session's own doesn't know of a sink that takes its time

std::int64_t awakeNow() { return static_cast<std::int64_t>(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); }
std::string str(NSString* s) { const char* c = s.UTF8String; return c ? c : ""; }

struct Exchange {
    HttpRequest request;
    CancelToken cancel;
    jl::HttpDone done;
    std::string address;                                          // for messages
    // All callbacks of the request run here, one after another, without holding up other requests.
    dispatch_queue_t queue = dispatch_queue_create("com.foobar2000.jl.http", DISPATCH_QUEUE_SERIAL);
    NSURLSessionDataTask* task = nil;
    std::int64_t startedAt = awakeNow();

    std::mutex mutex;                                              // for the next five
    std::optional<Error> failure;                                  // why we ended it
    std::int64_t lastActive = awakeNow(), waiting = 0;
    bool paused = false;
    int calls = 0;                                                 // redirects being decided on: not the server's silence

    // On the queue only.
    std::optional<RedirectChain> chain;
    NSString* method = nil;
    NSData* body = nil;
    HttpResponse response;
    std::uint64_t received = 0;
    std::optional<std::uint64_t> total;

    void fail(Error e) {
        { const std::lock_guard l(mutex); if (failure) return; failure = std::move(e); }
        [task cancel];
    }
    bool failed() { const std::lock_guard l(mutex); return failure.has_value(); }
    void active() { const std::lock_guard l(mutex); lastActive = awakeNow(); }

    void check() {
        if (cancel.cancelled()) { fail({ErrorKind::Cancelled, 0, address}); return; }
        const std::int64_t now = awakeNow();
        const auto passed = [&](std::int64_t since, Millis limit) { return limit.count() > 0 && (now - since) / 1'000'000 >= limit.count(); };
        if (passed(startedAt, request.totalTimeout)) { fail({ErrorKind::Timeout, 0, address}); return; }
        bool idle;
        { const std::lock_guard l(mutex); idle = waiting == 0 && calls == 0 && passed(lastActive, request.idleTimeout); }
        if (idle) fail({ErrorKind::Timeout, 0, address});
    }
    void take(NSData* data) {
        if (failed()) return;
        if (data.length > request.maxBytes - received) { fail({ErrorKind::TooLarge, 0, address}); return; }
        received += data.length;
        __block bool on = true;
        [data enumerateByteRangesUsingBlock:^(const void* bytes, NSRange range, BOOL* stop) {
            const jl::ByteView piece(static_cast<const std::uint8_t*>(bytes), range.length);
            if (request.sink) on = request.sink(piece); else response.body.insert(response.body.end(), piece.begin(), piece.end());
            *stop = !on;
        }];
        if (!on) { fail({ErrorKind::Cancelled, 0, address}); return; }
        if (request.progress) request.progress(received, total);
    }
    void begin(NSHTTPURLResponse* r) {
        response.status = static_cast<int>(r.statusCode);
        response.finalUrl = str(r.URL.absoluteString);
        response.headers.clear();
        for (NSString* name in r.allHeaderFields) response.headers.emplace_back(str(name), str([r.allHeaderFields[name] description]));
        std::ranges::sort(response.headers);
        const std::string_view packed = jl::header(response.headers, "Content-Encoding");
        const long long expected = r.expectedContentLength;
        if (expected < 0 || request.method == "HEAD" || !(packed.empty() || jl::text::equalsAsciiCase(packed, "identity"))) return;
        total = static_cast<std::uint64_t>(expected);
        if (*total > request.maxBytes) fail({ErrorKind::TooLarge, 0, address});
        else if (!request.sink) response.body.reserve(static_cast<std::size_t>(std::min<std::uint64_t>(*total, 64 << 20)));   // the server's word alone doesn't get more
    }
};

Error errorOf(NSError* e, const std::string& address) {
    ErrorKind kind = ErrorKind::Failed;
    if ([e.domain isEqualToString:NSURLErrorDomain]) switch (e.code) {
        case NSURLErrorCancelled: kind = ErrorKind::Cancelled; break;
        case NSURLErrorTimedOut: kind = ErrorKind::Timeout; break;
        case NSURLErrorBadURL: case NSURLErrorUnsupportedURL: kind = ErrorKind::Malformed; break;
        case NSURLErrorCannotFindHost: case NSURLErrorCannotConnectToHost: case NSURLErrorNetworkConnectionLost: case NSURLErrorDNSLookupFailed:
        case NSURLErrorNotConnectedToInternet: case NSURLErrorInternationalRoamingOff: case NSURLErrorCallIsActive: case NSURLErrorDataNotAllowed: kind = ErrorKind::Unreachable; break;
        case NSURLErrorDataLengthExceedsMaximum: kind = ErrorKind::TooLarge; break;
        default: break;
    }
    return {kind, static_cast<int>(e.code), address + ": " + str(e.localizedDescription)};
}
}

@interface JL_OBJC_NAME(HttpDelegate) : NSObject <NSURLSessionDataDelegate> {
@public
    std::mutex _mutex;
    std::map<NSUInteger, std::shared_ptr<Exchange>> _exchanges;
    dispatch_source_t _timer;
}
@end

@implementation JL_OBJC_NAME(HttpDelegate)
- (std::shared_ptr<Exchange>)of:(NSURLSessionTask*)task {
    const std::lock_guard l(_mutex);
    const auto i = _exchanges.find(task.taskIdentifier);
    return i == _exchanges.end() ? nullptr : i->second;
}
- (void)add:(std::shared_ptr<Exchange>)x {
    const std::lock_guard l(_mutex);
    _exchanges.emplace(x->task.taskIdentifier, x);
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    const std::int64_t interval = std::chrono::nanoseconds(jl::kHttpPoll).count();
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, interval), static_cast<std::uint64_t>(interval), static_cast<std::uint64_t>(interval / 5));
    __weak __typeof__(self) weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak tick]; });
    dispatch_resume(_timer);
}
- (void)tick {
    std::vector<std::shared_ptr<Exchange>> all;
    { const std::lock_guard l(_mutex); for (const auto& [number, x] : _exchanges) all.push_back(x); }
    for (const auto& x : all) x->check();
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task willPerformHTTPRedirection:(NSHTTPURLResponse*)response newRequest:(NSURLRequest*)next completionHandler:(void (^)(NSURLRequest*))answer {
    const auto x = [self of:task];
    if (!x) { answer(nil); return; }
    { const std::lock_guard l(x->mutex); ++x->calls; }
    dispatch_async(x->queue, ^{
        NSMutableURLRequest* changed = nil;
        if (!x->failed()) {
            // It says GET where the body isn't sent again, and doesn't show us the body where it is.
            const bool dropsBody = ![next.HTTPMethod isEqualToString:x->method];
            x->method = next.HTTPMethod;
            if (dropsBody) x->body = nil;
            const jl::Headers before = x->chain->headers();
            const auto step = x->chain->next(str(next.URL.absoluteString), dropsBody);
            if (step == RedirectChain::Step::TooMany) x->fail({ErrorKind::Failed, static_cast<int>(response.statusCode), x->address + ": too many redirects"});
            if (step == RedirectChain::Step::Follow) {
                changed = [next mutableCopy];
                // Ours are passed on for any host. The system's own, as Accept-Encoding, stay.
                for (const auto& [name, value] : before) [changed setValue:nil forHTTPHeaderField:@(name.c_str())];
                for (const auto& [name, value] : x->chain->headers()) [changed setValue:@(value.c_str()) forHTTPHeaderField:@(name.c_str())];
                changed.HTTPBody = x->body;
            }
        }
        { const std::lock_guard l(x->mutex); --x->calls; x->lastActive = awakeNow(); }
        answer(changed);
    });
}
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didReceiveChallenge:(NSURLAuthenticationChallenge*)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential*))answer {
    // The certificate is the system's business. A password would come from foobar2000's keychain items: the 401 goes to the caller.
    const bool certificate = [challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] || challenge.protectionSpace.isProxy;
    answer(certificate ? NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeRejectProtectionSpace, nil);
}
- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveResponse:(NSURLResponse*)response completionHandler:(void (^)(NSURLSessionResponseDisposition))answer {
    const auto x = [self of:task];
    if (x && [response isKindOfClass:NSHTTPURLResponse.class]) {
        x->active();
        dispatch_async(x->queue, ^{ if (!x->failed()) x->begin((NSHTTPURLResponse*)response); });
    }
    answer(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveData:(NSData*)data {
    const auto x = [self of:task];
    if (!x) return;
    const std::int64_t size = static_cast<std::int64_t>(data.length);
    {
        // Paused and resumed under the lock: in the other order the task would stay suspended.
        const std::lock_guard l(x->mutex);
        x->waiting += size;
        if (x->waiting > kMuch && !x->paused) { x->paused = true; [task suspend]; }
    }
    dispatch_async(x->queue, ^{
        @autoreleasepool { x->take(data); }
        {
            const std::lock_guard l(x->mutex);
            x->waiting -= size;
            x->lastActive = awakeNow();
            if (x->paused && x->waiting < kMuch / 4) { x->paused = false; [task resume]; }
        }
    });
}
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didSendBodyData:(int64_t)sent totalBytesSent:(int64_t)all totalBytesExpectedToSend:(int64_t)expected {
    if (const auto x = [self of:task]) x->active();
}
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didCompleteWithError:(NSError*)error {
    std::shared_ptr<Exchange> x;
    {
        const std::lock_guard l(_mutex);
        const auto i = _exchanges.find(task.taskIdentifier);
        if (i == _exchanges.end()) return;
        x = i->second;
        _exchanges.erase(i);
        if (_exchanges.empty() && _timer) { dispatch_source_cancel(_timer); _timer = nil; }
    }
    dispatch_async(x->queue, ^{
        if (x->cancel.cancelled()) x->fail({ErrorKind::Cancelled, 0, x->address});
        std::optional<Error> failure;
        { const std::lock_guard l(x->mutex); failure = x->failure; }
        if (!failure && error) failure = errorOf(error, x->address);
        const jl::HttpDone done = std::exchange(x->done, nullptr);
        if (failure) done(*failure); else done(std::move(x->response));
        // What the callbacks hold goes with them, not with the task, which the session keeps for a while.
        x->request = {};
        x->chain.reset();
    });
}
@end

JL_BEGIN
namespace {
class MacHttp final : public HttpClient {
public:
    explicit MacHttp(const HttpClientOptions& options) : delegate_([JL_OBJC_NAME(HttpDelegate) new]) {
        @autoreleasepool {
            NSURLSessionConfiguration* c = options.diskCache ? NSURLSessionConfiguration.defaultSessionConfiguration : NSURLSessionConfiguration.ephemeralSessionConfiguration;
            if (!options.diskCache) { c.URLCache = nil; c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData; }
            // Even with a cache the cookies are ours, not foobar2000's.
            c.HTTPCookieStorage = options.cookies ? NSURLSessionConfiguration.ephemeralSessionConfiguration.HTTPCookieStorage : nil;
            c.HTTPShouldSetCookies = options.cookies;
            c.HTTPCookieAcceptPolicy = options.cookies ? NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain : NSHTTPCookieAcceptPolicyNever;
            c.URLCredentialStorage = nil;
            c.timeoutIntervalForRequest = kNoTimeout;
            c.timeoutIntervalForResource = kNoTimeout;
            if (options.connectionsPerHost > 0) c.HTTPMaximumConnectionsPerHost = options.connectionsPerHost;
            if (NSString* agent = @(options.userAgent.c_str()); agent.length > 0) c.HTTPAdditionalHeaders = @{@"User-Agent": agent};
            session_ = [NSURLSession sessionWithConfiguration:c delegate:delegate_ delegateQueue:nil];
        }
    }
    ~MacHttp() override { [session_ invalidateAndCancel]; }

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        @autoreleasepool {
            auto url = checkRequest(request);
            NSURL* address = url ? [NSURL URLWithString:@(url.value().c_str())] : nil;
            if (!address) {
                const Error why = url ? Error{ErrorKind::Malformed, 0, "not an http address"} : url.error();
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ done(why); });
                return;
            }
            NSMutableURLRequest* r = [NSMutableURLRequest requestWithURL:address];
            r.cachePolicy = session_.configuration.requestCachePolicy;
            r.timeoutInterval = kNoTimeout;
            r.HTTPMethod = @(request.method.c_str());
            const auto x = std::make_shared<Exchange>();
            x->method = r.HTTPMethod;
            if (!request.body.empty()) x->body = [NSData dataWithBytes:request.body.data() length:request.body.size()];
            r.HTTPBody = x->body;
            x->address = jl::shownAddress(url.value());
            x->chain.emplace(request, std::move(url.value()));
            for (const auto& [name, value] : x->chain->headers()) [r setValue:@(value.c_str()) forHTTPHeaderField:@(name.c_str())];
            request.body = {};
            x->request = std::move(request);
            x->cancel = std::move(cancel);
            x->done = std::move(done);
            x->task = [session_ dataTaskWithRequest:r];
            [delegate_ add:x];
            [x->task resume];
        }
    }
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) override {
        const CancelToken cancel;
        const dispatch_semaphore_t there = dispatch_semaphore_create(0);
        const auto result = std::make_shared<std::optional<Result<HttpResponse>>>();
        send(std::move(request), cancel, [=](Result<HttpResponse> r) { result->emplace(std::move(r)); dispatch_semaphore_signal(there); });
        while (dispatch_semaphore_wait(there, dispatch_time(DISPATCH_TIME_NOW, std::chrono::nanoseconds(kHttpPoll).count())) != 0)
            if (aborted && aborted()) cancel.cancel();
        return std::move(**result);
    }

private:
    JL_OBJC_NAME(HttpDelegate)* const delegate_;
    NSURLSession* session_;
};
}
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options) { return std::make_shared<MacHttp>(options); }
JL_END
