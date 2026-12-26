#pragma once

#include "album_art/MusicBrainz.h"
#include "album_art/TidalArt.h"

JL_COMPONENT_BEGIN(album_art)

// What the searches share. MusicBrainz counts all requests, and a token of TIDAL's serves all.
struct OnlineServices {
    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<MusicBrainz> musicBrainz;
    std::shared_ptr<KeptTidalToken> tidalToken = std::make_shared<KeptTidalToken>();
    std::function<TidalCredentials()> tidalCredentials;
    std::function<std::shared_ptr<ArtworkSource>()> suiteTidal = {};   // through the suite's Tidal component. None if it isn't installed: then TidalArt
    std::function<std::string()> region;                           // "CZ"
    std::function<bool(const std::string& id)> sourceOn = {};      // what the user has set. None: all are on
};

using ArtworkSources = std::vector<std::shared_ptr<ArtworkSource>>;

// Cover Art Archive, TIDAL, iTunes, Deezer: of equal pictures the earlier source's comes first. Without those that are
// switched off. Made for each search, so that it can be cancelled alone.
ArtworkSources makeOnlineSources(const OnlineServices& services);

JL_COMPONENT_END
