//
//  DownloadTags.cpp
//

#include "tidal/DownloadTags.h"

#include "tidal/ReleaseDate.h"
#include <cmath>

JL_COMPONENT_BEGIN(tidal)

Metadata downloadTags(const Track &track, const SaveAlbum &album) {
    Metadata tags;
    if (!track.title.empty()) tags.emplace_back("title", track.displayTitle());
    tags.emplace_back("artist", track.artist.value_or(""));
    tags.emplace_back("album", album.title);
    tags.emplace_back("album_artist", album.artist);
    if (track.trackNumber > 0) {
        tags.emplace_back("track", std::to_string(track.trackNumber) + (track.totalTracks > 0 ? "/" + std::to_string(track.totalTracks) : ""));
    }
    if (track.discNumber > 0) tags.emplace_back("disc", std::to_string(track.discNumber));
    if (const auto date = album.releaseDate ? album.releaseDate : track.releaseDate) tags.emplace_back("date", dateText(*date));
    tags.emplace_back("isrc", track.isrc.value_or(""));
    if (track.bpm > 0) tags.emplace_back("bpm", std::to_string(std::llround(track.bpm)));
    tags.emplace_back("copyright", track.copyright.value_or(""));
    // Lets Pull and Push recognise the saved file as this TIDAL track (see
    // DownloadLink.h). It survives intake's byte copy into the library. FLAC
    // only: the mp4 muxer drops these.
    tags.emplace_back(kMetadataTrackId, track.id);
    tags.emplace_back(kTagAlbumId, album.id);
    tags.emplace_back(kTagSource, kTagSourceValue);
    return tags;
}

Metadata idTags(const std::string &trackId, const std::string &isrc, const SaveAlbum &album) {
    Metadata tags{{std::string(kMetadataTrackId), trackId},
                  {"ISRC", isrc},
                  {"ALBUM ARTIST", album.artist},  // foobar2000's name for ALBUMARTIST and aART
                  {std::string(kTagAlbumId), album.id},
                  {std::string(kTagSource), std::string(kTagSourceValue)}};
    std::erase_if(tags, [](const auto &tag) { return tag.second.empty(); });
    return tags;
}

JL_COMPONENT_END
