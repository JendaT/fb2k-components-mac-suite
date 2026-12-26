//
//  PanelCallbacks.cpp
//  foo_simplaylist_mac
//

#include "PanelCallbacks.h"

#include "OwnDrag.h"
#include "SDKGuard.h"
#include "SdkPlaylists.h"
#include "TitleFormatHelper.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// How long on_quit waits for workers. The wait ends when the last one is out, so a quit with nothing out pays nothing. A
// worker that polls gets out in a host call's time, and a settled panel can have a recheck in the host for about 18 s after
// new covers come into view, 36 s after a tag edit, at 143 ms a call on average and up to 547 ms at p90. This covers those
// calls. Only a call that ignores its abort on a slow mount reaches it.
constexpr Millis kWorkerWait{1000};

PanelCallbacks *g_callbacks = nullptr;

std::vector<IndexRange> rangesOf(const bit_array &mask, size_t count) {
    return rangesOfMask(count, [&mask](bool value, size_t begin, size_t end) { return size_t(mask.find_first(value, begin, end)); });
}

// The active playlist, which is what a playlist_callback_single event is about. A null ref with none, which a refresh copes
// with.
PlaylistRef activeRef() {
    return playlistRefAt(playlist_manager::get()->get_active_playlist()).value_or(PlaylistRef());
}

size_t beforeAdding(size_t now, size_t added) { return now >= added ? now - added : 0; }

std::optional<size_t> placeOf(t_size item) { return item == SIZE_MAX ? std::nullopt : std::optional<size_t>(item); }

}  // namespace

// The active playlist's events. The mask and the order are good only inside the callback, so each is noted at once.
class PanelCallbacks::Active final : public playlist_callback_single_impl_base {
public:
    explicit Active(PanelCallbacks &owner)
        : playlist_callback_single_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_reordered |
                                             flag_on_items_selection_change | flag_on_item_focus_change | flag_on_items_modified |
                                             flag_on_items_replaced | flag_on_playlist_switch),
          m_owner(owner), m_events(owner.m_events) {}

    void on_items_added(t_size base, metadb_handle_list_cref data, const bit_array &) override {
        if (!m_events.wanted()) return;
        const size_t count = data.get_count();
        m_events.notes().noteInserted(activeRef(), base, count, beforeAdding(itemCount(), count));
    }
    void on_items_removed(const bit_array &mask, t_size before, t_size after) override {
        if (m_events.wanted()) m_events.notes().noteRemoved(activeRef(), rangesOf(mask, before), before, after);
    }
    void on_items_reordered(const t_size *order, t_size count) override {
        if (m_events.wanted()) m_events.notes().noteReordered(activeRef(), reorderedSpan(order, count), count);
    }
    void on_items_modified(const bit_array &mask) override {
        if (!m_events.wanted()) return;
        const size_t count = itemCount();
        m_events.notes().noteModified(activeRef(), rangesOf(mask, count), count);
    }
    // Other tracks in the same places: a modify, as far as groups go, whose delta says its tracks moved.
    void on_items_replaced(const bit_array &mask,
                           const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry> &) override {
        if (!m_events.wanted()) return;
        const size_t count = itemCount();
        m_events.notes().noteReplaced(activeRef(), rangesOf(mask, count), count);
    }
    void on_items_selection_change(const bit_array &, const bit_array &) override { m_owner.selectionChanged(); }
    void on_item_focus_change(t_size from, t_size to) override {
        m_events.focusChanged(placeOf(from), placeOf(to), m_owner.activeIfWatched(), false);
    }
    void on_playlist_switch() override {
        m_owner.m_host.trace.switchHeard();
        m_events.switched();
    }

private:
    static size_t itemCount() { return playlist_manager::get()->activeplaylist_get_item_count(); }

    PanelCallbacks &m_owner;
    PanelEvents &m_events;
};

