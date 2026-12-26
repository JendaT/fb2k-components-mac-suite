#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/ArtworkType.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

// What the automatic covers and the list of saved ones have to say about an album.
struct AlbumNote {
    std::string line;                                              // empty: nothing
    std::string undo;                                              // SavedCover::file of what can be taken back, or empty
    bool undoIsFront = true;
};

// The panel's context menu.
struct ArtMenuState {
    bool hero = true;
    std::vector<int> heroTypes;                                    // the pictures there are; the others are off
    int heroShown = -1;
    ArtworkType classicType = ArtworkType::Front;
    Slideshow slideshow;
    bool hasTrack = false, online = true;
    AlbumNote album;
    std::string selected;                                          // AutoCovers::selected
};
std::vector<MenuItem> artMenu(const ArtMenuState& state);

struct ArtMenuChoice {
    enum class What { None, View, HeroType, ClassicType, Slideshow, Interval, FetchMissing, Refresh, Preferences, Undo, Automatic, StopSelected } what = What::None;
    int value = 0;                                                 // a ViewChoice, an ArtworkType, seconds
    bool operator==(const ArtMenuChoice&) const = default;
};
ArtMenuChoice artMenuChoice(int id);                               // of an item of artMenu

JL_COMPONENT_END
