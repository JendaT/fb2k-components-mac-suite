//
//  ServiceHttp.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/ServiceHttp.h"

#include "scrobble/LastFmApi.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr const char* kUserAgent = "foo_jl_scrobble/1.0";
static constexpr Millis kIdleTimeout{30000}, kTotalTimeout{60000};

Json ServiceReply::object() const {
    Result<Json> json = parseJson(body);
    return json && json.value().asObject() ? std::move(json.value()) : Json();
}

std::string ServiceReply::redirectMessage() const {
    return scrobble::redirectMessage(HttpResponse{status, headers, {}, {}}).value_or("");
}

void ServiceHttp::send(const std::string& url, const std::optional<std::string>& authorization, const std::optional<Json>& json, Done done) {
    HttpRequest request;
    request.url = url;
    request.headers = {{"Accept", "application/json"}, {"User-Agent", kUserAgent}};
    if (authorization) request.headers.emplace_back("Authorization", *authorization);
    if (json) {
        const std::string body = writeJson(*json);
        request.method = "POST";
        request.body.assign(body.begin(), body.end());
        request.headers.emplace_back("Content-Type", "application/json");
    }
    request.idleTimeout = kIdleTimeout;
    request.totalTimeout = kTotalTimeout;
    request.onRedirect = [](Redirect& next) { next.follow = false; };
    http_->send(std::move(request), {}, [executor = executor_, deliver = life_.guard(std::move(done))](Result<HttpResponse> result) mutable {
        ServiceReply reply;
        if (result) {
            HttpResponse& response = result.value();
            reply = {response.status, std::move(response.headers), std::string(response.body.begin(), response.body.end()), {}, false};
        } else {
            reply.error = networkError(result.error());
            reply.mayHaveArrived = mayHaveArrived(result.error());
        }
        executor->postMain([deliver = std::move(deliver), reply = std::move(reply)]() mutable { deliver(reply); });
    });
}

JL_COMPONENT_END