// Whenever foobar2000 reads or updates a track's tags, also in the background, and when what its titles format to changed.
class PanelCallbacks::Tags final : public metadb_io_callback_dynamic_impl_base {
public:
    explicit Tags(PanelCallbacks &owner) : m_owner(owner) {}

    void on_changed_sorted(metadb_handle_list_cref tracks, bool fromHook) override {
        const Host &host = m_owner.m_host;
        host.trace.tagsBegin();
        // Before anything, whatever the tracks and whether or not a panel exists: no layout put before this is clean after
        // it. From a display hook too, as what a title formats to is what detection reads.
        host.layouts.advanceMetadbEpoch();
        // From a hook the file is as it was.
        if (!fromHook) host.parts.artMayHaveChanged(tracks);
        const bool wanted = m_owner.m_events.wanted();  // no copy of the list for nobody
        if (wanted) {
            if (m_owner.m_tracks) {
                m_owner.m_tracks->add_items(tracks);
            } else {
                m_owner.m_tracks = std::make_shared<metadb_handle_list>(tracks);
            }
            m_owner.m_events.notes().noteTracksChanged();
        }
        host.trace.tagsEnd(tracks.get_count(), fromHook, wanted);
    }

private:
    PanelCallbacks &m_owner;
};

// The set of playlists, and every playlist's items.
//
// A panel holds its playlist by ref, so numbers shifting costs it nothing. What it needs is the case where another one has
// become active: making one and activating it, or removing the active one, fires one of these before the switch.
//
// An item event on any playlist marks it in the layout cache, so a switch back takes its entry as clean only if nothing has
// changed the list since the read its put went by. The active one too: its panels put what they make of the change, from a
// read after it, and that clears the mark, but a switch, a quit or a panel closing before that lands leaves what's stored
// from before the change. on_items_removing is left out, as on_items_removed follows it, and
// on_items_modified_fromplayback too: it's a stream's dynamic info, which detection doesn't read. Added, removed and
// replaced items move the playlist's set mark too.
//
// Every playlist's notes follow its items from here too.
class PanelCallbacks::Every final : public playlist_callback_impl_base {
public:
    explicit Every(PanelCallbacks &owner)
        : playlist_callback_impl_base(flag_on_playlist_created | flag_on_playlists_reorder | flag_on_playlists_removed |
                                      flag_on_items_added | flag_on_items_reordered | flag_on_items_removed |
                                      flag_on_items_modified | flag_on_items_replaced),
          m_owner(owner) {}

    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref data, const bit_array &) override {
        itemsChanged(playlist);
        m_owner.m_host.notes.itemsAdded(playlist, start, data.get_count());
    }
    void on_items_removed(t_size playlist, const bit_array &mask, t_size before, t_size) override {
        itemsChanged(playlist);
        m_owner.m_host.notes.itemsRemoved(playlist, mask, before);
    }
    void on_items_replaced(t_size playlist, const bit_array &mask,
                           const pfc::list_base_const_t<t_on_items_replaced_entry> &) override {
        itemsChanged(playlist);
        m_owner.m_host.notes.itemsReplaced(playlist, mask);
    }
    void on_items_reordered(t_size playlist, const t_size *order, t_size count) override {
        m_owner.m_host.layouts.markDirty(playlist);
        m_owner.m_host.parts.browserMayHaveChanged();
        m_owner.m_host.notes.itemsReordered(playlist, order, count);
    }
    void on_items_modified(t_size playlist, const bit_array &) override { m_owner.m_host.layouts.markDirty(playlist); }

    void on_playlist_created(t_size, const char *, t_size) override {
        m_owner.m_events.setChanged();
        m_owner.m_host.parts.browserMayHaveChanged();
    }
    void on_playlists_reorder(const t_size *, t_size) override { m_owner.m_events.setChanged(); }
    void on_playlists_removed(const bit_array &, t_size, t_size) override {
        m_owner.m_events.setChanged();
        m_owner.m_host.parts.browserMayHaveChanged();
        m_owner.m_host.notes.playlistsRemoved();
    }

