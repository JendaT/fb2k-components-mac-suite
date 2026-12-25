//
//  BrowsingVerbs.cpp
//  foo_simplaylist_mac
//

#include "BrowsingVerbs.h"

#include "ConfigStore.h"
#include "SdkPlaylists.h"
#include "simplaylist/RoleReads.h"
#include "simplaylist/SearchOrigin.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The router's origin property on a playlist. {DD853FBA-303E-46A6-86E4-6E6BD2010B53}
constexpr GUID kOriginProperty = {0xDD853FBA, 0x303E, 0x46A6, {0x86, 0xE4, 0x6E, 0x6B, 0xD2, 0x01, 0x0B, 0x53}};

// The origin from the property itself: not through the router, which may be inside its own write, and whatever the mode.
std::optional<router::Origin> originProperty(size_t playlist) {
    pfc::array_t<uint8_t> bytes;
    if (!playlist_manager_v2::get()->playlist_get_property(playlist, kOriginProperty, bytes)) return std::nullopt;
    return router::decodeOrigin(bytes.get_ptr(), bytes.get_size());
}

RoleList roleListOf(const router::Origin &origin) { return RoleList{origin.gen, origin.count, origin.order}; }

router::Role routerRole(PanelRole role) { return role == PanelRole::Browser ? router::Role::Browser : router::Role::NowPlaying; }

uint64_t trackKeyOf(const metadb_handle_ptr &track) {
    const playable_location &location = track->get_location();
    const char *path = location.get_path();
    return router::trackKey(path ? std::string_view(path) : std::string_view(), location.get_subsong());
}

metadb_handle_list allTracks(size_t playlist) {
    metadb_handle_list tracks;
    playlist_manager::get()->playlist_get_all_items(playlist, tracks);
    return tracks;
}

}  // namespace

TrackSet trackSetOf(metadb_handle_list_cref tracks) {
    TrackSet set;
    for (size_t i = 0; i < tracks.get_count(); i++) set.add(trackKeyOf(tracks[i]));
    return set;
}

// What simplaylist/RoleReads.h asks for.
struct BrowsingVerbs::RoleReads {
    BrowsingVerbs &verbs;

    bool browsingOn() { return verbs.browsingOn(); }
    std::optional<std::pair<size_t, size_t>> playingItem() {
        t_size playlist = SIZE_MAX, item = SIZE_MAX;
        if (!playlist_manager::get()->get_playing_item_location(&playlist, &item)) return std::nullopt;
        return std::pair<size_t, size_t>(playlist, item);
    }
    std::optional<size_t> find(router::Role role) { return verbs.m_host.router.find(role); }
    std::optional<router::Origin> origin(size_t playlist) { return verbs.m_host.router.origin(playlist); }
    size_t itemCount(size_t playlist) { return playlist_manager::get()->playlist_get_item_count(playlist); }
    uint64_t orderHash(size_t playlist) {
        verbs.m_host.trace.hashBegins(true);
        const metadb_handle_list tracks = allTracks(playlist);
        uint64_t order = router::kOrderHashEmpty;
        for (size_t i = 0; i < tracks.get_count(); i++) order = router::orderHashAdd(order, trackKeyOf(tracks[i]));
        verbs.m_host.trace.hashEnded(tracks.get_count(), true);
        return order;
    }
    bool knownHeld(size_t playlist, const router::Origin &origin) {
        const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
        return ref && verbs.m_heldLists.holds(*ref, roleListOf(origin), [this](const PlaylistRef &at, uint64_t sequence) {
            return verbs.m_host.layouts.markedSince(at, sequence);
        });
    }
    void noteHeld(size_t playlist, const router::Origin &origin) {
        const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
        const std::optional<uint64_t> marks = verbs.m_host.layouts.markSequenceIfStore();
        if (ref && marks) verbs.m_heldLists.note(*ref, roleListOf(origin), *marks);
    }
    bool knownRadio(size_t playlist, const router::Origin &origin) {
        const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
        return ref && verbs.m_radios.holds(*ref, roleListOf(origin), [this](const PlaylistRef &at, uint64_t mark) {
            return verbs.m_host.layouts.setMark(at) != mark;
        });
    }
    void noteRadio(size_t playlist, const router::Origin &origin) {
        if (const std::optional<PlaylistRef> ref = playlistRefAt(playlist)) {
            verbs.m_radios.note(*ref, roleListOf(origin), verbs.m_host.layouts.setMark(*ref));
        }
    }
    // One handle each; a metadb handle is one object per location, so equal pointers are the same track.
    bool sameTrack(size_t a, size_t b, size_t item) {
        auto manager = playlist_manager::get();
        metadb_handle_ptr first, second;
        return manager->playlist_get_item_handle(first, a, item) && manager->playlist_get_item_handle(second, b, item) &&
               first == second;
    }
};

struct BrowsingVerbs::RadioReads : RoleReads {
    std::optional<router::Origin> origin(size_t playlist) { return originProperty(playlist); }
};

