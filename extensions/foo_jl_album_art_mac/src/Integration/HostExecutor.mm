//
//  HostExecutor.mm
//  foo_jl_album_art_mac
//
//  The Mac's executor for core/album_art/fb2k
//

#include "album_art/fb2k/HostExecutor.h"
#include "../Core/ArtFetchQueue.h"
#include "Services.h"

JL_COMPONENT_BEGIN(album_art)

Executor& hostExecutor() {
    static auto* const executor = new std::shared_ptr<Executor>(makeExecutor());
    return **executor;
}

void postFetch(Task fetch) {
    const auto kept = std::make_shared<const Task>(std::move(fetch));
    AlbumArtRunFetch(^{ (*kept)(); });
}

JL_COMPONENT_END
