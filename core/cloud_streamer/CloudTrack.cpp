//
//  CloudTrack.cpp
//  cloud_streamer
//
//  Track model for cloud search results
//

#include "cloud_streamer/CloudTrack.h"
#include "cloud_streamer/URLUtils.h"
#include "common/DateTime.h"

JL_COMPONENT_BEGIN(cloud_streamer)

std::string trackAddressFor(const std::string& webURL) {
    if (webURL.empty()) return "";
    std::string internal = URLUtils::webURLToInternalScheme(webURL);
    return internal.empty() ? webURL : internal;
}

std::string formattedDuration(const CloudTrack& track) {
    return track.duration <= 0 ? "--:--" : clockLength(track.duration);
}

std::string displayTitle(const CloudTrack& track) {
    return track.artist.empty() ? track.title : track.title + " - " + track.artist;
}

std::string playableLocation(const CloudTrack& track) {
    return track.internalURL.empty() ? track.webURL : track.internalURL;
}

JL_COMPONENT_END
