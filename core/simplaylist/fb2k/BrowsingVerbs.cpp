//
//  BrowsingVerbs.cpp
//  foo_simplaylist_mac
//

#include "BrowsingVerbs.h"

#include "BrowserPlaylist.h"
#include "ConfigStore.h"
#include "SdkPlaylists.h"
#include "simplaylist/RoleReads.h"
#include "simplaylist/SearchOrigin.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The origin from the property itself: not through the router, which may be inside its own write, and whatever the mode.
std::optional<router::Origin> originProperty(size_t playlist) {
    pfc::array_t<uint8_t> bytes;
    if (!playlist_manager_v2::get()->playlist_get_property(playlist, kRouterOriginProperty, bytes)) return std::nullopt;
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

// The tracks' set hash, unless there are too many for main.
std::optional<uint64_t> inlineSetHash(metadb_handle_list_cref tracks) {
    if (tracks.get_count() > kInlineSetTracks) return std::nullopt;
    return trackSetOf(tracks).hash;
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

// The Browser's screen as it is, for the history (keepsCurrent's reads, and the entry). Each read is made once, and only when
// asked for. No list longer than kInlineSetTracks is hashed.
class BrowsingVerbs::Screen {
public:
    explicit Screen(BrowsingVerbs &verbs) : m_verbs(verbs), m_reads{verbs} {}

    bool intact() {
        if (!m_intact) m_intact = m_reads.browser && readIntact(*m_reads.browser);
        return *m_intact;
    }
    size_t count() { return m_reads.browser ? (size_t)m_reads.count() : 0; }
    std::string entity() { return origin() ? origin()->entity : std::string(); }
    std::optional<TrackSet> set() {
        if (!m_setRead) {
            m_setRead = true;
            // An intact Browser holds its Show's set, which was hashed when it was shown.
            const std::optional<ShowHold> &last = m_verbs.m_browserHold;
            const bool known = intact() && ofLastShow() && last->setHash;
            const std::optional<uint64_t> hash = known ? last->setHash : inlineSetHash(tracks());
            if (hash) m_set = TrackSet{count(), *hash};
        }
        return m_set;
    }
    BrowserScreen<metadb_handle_list> entry() {
        BrowserScreen<metadb_handle_list> screen;
        screen.intact = intact();
        screen.set = set();
        if (origin()) screen.origin = screen.intact ? *origin() : router::detail::withoutText(*origin());
        const size_t focus = playlist_manager::get()->playlist_get_focus_item(*m_reads.browser);
        if (focus < count()) screen.focus = focus;
        screen.tracks = tracks();
        return screen;
    }

private:
    BrowsingVerbs &m_verbs;
    HoldReads m_reads;
    std::optional<std::optional<router::Origin>> m_origin;
    std::optional<bool> m_intact;
    bool m_setRead = false;
    std::optional<TrackSet> m_set;
    std::optional<metadb_handle_list> m_tracks;

    const std::optional<router::Origin> &origin() {
        if (!m_origin) m_origin = m_reads.browser ? m_verbs.m_host.router.origin(*m_reads.browser) : std::nullopt;
        return *m_origin;
    }
    const metadb_handle_list &tracks() {
        if (!m_tracks) m_tracks = m_reads.browser ? allTracks(*m_reads.browser) : metadb_handle_list();
        return *m_tracks;
    }
    bool ofLastShow() {
        return m_verbs.m_browserHold && origin() && m_verbs.m_browserHold->generation == origin()->gen;
    }
    // The last Show's hold; with none, after a restart, whether the Browser holds the list its origin records. A list too
    // long to hash is intact only where that is known without.
    bool readIntact(size_t browser) {
        if (!origin()) return false;
        const bool hashes = count() <= kInlineSetTracks;
        if (ofLastShow()) {
            if (!hashes && m_reads.setMark() != m_verbs.m_browserHold->setMark) return false;
            return holdsShow(*m_verbs.m_browserHold, m_reads);
        }
        RoleReads reads{m_verbs};
        if (hashes) return holdsOrigin(reads, browser, *origin()) || !heldRadio(reads, browser).empty();
        return origin()->hasList && origin()->count == count() &&
               (reads.knownHeld(browser, *origin()) ||
                (SourceRelations::isRadioEntity(origin()->entity) && reads.knownRadio(browser, *origin())));
    }
};

void BrowsingVerbs::stop() {
    m_host.router.stop();
    m_on.store(false, std::memory_order_relaxed);
    clearHistory();  // nothing adds to it from here on: every Show reads the mode first
}

void BrowsingVerbs::clearHistory() {
    m_history.clear();
    m_browserHold.reset();
}

void BrowsingVerbs::applied(bool on) {
    m_on.store(on, std::memory_order_relaxed);
    m_applied.store(true, std::memory_order_relaxed);
    if (!on) clearHistory();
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

router::Result BrowsingVerbs::writeShow(const metadb_handle_list &tracks, const router::Origin &origin,
                                        std::optional<uint64_t> setHash, ShowBy by) {
    const size_t count = tracks.get_count();
    std::optional<BrowserScreen<metadb_handle_list>> left;
    {
        Screen current(*this);
        const std::optional<TrackSet> set = setHash ? std::optional<TrackSet>(TrackSet{count, *setHash}) : std::nullopt;
        if (m_history.keepsCurrent(by, set, origin.entity, nowMs(), current)) left = current.entry();
    }
    const router::Result result = m_host.router.show(tracks, origin);
    if (result != router::Result::Done) return result;
    if (left) m_history.push(std::move(*left));
    m_history.shown(by, nowMs());
    noteHold(count, setHash);
    return result;
}

// Right after the write of so many tracks.
void BrowsingVerbs::noteHold(uint64_t given, std::optional<uint64_t> setHash) {
    HoldReads reads{*this};
    const std::optional<uint64_t> generation = reads.generation();
    m_browserHold = generation ? showHoldOf(*generation, reads.count(), given, setHash, reads.setMark()) : std::nullopt;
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
    const router::Result result = writeShow(tracks, origin, inlineSetHash(tracks), ShowBy::Asked);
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

bool BrowsingVerbs::goBack() {
    if (!canGoBack()) return false;
    const BrowserScreen<metadb_handle_list> *entry = nullptr;
    {
        Screen current(*this);
        const bool intact = current.intact();
        entry = m_history.target(intact ? std::nullopt : current.set(), intact);
    }
    if (m_host.router.restore(entry->tracks, entry->origin) != router::Result::Done) return false;
    // Copied, as wentTo drops the entry; and that before the focus, whose event has the panels read their bands.
    const std::optional<size_t> focus = entry->focus;
    const std::optional<TrackSet> set = entry->set;
    const bool intact = entry->intact;
    const size_t count = entry->tracks.get_count();
    m_history.wentTo(entry);
    if (intact) {
        noteHold(count, set ? std::optional<uint64_t>(set->hash) : std::nullopt);
    } else {
        m_browserHold.reset();
    }
    if (focus) BrowserPlaylist([this] { return find(PanelRole::Browser); }).select(*focus);
    m_host.wentBack();
    return true;
}

bool BrowsingVerbs::showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
                              std::optional<ShowHold> &hold) {
    if (!browsingOn() || tracks.get_count() == 0) return false;
    const metadb_handle_list items(tracks);
    const std::optional<uint64_t> setHash = set ? std::optional<uint64_t>(set->hash) : inlineSetHash(tracks);
    m_host.trace.showBegins(true);
    const router::Result result = writeShow(items, foundOrigin(show), setHash, by);
    m_host.trace.showEnded(result, true);
    if (result != router::Result::Done) return false;
    hold = m_browserHold;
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
