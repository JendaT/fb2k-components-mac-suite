//
//  ConnectionSession.cpp
//

#include "remote/ConnectionSession.h"
#include "remote/NetworkPolicy.h"

#include <utility>

JL_COMPONENT_BEGIN(remote)

bool admitConnection(const std::string& clientIp, std::size_t openConnections) {
    return isLocalNetworkAddress(clientIp) && openConnections < kMaxConnections;
}

ConnectionSession::Step ConnectionSession::received(std::string_view bytes, bool ended, const std::string& token) {
    Step step;
    if (done_) return step;
    buffer_ += bytes;

    ParseResult parsed = parseRequest(buffer_);
    if (parsed.status == ParseStatus::Incomplete && !ended) {
        step.action = Action::Receive;
        return step;
    }

    done_ = true;
    buffer_.clear();
    if (parsed.status == ParseStatus::Incomplete) return step;
    if (parsed.status == ParseStatus::Error) {
        step.action = Action::Respond;
        step.response = errorResponse(parsed.errorStatus);
        return step;
    }

    const Decision decision = decide(parsed.request, clientIp_, token);
    if (decision.errorStatus != 0) {
        step.action = Action::Respond;
        step.response = errorResponse(decision.errorStatus);
    } else if (decision.route == Route::Index) {
        step.action = Action::SendPage;
    } else {
        step.action = Action::RunRoute;
        step.route = decision.route;
        step.request = std::move(parsed.request);
    }
    return step;
}

Response pageResponse(std::optional<std::string> html) {
    if (!html) return errorResponse(500);
    Response r;
    r.contentType = "text/html; charset=utf-8";
    r.headers.push_back({"Cache-Control", "no-cache"});
    r.headers.push_back({"Content-Security-Policy",
        "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
        "img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'"});
    r.body = std::move(*html);
    return r;
}

JL_COMPONENT_END
