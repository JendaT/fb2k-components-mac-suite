//
//  RoleReads.h
//  foo_simplaylist_mac
//
//  What a panel reads of the play router's two playlists, decided here from what it is given (p7-design 3.9):
//
//  - heldLabel (K18, D238; W14's rule, moved here at W17 to be tested): the label a role panel's band shows for its
//    playlist, the origin's, only while the playlist holds the list that origin was written with: its count, then, only
//    when that matches, its order hash over every track (jl_router::holdsList). Empty with no origin, one that records no
//    list, or another list held (after the Browser's undo or any edit): the band then says plain "Browser" or "Now
//    Playing", never a label naming a list it no longer holds. From W18b the hash is skipped when the reads already know
//    the playlist holds that origin's list (knownHeld: core/simplaylist/RoleListMemo.h, a list SimPlaylist's router has just written,
//    or one a hash found held, with no item event since); a hash that finds it held is noted (noteHeld), so the next
//    check doesn't hash again.
//  - heldRadio (S50): the entity of the source's radio a playlist holds: its origin's, when that is a radio's and the
//    playlist holds its tracks. Either it was found to hold the origin's list, as heldLabel reads it, and no track was
//    added or removed since (knownRadio), so a radio that was only sorted is one still; or that check says so now, and is
//    noted (noteRadio). A restart forgets, and a sorted radio is then none. The entity first, so another list costs no hash.
//  - browserEcho (W17, D225): while Now Playing plays a track it was filled with from the Browser's current Show, the
//    row a panel showing the Browser marks. For a panel showing playlist shown: the playing item, when the playing
//    playlist is the router's Now Playing and shown is its Browser (each the role's resolved owner, K15), and
//    jl_router::echoIndex says yes to both origins and the Browser's count, and the two playlists hold the same track at
//    that item (the same-handle check, which also catches a sorted Now Playing); none otherwise.
//
//  Each read comes only when the ones before leave the answer open: with Browsing off nothing but the mode, the echo with
//  nothing playing nothing more than the playing item's place, the label's order hash only at a matching count and a list
//  not known held.
//  Integration/PlayRouterService.mm gives the SDK's and the router's reads (heldOriginLabel, browserEchoAt);
//  Tests/RoleReadsTests.cpp a fake that logs them. Reads:
//    bool browsingOn()                                          the mode as the router last applied it
//    std::optional<std::pair<size_t, size_t>> playingItem()     the playing playlist and item, none with nothing playing
//    std::optional<size_t> find(jl_router::Role)                the role's resolved owner, none without one
//    std::optional<jl_router::Origin> origin(size_t playlist)   its origin, none without one that reads back
//    size_t itemCount(size_t playlist)
//    uint64_t orderHash(size_t playlist)                        jl_router::orderHashAdd over every track's trackKey
//    bool knownHeld(size_t playlist, const jl_router::Origin &) whether it is known to hold that origin's list, no hash
//    void noteHeld(size_t playlist, const jl_router::Origin &)  a hash found it held: known from now on, until an edit
//    bool knownRadio(size_t playlist, const jl_router::Origin &) whether it held that origin's list, and no track was added
//                                                               or removed since
//    void noteRadio(size_t playlist, const jl_router::Origin &) it holds that list now
//    bool sameTrack(size_t a, size_t b, size_t item)            the same track at item in both playlists
//  heldLabel reads only browsingOn, origin, itemCount, knownHeld and orderHash, and calls noteHeld. heldRadio reads the
//  same but browsingOn, which its caller has asked, and knownRadio before them, and calls noteRadio.
//
//  Pure C++, as the router's core. Hidden visibility, as that header's body is (D218): nothing here is exported, and an
//  instantiation with a type of one .mm stays in it.
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"
#include "simplaylist/SourceRelations.h"
#include "CoreNames.h"

#include <cstddef>
#include <optional>
#include <string>
#include <utility>

#pragma GCC visibility push(hidden)

namespace simplaylist {

// Whether the playlist still holds the list its origin was written with.
template <class Reads>
bool holdsOrigin(Reads &reads, size_t playlist, const jl_router::Origin &origin) {
    if (!origin.hasList) return false;
    const size_t count = reads.itemCount(playlist);
    if (count != origin.count) return false;
    // W18b: a list known held, with no edit since, needs no hash over every track.
    if (reads.knownHeld(playlist, origin)) return true;
    if (!jl_router::holdsList(origin, count, reads.orderHash(playlist))) return false;
    reads.noteHeld(playlist, origin);
    return true;
}

template <class Reads>
std::string heldLabel(Reads &reads, size_t playlist) {
    if (!reads.browsingOn()) return std::string();
    const std::optional<jl_router::Origin> origin = reads.origin(playlist);
    return origin && holdsOrigin(reads, playlist, *origin) ? origin->label : std::string();
}

// Empty for no radio, or one no longer held.
template <class Reads>
std::string heldRadio(Reads &reads, size_t playlist) {
    const std::optional<jl_router::Origin> origin = reads.origin(playlist);
    if (!origin || !SourceRelations::isRadioEntity(origin->entity)) return std::string();
    if (reads.knownRadio(playlist, *origin)) return origin->entity;
    if (!holdsOrigin(reads, playlist, *origin)) return std::string();
    reads.noteRadio(playlist, *origin);
    return origin->entity;
}

template <class Reads>
std::optional<size_t> browserEcho(Reads &reads, size_t shown) {
    if (!reads.browsingOn()) return std::nullopt;
    const std::optional<std::pair<size_t, size_t>> playing = reads.playingItem();
    // The Browser never plays (D206): a panel whose own playlist plays shows the playing row, not an echo.
    if (!playing || playing->first == shown) return std::nullopt;
    const std::optional<size_t> nowPlaying = reads.find(jl_router::Role::NowPlaying);
    if (!nowPlaying || *nowPlaying != playing->first) return std::nullopt;
    const std::optional<size_t> browser = reads.find(jl_router::Role::Browser);
    if (!browser || *browser != shown) return std::nullopt;
    const std::optional<jl_router::Origin> nowPlayingOrigin = reads.origin(*nowPlaying);
    if (!nowPlayingOrigin) return std::nullopt;
    const std::optional<jl_router::Origin> browserOrigin = reads.origin(shown);
    if (!browserOrigin) return std::nullopt;
    const size_t item = playing->second;
    const size_t count = reads.itemCount(shown);
    // Everything but the track itself first, so the two handle reads come only when they decide it.
    if (!jl_router::echoIndex(&*nowPlayingOrigin, &*browserOrigin, item, count, true)) return std::nullopt;
    if (!reads.sameTrack(shown, *nowPlaying, item)) return std::nullopt;
    return item;
}

}  // namespace simplaylist

#pragma GCC visibility pop
