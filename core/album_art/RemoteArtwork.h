#pragma once

#include "album_art/AlbumMatch.h"
#include "album_art/ArtworkType.h"
#include "common/Geometry.h"

JL_COMPONENT_BEGIN(album_art)

// The kinds of picture the services have. The numbers order the results of a search.
enum class RemoteType : int { Front = 0, Back, Disc, Icon, Artist, Booklet, Other };

const char* remoteTypeName(RemoteType type);                       // "Front", for buttons
const char* remoteTypeDisplayName(RemoteType type);                // "Front Cover"
const char* remoteTypeFileName(RemoteType type);                   // "front", without an extension

// The codes of the errors a search, a save or an embedding ends with.
enum class ArtworkError : int {
    NetworkUnavailable = 1001, Timeout = 1002, ApiError = 1003, RateLimited = 1004, NoResults = 1005, InvalidMetadata = 1006, SignedOut = 1007,
    SaveFailed = 2001, FileReadOnly = 2002, EmbedFailed = 2003, ImageTooLarge = 2004,
};

// One picture that a service offers.
inline std::string imagesFound(std::size_t n) { return std::to_string(n) + (n == 1 ? " image found" : " images found"); }

struct RemoteArtwork {
    std::string sourceId, sourceName;                              // "caa", "Cover Art Archive"
    std::optional<std::string> thumbnailUrl, fullUrl;              // none: the service's link was no URL
    std::vector<std::string> largerUrls;                           // than fullUrl, the largest first. The service may not have them
    Size resolution;                                               // 0 x 0 if the service doesn't say
    RemoteType type = RemoteType::Front;
    std::optional<std::string> imageHash;                          // SHA-256 of the thumbnail, lower-case hex
    std::vector<std::string> variants;                             // "Vinyl", "Limited Edition"
    AlbumClaim claim;
    Match match;                                                   // the claim against the user's album

    std::string resolutionText() const;                            // "1200x1200" or "Unknown"
    std::string typeText() const;                                  // "Front Cover (Vinyl, Limited Edition)"

    // The same picture: by the hashes if both have one, else by the full link. Without either, not even equal to itself.
    bool operator==(const RemoteArtwork& other) const;
};

// The results of a search have those of other albums last. How many are to be shown at first: the rest, or all if there are no
// others.
std::size_t shownAtFirst(const std::vector<RemoteArtwork>& results);

JL_COMPONENT_END
