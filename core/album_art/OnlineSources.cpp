#include "album_art/OnlineSources.h"
#include "album_art/CoverArtArchive.h"
#include "album_art/Deezer.h"
#include "album_art/ITunes.h"

JL_COMPONENT_BEGIN(album_art)

ArtworkSources makeOnlineSources(const OnlineServices& s) {
    return {
        std::make_shared<CoverArtArchive>(s.http, s.executor, std::make_shared<MusicBrainz>(s.http, s.executor, s.clock, s.musicBrainzUserAgent)),
        std::make_shared<AlbumSearchSource>(kITunes, s.http, s.executor),
        std::make_shared<AlbumSearchSource>(kDeezer, s.http, s.executor),
        std::make_shared<TidalArt>(s.http, s.executor, s.clock, s.tidalCredentials, s.region),
    };
}

JL_COMPONENT_END
