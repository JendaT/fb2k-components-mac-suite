//
//  TidalServices.h
//
//  The component's services on one API client, put together
//

#pragma once

#include "tidal/AlbumTrackStore.h"
#include "tidal/ResolveService.h"
#include "tidal/StreamResolver.h"

JL_COMPONENT_BEGIN(tidal)

/// The search source gets services on the client's sourceClient(): its requests
/// take a gate of their own, never one of the slots the browser, lookups, sync
/// and playback share.
///
/// When foobar2000 quits, while the settings and the console still work:
/// setQuitting() first, then the source engine's and the lookups' shutdown, the
/// client's close(), and only then streams.shutdown(). The sign-in ends after
/// close(), see AuthFlow.h.
struct TidalServices {
    TidalServices(const ApiClient &api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                  std::shared_ptr<StreamCache> streamCache, StreamHost host, SessionCheck hasSession);

    const StreamResolver streams;
    /// Told of every album record that `api` reads.
    const AlbumArtistStore albumArtists;
    const AlbumTrackStore albumTracks;
    const std::shared_ptr<const SearchService> search;
    const std::shared_ptr<const SearchService> sourceSearch;
    const std::shared_ptr<const ResolveService> sourceResolve;
};

JL_COMPONENT_END
