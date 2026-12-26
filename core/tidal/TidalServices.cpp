//
//  TidalServices.cpp
//

#include "tidal/TidalServices.h"

JL_COMPONENT_BEGIN(tidal)

static TrackSeeder seederOf(const StreamResolver &streams) {
    return [streams](const ListOf<Track> &tracks) { streams.seedTracks(tracks); };
}

TidalServices::TidalServices(const ApiClient &api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                             std::shared_ptr<StreamCache> streamCache, StreamHost host, SessionCheck hasSession)
    : streams(api, std::move(clock), std::move(streamCache), std::move(host)), albumArtists(api), albumTracks(api, seederOf(streams)),
      search(std::make_shared<const SearchService>(api, executor, hasSession, seederOf(streams))),
      sourceSearch(std::make_shared<const SearchService>(api.sourceClient(), executor, hasSession, seederOf(streams))),
      sourceResolve(std::make_shared<const ResolveService>(api.sourceClient(), executor, hasSession, seederOf(streams), albumArtists)) {
    api.setAlbumNoter(albumArtists.noter());
}

JL_COMPONENT_END
