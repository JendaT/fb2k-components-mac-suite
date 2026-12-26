#include "album_art/OnlineSources.h"
#include "album_art/CoverArtArchive.h"
#include "album_art/Deezer.h"
#include "album_art/ITunes.h"

JL_COMPONENT_BEGIN(album_art)

ArtworkSources makeOnlineSources(const OnlineServices& s) {
    std::shared_ptr<ArtworkSource> tidal = s.suiteTidal ? s.suiteTidal() : nullptr;
    if (!tidal) tidal = std::make_shared<TidalArt>(s.http, s.executor, s.clock, s.tidalToken, s.tidalCredentials, s.region);
    ArtworkSources sources = {
        std::make_shared<CoverArtArchive>(s.http, s.executor, s.clock, s.musicBrainz),
        std::move(tidal),
        std::make_shared<AlbumSearchSource>(kITunes, s.http, s.executor, s.clock),
        std::make_shared<AlbumSearchSource>(kDeezer, s.http, s.executor, s.clock),
    };
    if (s.sourceOn) std::erase_if(sources, [&](const auto& source) { return !s.sourceOn(source->id()); });
    return sources;
}

JL_COMPONENT_END
