//
//  ConnectionSession.h
//
//  One accepted connection: from the bytes that arrive to what has to be
//  answered. One request per connection.
//

#pragma once

#include "remote/HttpRequest.h"
#include "remote/RemoteApi.h"

#include "common/Base.h"
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(remote)

// A connection that has not delivered a full request and got its answer by then is dropped.
constexpr int kConnectionTimeoutSeconds = 15;
constexpr std::size_t kMaxReceiveChunk = 64 * 1024;
// Open connections at once; more are refused on accept, since each can buffer a request until its time is up.
constexpr std::size_t kMaxConnections = 32;

// Whether to read from a new client at all. Drops outsiders before a byte is read; decide() checks again per request.
bool admitConnection(const std::string& clientIp, std::size_t openConnections);

class ConnectionSession {
public:
    enum class Action {
        Receive,        // Read on
        Respond,        // Send response, then close
        SendPage,       // Send pageResponse(), then close
        RunRoute,       // Run route with request on the main thread, send what it returns, then close
        Close
    };
    struct Step {
        Action action = Action::Close;
        Response response;
        Route route = Route::State;
        Request request;
    };

    explicit ConnectionSession(std::string clientIp) : clientIp_(std::move(clientIp)) {}

    // With what a read returned. ended: the client sends no more. token is the pairing token of this moment.
    // Only Receive asks for another call; after any other action the answer is Close, so that no request runs twice.
    Step received(std::string_view bytes, bool ended, const std::string& token);

private:
    std::string clientIp_;
    std::string buffer_;
    bool done_ = false;
};

// The web page with the headers that restrict it, or a 500 without one.
Response pageResponse(std::optional<std::string> html);

JL_COMPONENT_END
