//
//  ServiceHttp.h
//  foo_jl_scrobble_mac
//
//  JSON over HTTP for the services that take a token. Main thread, and so are the answers.
//

#pragma once

#include "common/Executor.h"
#include "common/Http.h"
#include "common/Json.h"
#include "scrobble/ApiReply.h"

JL_COMPONENT_BEGIN(scrobble)

/// Who submits, as the services store it with each play
struct ClientInfo {
    std::string version;                            // of the component
    std::string player;                             // "foobar2000 for Mac"
    std::string system;                             // "macOS"
};

struct ServiceReply {
    int status = 0;                                 // 0: no reply, and `error` says why
    Headers headers;
    std::string body;
    std::optional<ApiError> error;
    /// Without a reply: the server may have what was sent all the same
    bool mayHaveArrived = false;

    bool isRedirect() const { return status >= 300 && status < 400; }
    /// The body, or null if it isn't a JSON object
    Json object() const;
    /// Where it redirects to, in words for the user
    std::string redirectMessage() const;
};

class ServiceHttp {
public:
    /// The client it wants: nothing is kept on disk
    static HttpClientOptions httpOptions() { return {.userAgent = {}, .connectionsPerHost = 0, .cookies = true, .diskCache = false}; }

    ServiceHttp(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor) : http_(std::move(http)), executor_(std::move(executor)) {}

    /// Posts `json`, or gets without one. Never follows a redirect: it would lose the request body or carry the token elsewhere.
    using Done = std::function<void(const ServiceReply&)>;
    void send(const std::string& url, const std::optional<std::string>& authorization, const std::optional<Json>& json, Done done);

private:
    std::shared_ptr<HttpClient> http_;
    std::shared_ptr<Executor> executor_;
    LifeToken life_;
};

/// An error that a server answered with
inline ApiError serverError(int status, std::string message) { return {ApiError::Source::Reply, status, std::move(message)}; }

JL_COMPONENT_END
