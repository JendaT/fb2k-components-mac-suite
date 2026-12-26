//
//  SearchResults.cpp
//  cloud_streamer
//
//  What yt-dlp and Mixcloud found, as the search's outcome
//

#include "cloud_streamer/SearchResults.h"
#include "cloud_streamer/TextRules.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// "" for what isn't text
static std::string clean(const std::string& text) { return textOf(text).value_or(""); }

SearchOutcome outcomeOf(const YtDlpSearchResult& result) {
    SearchOutcome out;
    if (!result.success) {
        out.error = result.error;
        out.message = result.errorMessage.empty() ? "Search failed" : clean(result.errorMessage);
        return out;
    }
    for (const auto& entry : result.entries) {
        CloudTrack track;
        track.title = clean(entry.title);
        track.artist = clean(entry.uploader);
        track.webURL = clean(entry.webpageUrl);
        track.internalURL = trackAddressFor(track.webURL);
        track.duration = entry.duration;
        track.trackId = clean(entry.trackId);
        track.thumbnailURL = clean(entry.thumbnailUrl);
        out.tracks.push_back(std::move(track));
    }
    return out;
}

SearchOutcome outcomeOf(const MixcloudSearchResult& result) {
    SearchOutcome out;
    if (!result.success) {
        out.error = result.error;
        out.networkDown = result.networkDown;
        out.message = result.errorMessage.empty() ? "Mixcloud search failed" : clean(result.errorMessage);
        return out;
    }
    for (const auto& info : result.tracks) {
        CloudTrack track;
        track.title = clean(info.name);
        track.artist = clean(info.displayName);
        track.webURL = clean(info.webURL());
        track.internalURL = clean(info.internalURL());
        track.duration = info.duration;
        track.trackId = clean(info.username + "/" + info.slug);  // a slug is unique only per user
        track.thumbnailURL = clean(info.thumbnailURL);
        out.tracks.push_back(std::move(track));
    }
    return out;
}

JL_COMPONENT_END