// What holdsShow (simplaylist/ShowHold.h) asks for, of the Browser the router finds.
struct BrowsingVerbs::HoldReads {
    BrowsingVerbs &verbs;
    const std::optional<size_t> browser = verbs.m_host.router.find(router::Role::Browser);

    std::optional<uint64_t> generation() {
        const std::optional<router::Origin> origin = browser ? verbs.m_host.router.origin(*browser) : std::nullopt;
        return origin ? std::optional<uint64_t>(origin->gen) : std::nullopt;
    }
    uint64_t setMark() {
        const std::optional<PlaylistRef> ref = playlistRefAt(*browser);
        return ref ? verbs.m_host.layouts.setMark(*ref) : 0;
    }
    uint64_t count() { return playlist_manager::get()->playlist_get_item_count(*browser); }
    uint64_t setHash() {
        verbs.m_host.trace.hashBegins(false);
        const metadb_handle_list tracks = allTracks(*browser);
        verbs.m_host.trace.hashEnded(tracks.get_count(), false);
        return trackSetOf(tracks).hash;
    }
};

void BrowsingVerbs::stop() {
    m_host.router.stop();
    m_on.store(false, std::memory_order_relaxed);
}

void BrowsingVerbs::applied(bool on) {
    m_on.store(on, std::memory_order_relaxed);
    m_applied.store(true, std::memory_order_relaxed);
}

void BrowsingVerbs::originWritten(size_t playlist) {
    const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
    if (!ref) return;
    const std::optional<router::Origin> origin = originProperty(playlist);
    const std::optional<uint64_t> marks = m_host.layouts.markSequenceIfStore();
    // Any other origin forgets the playlist, so a later one written without its list can't pass as held.
    const bool held = origin && origin->hasList &&
                      origin->count == playlist_manager::get()->playlist_get_item_count(playlist);
    // A radio's too, so one sorted before anything asked is still known.
    if (held && SourceRelations::isRadioEntity(origin->entity)) {
        m_radios.note(*ref, roleListOf(*origin), m_host.layouts.setMark(*ref));
    }
    if (!held || !marks) {
        m_heldLists.forget(*ref);
        return;
    }
    m_heldLists.note(*ref, roleListOf(*origin), *marks);
}

int64_t BrowsingVerbs::storedMode() { return simplaylist_config::getSharedConfigInt(router::kModeKey, 0); }

bool BrowsingVerbs::storeMode(int64_t mode) {
    const bool confirmed = simplaylist_config::setSharedConfigIntConfirmed(router::kModeKey, mode);
    browsingChanged();
    return confirmed;
}

router::Role BrowsingVerbs::roleOf(size_t playlist) {
    return browsingOn() ? m_host.router.roleOf(playlist) : router::Role::None;
}

std::optional<router::Origin> BrowsingVerbs::originOf(size_t playlist) {
    return browsingOn() ? m_host.router.origin(playlist) : std::nullopt;
}

std::optional<size_t> BrowsingVerbs::find(PanelRole role) {
    return browsingOn() ? m_host.router.find(routerRole(role)) : std::nullopt;
}

std::optional<size_t> BrowsingVerbs::ensure(PanelRole role, RoleEnsure why) {
    if (!browsingOn()) return std::nullopt;
    return m_host.router.ensure(routerRole(role), why == RoleEnsure::UserAsked ? router::CreateWhy::UserAsked
                                                                               : router::CreateWhy::PanelOpen);
}

std::optional<PlaylistRef> BrowsingVerbs::owner(PanelRole role) const {
    m_host.trace.ownerRead();
    const std::optional<GUID> guid = simplaylist_config::getSharedConfigGuid(router::ownerKey(routerRole(role)));
    return guid ? std::optional<PlaylistRef>(PlaylistRef::fromGuid(*guid)) : std::nullopt;
}

bool BrowsingVerbs::ownerRecorded(PanelRole role) {
    return browsingOn() && simplaylist_config::getSharedConfigGuid(router::ownerKey(routerRole(role))).has_value();
}

bool BrowsingVerbs::playFromBrowser(size_t browser, size_t item) {
    if (!browsingOn()) return false;
    if (m_host.router.roleOf(browser) != router::Role::Browser) return false;
    if (item >= playlist_manager::get()->playlist_get_item_count(browser)) return false;
    const metadb_handle_list tracks = allTracks(browser);
    const router::Origin origin = m_host.router.origin(browser).value_or(router::Origin());
    m_host.trace.playBegins(item, false);
    const router::Result result = m_host.router.forkFromBrowser(tracks, item, origin);
    m_host.trace.playEnded(result, item, false);
    return result == router::Result::Done;
}

metadb_handle_list BrowsingVerbs::tracksAt(size_t playlist, const std::vector<size_t> &positions) {
    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(playlist);
    metadb_handle_list tracks;
    for (size_t position : positions) {
        metadb_handle_ptr track;
        if (position < count && manager->playlist_get_item_handle(track, playlist, position)) tracks.add_item(track);
    }
    return tracks;
}

