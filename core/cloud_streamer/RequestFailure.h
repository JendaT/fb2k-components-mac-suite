#pragma once
#include "common/Http.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Why a request got no answer, for the user: the system's words, or these where it gave none.
inline std::string requestFailure(const Error& error, const char* timeout = "The request timed out.",
                                  const char* otherwise = "the request failed") {
    if (const std::string_view reason = failureReason(error); !reason.empty()) return std::string(reason);
    return error.kind == ErrorKind::Timeout ? timeout : otherwise;
}
JL_COMPONENT_END