private:
    void itemsChanged(size_t playlist) {
        m_owner.m_host.layouts.markItems(playlist);
        m_owner.m_host.parts.browserMayHaveChanged();
    }

    PanelCallbacks &m_owner;
};

// The watched playlists, while another one is active: the active one's events are the panels' own callback's, so none is
// heard twice. Their edits go into the same notes, flagged bound, so a turn's events keep their order when a watched
// playlist becomes active. A rename is taken from the active one too, as the panels' own callback hears none.
class PanelCallbacks::Watched final : public playlist_callback_impl_base {
public:
    explicit Watched(PanelCallbacks &owner)
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_reordered | flag_on_items_removed |
                                      flag_on_items_modified | flag_on_items_replaced | flag_on_items_selection_change |
                                      flag_on_item_focus_change | flag_on_playlist_renamed),
          m_events(owner.m_events) {}

    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref data, const bit_array &) override {
        const std::optional<PlaylistRef> ref = watchedAt(playlist);
        if (!ref) return;
        const size_t count = data.get_count();
        m_events.notes().noteInserted(*ref, start, count, beforeAdding(itemCount(playlist), count), true);
    }
    void on_items_reordered(t_size playlist, const t_size *order, t_size count) override {
        const std::optional<PlaylistRef> ref = watchedAt(playlist);
        if (ref) m_events.notes().noteReordered(*ref, reorderedSpan(order, count), count, true);
    }
    void on_items_removed(t_size playlist, const bit_array &mask, t_size before, t_size after) override {
        const std::optional<PlaylistRef> ref = watchedAt(playlist);
        if (ref) m_events.notes().noteRemoved(*ref, rangesOf(mask, before), before, after, true);
    }
    void on_items_modified(t_size playlist, const bit_array &mask) override {
        const std::optional<PlaylistRef> ref = watchedAt(playlist);
        if (!ref) return;
        const size_t count = itemCount(playlist);
        m_events.notes().noteModified(*ref, rangesOf(mask, count), count, true);
    }
    void on_items_replaced(t_size playlist, const bit_array &mask,
                           const pfc::list_base_const_t<t_on_items_replaced_entry> &) override {
        const std::optional<PlaylistRef> ref = watchedAt(playlist);
        if (!ref) return;
        const size_t count = itemCount(playlist);
        m_events.notes().noteReplaced(*ref, rangesOf(mask, count), count, true);
    }
    void on_items_selection_change(t_size playlist, const bit_array &, const bit_array &) override {
        if (const std::optional<PlaylistRef> ref = watchedAt(playlist)) m_events.selectionChanged(ref, true);
    }
    void on_item_focus_change(t_size playlist, t_size from, t_size to) override {
        if (const std::optional<PlaylistRef> ref = watchedAt(playlist)) {
            m_events.focusChanged(placeOf(from), placeOf(to), ref, true);
        }
    }
    // The name is read again on main, not taken from here.
    void on_playlist_renamed(t_size playlist, const char *, t_size) override {
        const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
        if (ref && m_events.isWatched(*ref)) m_events.renamed(*ref);
    }

private:
    static size_t itemCount(size_t playlist) { return playlist_manager::get()->playlist_get_item_count(playlist); }
    std::optional<PlaylistRef> watchedAt(size_t playlist) const {
        if (playlist == playlist_manager::get()->get_active_playlist()) return std::nullopt;
        const std::optional<PlaylistRef> ref = playlistRefAt(playlist);
        return ref && m_events.isWatched(*ref) ? ref : std::nullopt;
    }

    PanelEvents &m_events;
};

PanelCallbacks::PanelCallbacks(Host host)
    : m_host(std::move(host)),
      m_events({m_host.executor, m_host.gate, m_host.panels, m_host.trace,
                [](const std::function<void()> &handler) { runGuarded("Callback handler", handler); },
                [](const std::string &line) { FB2K_console_formatter() << line.c_str(); },
                [this]() -> ChangedTracksPtr {
                    auto tracks = std::exchange(m_tracks, nullptr);
                    return tracks ? makeChangedTracks(std::move(tracks)) : nullptr;
                },
                [this] { m_host.parts.panelsMoved(); }}) {
    g_callbacks = this;
}

