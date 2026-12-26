//
//  TidalHttpClient.mm
//  foo_jl_tidal_mac
//

#import "TidalHttpClient.h"
#import "../Core/TidalConvert.h"

JL_COMPONENT_BEGIN(tidal)

static Error errorFrom(NSError *error) {
    const bool isUrlError = [error.domain isEqualToString:NSURLErrorDomain];
    const NSInteger code = isUrlError ? error.code : 0;
    const ErrorKind kind = code == NSURLErrorCancelled ? ErrorKind::Cancelled
                         : code == NSURLErrorTimedOut  ? ErrorKind::Timeout
                                                       : ErrorKind::Failed;
    return {kind, static_cast<int>(code), str(error.localizedDescription)};
}

static HttpResponse responseFrom(NSURLResponse *response, NSData *body) {
    HttpResponse out;
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        out.status = static_cast<int>(http.statusCode);
        NSDictionary *fields = http.allHeaderFields;
        for (NSString *name in fields) out.headers.emplace_back(str(name), str([fields[name] description]));
    }
    out.finalUrl = str(response.URL.absoluteString);
    out.body = bytes(body);
    return out;
}

SessionHttpClient::SessionHttpClient(NSURLSessionConfiguration *configuration)
    : session_([NSURLSession sessionWithConfiguration:configuration]) {}

void SessionHttpClient::send(HttpRequest request, CancelToken cancel, HttpDone done) {
    // Without a URL the session itself answers "unsupported URL".
    NSURL *url = [NSURL URLWithString:ns(request.url)];
    NSMutableURLRequest *wire = [NSMutableURLRequest requestWithURL:(NSURL *_Nonnull)url];
    wire.HTTPMethod = ns(request.method);
    for (const auto &[name, value] : request.headers) [wire setValue:ns(value) forHTTPHeaderField:ns(name)];
    if (!request.body.empty()) wire.HTTPBody = [NSData dataWithBytes:request.body.data() length:request.body.size()];

    const std::int64_t interval = std::chrono::nanoseconds(kHttpPoll).count();
    dispatch_source_t poll = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                    dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(poll, dispatch_time(DISPATCH_TIME_NOW, interval), static_cast<std::uint64_t>(interval),
                              static_cast<std::uint64_t>(interval / 5));

    NSURLSessionDataTask *task = nil;
    {
        // A session that was invalidated raises when asked for a task.
        const std::lock_guard lock(mutex_);
        if (!closed_) {
            task = [session_ dataTaskWithRequest:wire
                               completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                dispatch_source_cancel(poll);
                raising([&] {
                    if (error) done(errorFrom(error));
                    else done(responseFrom(response, data));
                });
            }];
        }
    }
    dispatch_source_set_event_handler(poll, ^{
        if (cancel.cancelled()) [task cancel];
    });
    if (!task) dispatch_source_cancel(poll);
    dispatch_activate(poll);
    if (task) {
        [task resume];
    } else {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ done(Error{ErrorKind::Cancelled, 0, "cancelled"}); });
    }
}

Result<HttpResponse> SessionHttpClient::sendAndWait(HttpRequest request, const std::function<bool()> &aborted) {
    std::optional<Result<HttpResponse>> result;
    dispatch_semaphore_t arrived = dispatch_semaphore_create(0);
    const CancelToken cancel;
    send(std::move(request), cancel, [&, arrived](Result<HttpResponse> r) {
        result = std::move(r);
        dispatch_semaphore_signal(arrived);
    });
    while (dispatch_semaphore_wait(arrived, dispatch_time(DISPATCH_TIME_NOW, std::chrono::nanoseconds(kHttpPoll).count()))) {
        if (aborted && aborted()) cancel.cancel();
    }
    return *std::move(result);
}

void SessionHttpClient::close() {
    {
        const std::lock_guard lock(mutex_);
        closed_ = true;
    }
    [session_ invalidateAndCancel];
}

JL_COMPONENT_END
