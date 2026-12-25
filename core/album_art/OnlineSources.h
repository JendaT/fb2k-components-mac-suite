#pragma once

#include "album_art/ArtworkSource.h"
#include "album_art/TidalArt.h"

JL_COMPONENT_BEGIN(album_art)

struct OnlineServices {
    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::string musicBrainzUserAgent;
    std::function<TidalCredentials()> tidalCredentials;
    std::function<std::string()> region;                           // "CZ"
};

using ArtworkSources = std::vector<std::shared_ptr<ArtworkSource>>;

// Cover Art Archive, iTunes, Deezer, TIDAL: of equal pictures the earlier source's comes first. Made once for the
// process: MusicBrainz counts all requests, and so does TIDAL's token serve all.
ArtworkSources makeOnlineSources(const OnlineServices& services);

JL_COMPONENT_END
