#pragma once

#include "album_art/ArtworkSource.h"

#include <algorithm>
#include <array>

JL_COMPONENT_BEGIN(album_art)

// When a request that a busy server refused, or that got no answer in time, is sent again. One for each request.
class Retry {
public:
    static constexpr std::array<Millis, 5> kWaits{Millis(2000), Millis(3000), Millis(5000), Millis(8000), Millis(10000)};   // all in one hand search
    static constexpr Millis kLongestAsked{30000};                  // by the server, in Retry-After

    // left: of the time for all of it. Nothing: the reply is the last word.
    std::optional<Millis> next(const SourceReply& reply, Millis left) {
        const bool again = reply.busy() || (reply.error && reply.error->code == ArtworkError::Timeout);
        if (!again || tries_ == kWaits.size()) return std::nullopt;
        const Millis wait = std::max(kWaits[tries_], reply.retryAfter.value_or(Millis(0)));   // MusicBrainz, when it is overloaded, asks for 1 s each time
        if (wait > kLongestAsked || wait >= left) return std::nullopt;
        ++tries_;
        return wait;
    }

private:
    std::size_t tries_ = 0;
};

JL_COMPONENT_END
