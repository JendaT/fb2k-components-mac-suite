#pragma once

#include <SDK/foobar2000.h>
#include "album_art/ArtworkType.h"
#include "album_art/FetchTickets.h"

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

// The rest runs on a worker, inside a place in the gate. Errors go to the console until the shutdown begins; an abort goes
// nowhere: a newer fetch or the quit took over.

// The types the track has, in the order of the enum. After an error those found before it, and no line in the console: the
// fetch of the image reports the same error.
std::vector<int> availableTypes(const metadb_handle_ptr& track, abort_callback& abort);

// The picture's file, or null.
SharedBytes fetchArtwork(const metadb_handle_ptr& track, ArtworkType type, abort_callback& abort);

// The Hero view's fetch: one extractor for all the types, in the order of HeroArtSet.h's heroFetchInOrder, which says what
// onImage gets. Each type is on its own: a check or a query that fails counts as missing and the rest go on. onImage runs on
// the calling thread; after an abort it isn't called any more.
using OnHeroImage = std::function<void(const std::vector<int>& available, int type, SharedBytes bytes, bool first, SharedBytes paletteBytes)>;
void fetchHeroArt(const metadb_handle_ptr& track, ArtworkType layoutType, int keepType, bool includeOthers, abort_callback& abort,
                  const OnHeroImage& onImage);

JL_COMPONENT_END