PanelCallbacks::~PanelCallbacks() { g_callbacks = nullptr; }

std::optional<PlaylistRef> PanelCallbacks::activeIfWatched() const {
    return m_watched ? playlistRefAt(playlist_manager::get()->get_active_playlist()) : std::nullopt;
}

void PanelCallbacks::selectionChanged() { m_events.selectionChanged(activeIfWatched(), false); }

void PanelCallbacks::watch(const void *panel, const std::optional<PlaylistRef> &playlist) {
    m_events.watch(panel, playlist);
    if (!m_events.anyWatched()) {
        m_watched.reset();
    } else if (!m_watched) {
        m_watched = std::make_unique<Watched>(*this);
    }
}

void PanelCallbacks::start() {
    PanelCallbackParts &parts = m_host.parts;
    if (!m_active) m_active = std::make_unique<Active>(*this);
    if (!m_tags) m_tags = std::make_unique<Tags>(*this);
    parts.startPlayingGuard();
    if (!m_every) m_every = std::make_unique<Every>(*this);
    parts.startLibrarySort();
    parts.startFinderOpen();
    parts.startRouter();
    parts.startKinds();
}

void PanelCallbacks::quit() {
    PanelCallbackParts &parts = m_host.parts;
    parts.stopRouter();
    parts.stopKinds();
    parts.closeGate();
    m_host.trace.gateClosed();
    parts.stopSorts();
    parts.stopSearch();
    parts.stopWelcome();
    parts.stopStatus();
    parts.stopArt();
    parts.stopBuilder();
    m_events.quitPanels();
    ownDrag() = {};   // also of a panel that has closed since
    parts.flushLayouts();
    m_host.notes.flushForQuit();
    parts.stopPlayingGuard();
    m_every.reset();
    parts.stopLibrarySort();
    parts.stopFinderOpen();
    m_active.reset();
    m_watched.reset();
    m_events.unwatchAll();
    m_tags.reset();
    // Nothing more is noted. The handles go now, on main, not at exit.
    m_events.drop();
    TitleFormatHelper::clearCache();

    // Last. No worker waits for main: their hops are all posted, and a hop holds no place in the gate. If a host call does
    // wait for main inside, this costs the timeout and no more. A worker still in after that leaks what its GateHeld holds
    // instead of releasing it into exit().
    m_host.trace.waitBegins();
    const size_t stillRunning = parts.waitForWorkers(kWorkerWait);
    m_host.trace.waitEnded(stillRunning);
    if (stillRunning > 0) {
        FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)stillRunning << " background task(s) still running at quit";
    }
}

namespace {

class simplaylist_playback_callback : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_starting | flag_on_playback_new_track | flag_on_playback_stop; }

    void on_playback_starting(play_control::t_track_command, bool) override {
        if (g_callbacks) g_callbacks->playbackActivity();
    }
    void on_playback_new_track(metadb_handle_ptr) override {
        if (!g_callbacks) return;
        g_callbacks->playbackActivity();
        g_callbacks->events().newTrack();
    }
    void on_playback_stop(play_control::t_stop_reason) override {
        if (g_callbacks) g_callbacks->events().playbackStopped();
    }

    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info &) override {}
    void on_playback_dynamic_info_track(const file_info &) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};

class simplaylist_queue_callback : public playback_queue_callback {
public:
    void on_changed(t_change_origin) override {
        if (g_callbacks) g_callbacks->events().queueChanged();
    }
};

FB2K_SERVICE_FACTORY(simplaylist_playback_callback);
FB2K_SERVICE_FACTORY(simplaylist_queue_callback);

}  // namespace

JL_COMPONENT_END
