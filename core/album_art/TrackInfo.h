#pragma once

#include "common/Path.h"

JL_COMPONENT_BEGIN(album_art)

// What an online search, the save dialog and the embedding need of a track, read once when they start.
struct TrackInfo {
    std::string artist, albumArtist, album, title;                 // albumArtist: the artist if the track names none
    std::optional<std::string> releaseId, releaseGroupId, discogsReleaseId;
    std::optional<std::string> file, folder;                       // none for streams, and in archives
    std::string location;                                          // what the host calls the track, byte for byte
    std::uint32_t subsong = 0;                                     // and which one in that file
    int year = 0, albumTracks = 0;                                 // of the album, if its folder was read first. 0: unknown

    bool searchable() const { return !(artist.empty() && albumArtist.empty()) && !album.empty(); }
    bool hasMusicBrainzIds() const { return (releaseId && !releaseId->empty()) || (releaseGroupId && !releaseGroupId->empty()); }
};

// The file of a foobar2000 location: "file://" and a plain path, or the path alone. It is no URL: "%" and "#" are part of
// the name. Nothing for other schemes and for paths that aren't absolute.
std::optional<std::string> localFile(std::string_view location, path::Style style = path::kNative);

// Works out what follows from the rest: the album artist, the location, the file and its folder. nativePath: the file as the
// host finds it, byte for byte, if it does. For files on external and network volumes of the Mac the location doesn't tell it.
TrackInfo completed(TrackInfo info, std::string_view location, path::Style style = path::kNative, const std::optional<std::string>& nativePath = {});

// firstValue gives the first value of a field, or null. Of several names for one field, the first that isn't empty counts,
// even if its text turns out to be unreadable.
TrackInfo readTrackInfo(const std::function<const char*(const char* field)>& firstValue, const char* location,
                        path::Style style = path::kNative, const std::optional<std::string>& nativePath = {});

JL_COMPONENT_END
