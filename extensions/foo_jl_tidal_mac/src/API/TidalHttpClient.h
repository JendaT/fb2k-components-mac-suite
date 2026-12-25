//
//  TidalHttpClient.h
//  foo_jl_tidal_mac
//
//  The network of TIDAL's API client, on NSURLSession
//

#pragma once

#import <Foundation/Foundation.h>
#include "../Core/TidalNamespace.h"
#include "common/Http.h"

NS_ASSUME_NONNULL_BEGIN

JL_COMPONENT_BEGIN(tidal)

/// Requests of the API client. Redirect, progress and sink callbacks are not
/// taken: the API needs none, and a body arrives in one piece. The time limits
/// are the session configuration's. An error carries the system's message,
/// never the failing URL, whose query must not reach a log, and the number of
/// an NSURLErrorDomain error.
class SessionHttpClient final : public HttpClient {
public:
    explicit SessionHttpClient(NSURLSessionConfiguration *configuration);

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override;
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()> &aborted) override;

    /// Cancels every request. Later ones end as cancelled.
    void close();

private:
    NSURLSession *const session_;
    std::mutex mutex_;
    bool closed_ = false;
};

JL_COMPONENT_END

NS_ASSUME_NONNULL_END
