//
//  ApiReply.h
//  foo_jl_scrobble_mac
//
//  What comes back from Last.fm, or why nothing did
//

#pragma once

#include "common/Base.h"
#include "scrobble/LastFmErrors.h"

JL_COMPONENT_BEGIN(scrobble)

struct ApiError {
    enum class Source {
        LastFm,                                     // code is a LastFmErrorCode
        Network,                                    // no reply; code is the system's
        Reply,                                      // a reply that isn't JSON
        Cancelled
    } source = Source::LastFm;
    std::int64_t code = 0;
    std::string message;                            // shown to the user

    bool operator==(const ApiError&) const = default;
};

inline ApiError lastFmError(LastFmErrorCode code, std::string message) {
    return {ApiError::Source::LastFm, code, std::move(message)};
}

inline bool requiresReauth(const ApiError& e) {
    return e.source == ApiError::Source::LastFm && LastFmErrorRequiresReauth(static_cast<LastFmErrorCode>(e.code));
}

template <class T> struct ApiReply {
    T value{};
    std::optional<ApiError> error;
};
template <class T> using ApiDone = std::function<void(const ApiReply<T>&)>;

JL_COMPONENT_END
