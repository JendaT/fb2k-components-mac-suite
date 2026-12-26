#pragma once

#include "album_art/AutoCovers.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

// "Find Covers for Selected Albums", in the context menu of tracks in any list.

inline constexpr const char* kFindSelectedCommand = "Find Covers for Selected Albums";
inline constexpr const char* kUnsurePlaylist = "No Certain Cover";

struct SelectedAlbums {
    static constexpr std::size_t kMost = 200;                      // at a time, as each may take many requests
    std::vector<TrackInfo> tracks;                                 // the first one of each folder on a disk
    bool more = false;                                             // than kMost
};
// location: what the host calls the track of this number. info: read only for the tracks that are taken.
SelectedAlbums selectedAlbums(std::size_t count, const std::function<std::string(std::size_t)>& location, const std::function<std::optional<TrackInfo>(std::size_t)>& info,
                              path::Style style = path::kNative);

Prompt selectedQuestion(const SelectedAlbums& albums);
Prompt selectedResult(const SelectedReport& report);               // the second button, if there is one, opens those without a certain match in a playlist

struct SelectedParts {
    std::shared_ptr<AutoCovers> automatic;
    std::shared_ptr<Prompts> prompts;
    std::function<void(std::vector<TrackInfo> tracks)> openPlaylist;
};
// Asks, has them done one after the other, and says what became of them. Main thread; returns at once.
void findSelected(SelectedAlbums albums, SelectedParts parts);

JL_COMPONENT_END
