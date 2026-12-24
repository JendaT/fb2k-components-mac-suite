//
//  YouTubeLink.h
//  cloud_streamer
//
//  What a resolved YouTube audio link says about itself. Header-only, no SDK.
//

#pragma once

#include "common/Base.h"
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <string>

JL_COMPONENT_BEGIN(cloud_streamer)

// How long the link may be cached, in seconds: until five minutes before the
// time in its own expire= parameter (about six hours in all), an hour when it
// has none, 0 when it is over.
inline int youTubeLinkTTL(const std::string& link, int64_t nowUnix) {
    size_t at = link.find("?expire=");
    if (at == std::string::npos) at = link.find("&expire=");
    if (at == std::string::npos) return 3600;
    const int64_t expires = std::strtoll(link.c_str() + at + 8, nullptr, 10);
    return (int)std::clamp<int64_t>(expires - nowUnix - 300, 0, 24 * 3600);
}

// WebM (Opus) or else MP4 (AAC): the link names its type, as mime=audio%2Fwebm.
inline bool youTubeLinkIsWebM(const std::string& link) {
    return link.find("mime=audio%2Fwebm") != std::string::npos || link.find("mime=audio/webm") != std::string::npos;
}

// Seconds until the link works. YouTube turns some of its links on only a few
// seconds after the lookup and refuses them before; yt-dlp says when. 0 when it
// already works, and never more than half a minute, whatever the clock says.
inline double youTubeLinkWait(double availableAt, double nowUnix) {
    return std::clamp(availableAt - nowUnix, 0.0, 30.0);
}

JL_COMPONENT_END
