#pragma once
#include "common/DateTime.h"
JL_COMPONENT_BEGIN(biography)
inline constexpr std::string_view kLastFmApiBaseUrl = "https://ws.audioscrobbler.com/2.0/";
inline constexpr std::string_view kMusicBrainzApiBaseUrl = "https://musicbrainz.org/ws/2/";
inline constexpr std::string_view kWikidataApiUrl = "https://www.wikidata.org/w/api.php";
inline constexpr std::string_view kCommonsApiUrl = "https://commons.wikimedia.org/w/api.php";
inline constexpr std::string_view kFanartTvApiBaseUrl = "https://webservice.fanart.tv/v3/music/";
inline constexpr std::string_view kDeezerApiBaseUrl = "https://api.deezer.com/";
inline constexpr std::string_view kAudioDbApiBaseUrl = "https://www.theaudiodb.com/api/v1/json/";

struct RateLimit { double perSecond = 0; int burst = 0; };
inline constexpr RateLimit kLastFmRate{1, 5};
inline constexpr RateLimit kMusicBrainzRate{1, 1};                 // the service allows no bursts
inline constexpr RateLimit kAudioDbRate{0.5, 5};                   // 30 a minute
inline constexpr RateLimit kWikipediaRate{2, 10};                 // for Wikidata and Commons too
inline constexpr RateLimit kFanartTvRate{2, 5};                    // no documented limit
inline constexpr RateLimit kDeezerRate{5, 5};

inline constexpr std::chrono::seconds kWikimediaBusy{5};           // Wikimedia asks for at least this after a 429 without a Retry-After

inline constexpr std::chrono::seconds kDefaultRequestTimeout{30};
inline constexpr std::chrono::seconds kImageDownloadTimeout{60};
inline constexpr std::chrono::minutes kAskAgainAfter{10};           // after a failure, if the artist is shown again
inline constexpr std::chrono::hours kLastFmKept{30 * 24};              // its terms allow only temporary storage
inline constexpr std::int64_t kMaxDatabaseBytes = 100 * 1024 * 1024;
inline constexpr std::uint64_t kMaxPictureBytes = 200 * 1024 * 1024;

// Pictures that stand for "no picture": Last.fm's star, and Deezer's silhouette, which is served under the MD5 of nothing.
inline constexpr std::string_view kLastFmPlaceholderHash = "2a96cbd8b46e442fc41c2b86b821562f";
inline constexpr std::string_view kDeezerPlaceholderHash = "d41d8cd98f00b204e9800998ecf8427e";
JL_COMPONENT_END
