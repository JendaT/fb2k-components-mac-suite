//
//  CloudTrack.h
//  cloud_streamer
//
//  Track model for cloud search results
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(cloud_streamer)

struct CloudTrack {
    std::string trackId;
    std::string title;
    std::string artist;
    std::string webURL;
    std::string internalURL;   // soundcloud://..., or the web address of what isn't a track
    std::string thumbnailURL;  // "" = none
    double duration = 0.0;     // seconds, 0 unknown

    bool operator==(const CloudTrack&) const = default;
};

// The internal address of a web address, as CloudTrack holds it
std::string trackAddressFor(const std::string& webURL);

// "3:45", "1:02:03", "--:--" when it isn't known
std::string formattedDuration(const CloudTrack& track);

// "Title - Artist"
std::string displayTitle(const CloudTrack& track);

// What is added to a playlist or dragged: the internal address, the web address without one
std::string playableLocation(const CloudTrack& track);

JL_COMPONENT_END
