#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(album_art)

// The three lines beside the cover. Empty ones take no room.
struct HeroText { std::string title, artist, album; bool operator==(const HeroText&) const = default; };

inline constexpr const char* kNotPlaying = "Not Playing";           // the title without a track
inline constexpr const char* kNoArtwork = "No Artwork";             // in place of a picture in Classic, unless there is the name of its type
inline constexpr const char* kDriveNotAvailable = "Drive not available";   // in place of a picture, in both views

JL_COMPONENT_END
