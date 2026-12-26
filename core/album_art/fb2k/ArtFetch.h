#pragma once

#include <SDK/foobar2000.h>
#include "album_art/ArtworkType.h"
#include "album_art/FetchTickets.h"
#include "album_art/PanelModel.h"

JL_COMPONENT_BEGIN(album_art)

// What one fetch holds in its place in the shutdown gate: the track and an abort of its own.
struct ArtFetchWork {
    explicit ArtFetchWork(metadb_handle_ptr t) : track(std::move(t)) {}
    void stop() { abort.abort(); }
    metadb_handle_ptr track;
    abort_callback_impl abort;
};
using ArtTickets = FetchTickets<ArtFetchWork>;

// The process's own, never destroyed, like the gate. make() on the main thread.
ArtTickets& artTickets();

// The rest runs on a worker, inside a place in the gate.

// For the types from firstType up to endType. Null without a track; an error or an abort goes to the caller.
album_art_extractor_instance_v2::ptr openArt(const metadb_handle_ptr& track, int firstType, int endType, abort_callback& abort);

// These two write errors to the console until the shutdown begins; an abort goes nowhere: a newer fetch or the quit took over.

// The Classic view's fetch, with one extractor and one look at each type. Of the other types an error isn't written down.
ClassicArt fetchClassicArt(const metadb_handle_ptr& track, ArtworkType type, abort_callback& abort);

// The Hero view's fetch: one extractor for all the types, in the order of HeroArtSet.h's heroFetchInOrder, which says what
// onImage gets. Each type is on its own: a check or a query that fails counts as missing and the rest go on. onImage runs on
// the calling thread; after an abort it isn't called any more.
void fetchHeroArt(const metadb_handle_ptr& track, ArtworkType layoutType, int keepType, bool includeOthers, abort_callback& abort,
                  const OnHeroImage& onImage);

JL_COMPONENT_END