bool BrowsingVerbs::queueTracks(size_t playlist, const std::vector<size_t> &positions) {
    if (!browsingOn() || playlist >= playlist_manager::get()->get_playlist_count()) return false;
    return m_host.router.addToQueue(tracksAt(playlist, positions)) == router::Result::Done;
}

bool BrowsingVerbs::showTracks(size_t playlist, const std::vector<size_t> &positions) {
    if (!browsingOn()) return false;
    auto manager = playlist_manager::get();
    if (playlist >= manager->get_playlist_count()) return false;
    if (m_host.router.roleOf(playlist) == router::Role::Browser) return false;
    const metadb_handle_list tracks = tracksAt(playlist, positions);
    if (tracks.get_count() == 0) return false;
    pfc::string8 name;
    manager->playlist_get_name(playlist, name);
    router::Origin origin;
    origin.source = m_host.componentFile;
    origin.kind = "playlist";
    origin.label = name.c_str();
    m_host.trace.showBegins(false);
    const router::Result result = m_host.router.show(tracks, origin);
    m_host.trace.showEnded(result, false);
    return result == router::Result::Done;
}

router::Origin BrowsingVerbs::foundOrigin(const FoundShow &show) const {
    return SearchSession::searchOrigin(m_host.componentFile, show.label, show.query, show.entity, show.containerKind,
                                       show.containerId);
}

bool BrowsingVerbs::holds(ShowHold &hold) {
    if (!browsingOn()) return false;
    HoldReads reads{*this};
    return holdsShow(hold, reads);
}

BrowserContent BrowsingVerbs::browserContent() {
    HoldReads reads{*this};
    return reads.browser ? BrowserContent{reads.generation(), reads.setMark()} : BrowserContent{};
}

bool BrowsingVerbs::showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set,
                              std::optional<ShowHold> &hold) {
    if (!browsingOn() || tracks.get_count() == 0) return false;
    const metadb_handle_list items(tracks);
    m_host.trace.showBegins(true);
    const router::Result result = m_host.router.show(items, foundOrigin(show));
    m_host.trace.showEnded(result, true);
    if (result != router::Result::Done) return false;
    std::optional<uint64_t> setHash;
    if (set) {
        setHash = set->hash;
    } else if (tracks.get_count() <= kInlineSetTracks) {
        setHash = trackSetOf(tracks).hash;
    }
    HoldReads reads{*this};
    const std::optional<uint64_t> generation = reads.generation();
    hold = generation ? showHoldOf(*generation, reads.count(), tracks.get_count(), setHash, reads.setMark()) : std::nullopt;
    return true;
}

bool BrowsingVerbs::playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single) {
    if (!browsingOn() || start >= tracks.get_count()) return false;
    const metadb_handle_list items(tracks);
    const router::Origin origin = foundOrigin(show);
    m_host.trace.playBegins(start, true);
    const router::Result result =
        m_host.router.play(items, start, origin, single ? router::Context::Single : router::Context::List);
    m_host.trace.playEnded(result, start, true);
    return result == router::Result::Done;
}

bool BrowsingVerbs::queueFound(metadb_handle_list_cref tracks) {
    if (!browsingOn() || tracks.get_count() == 0) return false;
    const router::Result result = m_host.router.addToQueue(metadb_handle_list(tracks));
    m_host.trace.foundQueued(result);
    return result == router::Result::Done;
}

std::optional<size_t> BrowsingVerbs::save(size_t playlist, const std::string &name) {
    if (!browsingOn() || name.empty()) return std::nullopt;
    if (m_host.router.roleOf(playlist) == router::Role::None) return std::nullopt;
    // Before the save. Now Playing's too: a play from the Browser takes its origin along.
    RoleReads reads{*this};
    const std::string_view kind = SearchSession::savedRadioKind(heldRadio(reads, playlist));
    const std::optional<size_t> saved = m_host.router.save(playlist, name);
    const std::optional<PlaylistRef> ref = saved && !kind.empty() ? playlistRefAt(*saved) : std::nullopt;
    if (ref) m_host.markSavedRadio(*ref, kind);
    return saved;
}

std::string BrowsingVerbs::heldLabel(size_t playlist) {
    RoleReads reads{*this};
    return jl::simplaylist::heldLabel(reads, playlist);
}

bool BrowsingVerbs::browserHoldsRadio() {
    const std::optional<PlaylistRef> browser = owner(PanelRole::Browser);
    const size_t playlist = browser ? playlistIndexOf(*browser) : SIZE_MAX;
    if (playlist == SIZE_MAX) return false;
    RadioReads reads{{*this}};
    return !heldRadio(reads, playlist).empty();
}

std::optional<size_t> BrowsingVerbs::browserEcho(size_t playlist) {
    RoleReads reads{*this};
    return jl::simplaylist::browserEcho(reads, playlist);
}

JL_COMPONENT_END
