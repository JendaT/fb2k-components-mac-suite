#pragma once

#include "album_art/FolderFacts.h"

JL_COMPONENT_BEGIN(album_art)

struct TrackFact {
    int disc = 1, number = 0;                                      // 0: unknown, as in the rest
    std::string title;
    double seconds = 0;
};
using TrackList = std::vector<TrackFact>;

// The user's album. Without tracks it is known from one track's tags alone, and nothing can be proved.
struct AlbumFacts {
    std::string artist, album;
    bool various = false;                                          // no one artist
    int year = 0;
    std::optional<std::string> releaseId, releaseGroupId;          // MusicBrainz'
    TrackList tracks;
};
AlbumFacts factsOf(const TrackInfo& track);

// What a service says an offered picture belongs to.
struct AlbumClaim {
    std::string id;                                                // for ArtworkSource::tracks. Empty: its tracks can't be asked for
    std::string artist, album;
    int year = 0, trackCount = 0;                                  // the count may be wrong: only the real list decides
    bool byReleaseId = false, byGroupId = false;                   // found by what the tags name: that release, or its release group

    bool operator==(const AlbumClaim&) const = default;
};

// Exact: the tags name the release. Proved: the track list is the same. Possible: another edition, an incomplete album, or
// nothing that can be compared. Wrong: another album. Only the first two are safe without a person who looks.
enum class MatchLevel : int { Exact = 0, Proved, Likely, Possible, Wrong };
struct Match {
    MatchLevel level = MatchLevel::Possible;
    std::string reason;                                            // for the user; maybe empty

    bool operator==(const Match&) const = default;
};

// theirTracks: the whole list, or null if it isn't known.
Match matchAlbum(const AlbumFacts& mine, const AlbumClaim& theirs, const TrackList* theirTracks = nullptr);

// For a choice among albums of the same name: the less, the closer to one with so many tracks and of that year. 0: unknown.
std::pair<int, int> editionDistance(int tracks, int year, const AlbumClaim& theirs);
bool mayBeProved(const AlbumFacts& mine, const AlbumClaim& theirs);   // whether its track list is worth asking for

// A name in a form in which equal ones are mostly equal: words without case, marks, quotes, brackets, a leading "The", guests
// ("feat. ...") and what tells a remaster; "Pt. II" and "Part 2" alike. For artists, albums and tracks.
std::string matchKey(std::string_view name);

// The words of an album's title without those that only tell the edition, for a second search. Nothing if it has none of these.
std::optional<std::string> withoutEdition(std::string_view album);

struct FolderVerdict {
    bool oneAlbum = false;
    std::string why;                                               // not, for the user
    AlbumFacts album;                                              // only if it is one
};
FolderVerdict judgeFolder(const FolderFacts& folder);

JL_COMPONENT_END
