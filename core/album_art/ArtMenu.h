#pragma once

#include "album_art/ArtSettings.h"
#include "album_art/ArtworkType.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

// The panel's context menu.
struct ArtMenuState {
    bool hero = true;
    std::vector<int> heroTypes;                                    // the pictures there are; the others are off
    int heroShown = -1;
    ArtworkType classicType = ArtworkType::Front;
    Slideshow slideshow;
    bool hasTrack = false, online = true;
    bool saveRemembered = false;                                   // a save doesn't ask any more, which can be undone
};
std::vector<MenuItem> artMenu(const ArtMenuState& state);

struct ArtMenuChoice {
    enum class What { None, View, HeroType, ClassicType, Slideshow, Interval, FetchMissing, ResetSaveOptions, Refresh } what = What::None;
    int value = 0;                                                 // a ViewChoice, an ArtworkType, seconds
    bool operator==(const ArtMenuChoice&) const = default;
};
ArtMenuChoice artMenuChoice(int id);                               // of an item of artMenu

JL_COMPONENT_END
