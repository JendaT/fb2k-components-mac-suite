//
//  SdkPlaylists.cpp
//  foo_simplaylist_mac
//
//  See SdkPlaylists.h.
//

#include "SdkPlaylists.h"

#include "TitleFormatHelper.h"
#include "TrackImport.h"
#include "simplaylist/IndexRuns.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "simplaylist/PlaylistDelta.h"

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <numeric>
#include <unordered_set>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// A lock mask goes to lockAllows as playlist_lock_get_filter_mask gives it.
static_assert((uint32_t)LockFilter::Add == (uint32_t)playlist_lock::filter_add, "LockFilter::Add is filter_add");
static_assert((uint32_t)LockFilter::Remove == (uint32_t)playlist_lock::filter_remove, "LockFilter::Remove is filter_remove");
static_assert((uint32_t)LockFilter::Reorder == (uint32_t)playlist_lock::filter_reorder,
              "LockFilter::Reorder is filter_reorder");
// reorderItems hands its vector to playlist_reorder_items as it is.
static_assert(sizeof(t_size) == sizeof(size_t), "reorder array assumes t_size == size_t");

namespace {

class SdkTrackList final : public TrackList {
public:
    // notesPending: taken while something noted waited for its flush (SdkPlaylists::Services).
    // hashes: what locationHash has worked out, one a track and 0 where it hasn't, which the list takes and frees;
    // null for none yet.
    SdkTrackList(metadb_handle_list &&handles, bool notesPending, uint64_t *hashes = nullptr)
        : m_handles(std::move(handles)), m_notesPending(notesPending), m_hashes(hashes) {}
    ~SdkTrackList() override { std::free(m_hashes.load(std::memory_order_relaxed)); }
    SdkTrackList(const SdkTrackList &) = delete;
    SdkTrackList &operator=(const SdkTrackList &) = delete;

    size_t count() const override { return m_handles.get_count(); }

    // The location lives on the handle. It's no metadb read, so this is safe to walk on main. Kept once worked out:
    // a fingerprint reads up to 4,096 group starts, a cache miss on the handle and one on its path apiece, about 0.9 ms
    // at 50k, and a list patched from this one keeps what's here for the tracks it keeps (E1). Any thread: a slot is
    // one atomic word, and two threads that work one out write the same value.
    uint64_t locationHash(size_t i) const override {
        uint64_t *hashes = hashSlots();
        if (hashes) {
            const uint64_t known = std::atomic_ref(hashes[i]).load(std::memory_order_relaxed);
            if (known != 0) return known;
        }
        const playable_location &location = m_handles[i]->get_location();
        const uint64_t hash = hashTrackLocation(location.get_path(), location.get_subsong());
        if (hashes) std::atomic_ref(hashes[i]).store(hash, std::memory_order_relaxed);
        return hash;
    }

    // The handle: the metadb keeps one a location, so two tracks are the same exactly when their handles are. Any
    // thread, as get_ptr() touches no count.
    uint64_t identity(size_t i) const override { return (uint64_t)(uintptr_t)m_handles[i].get_ptr(); }

    const metadb_handle_list &handles() const { return m_handles; }
    bool notesPending() const { return m_notesPending; }
    // For snapshotPatched, on a list nothing else holds: what it moves out it leaves empty.
    metadb_handle_list &handlesToMoveFrom() { return m_handles; }
    // The same: what's worked out of the hashes, null if none is.
    const uint64_t *hashesToCopyFrom() const { return m_hashes.load(std::memory_order_acquire); }

private:
    // Made the first time a hash is asked for: most lists never are, and a list of 0s costs only the pages written.
    uint64_t *hashSlots() const {
        uint64_t *hashes = m_hashes.load(std::memory_order_acquire);
        if (hashes || m_handles.get_count() == 0) return hashes;
        auto *made = static_cast<uint64_t *>(std::calloc(m_handles.get_count(), sizeof(uint64_t)));
        if (!made) return nullptr;
        if (m_hashes.compare_exchange_strong(hashes, made, std::memory_order_acq_rel)) return made;
        std::free(made);
        return hashes;
    }

    // Not const, as snapshotPatched moves from a list it holds the only reference to. Every list is made non-const
    // (std::make_shared<SdkTrackList>), so that's defined; to everyone else it's a const TrackList.
    metadb_handle_list m_handles;
    const bool m_notesPending;
    mutable std::atomic<uint64_t *> m_hashes;
};

// The places a patch takes from the playlist, for one playlist_enum_items over them: a bit_array that finds the next
// one by its ranges rather than a get per track, as the host may walk the mask with find.
class TakenPlaces final : public pfc::bit_array {
public:
    explicit TakenPlaces(std::vector<IndexRange> ranges) : m_runs(std::move(ranges)) {}

    bool get(t_size n) const override { return m_runs.contains(n); }
    t_size find(bool val, t_size start, t_ssize count) const override {
        if (count < 0) return pfc::bit_array::find(val, start, count);
        return m_runs.find(val, start, start + (t_size)count);
    }

private:
    const IndexRuns m_runs;
};

// Where any of changed is in tracks. Indexing the list through metadb_handle_list itself gives a reference, and get_ptr()
// touches no count.
std::vector<IndexRange> positionsOf(const std::unordered_set<const metadb_handle *> &changed, const TrackList &tracks) {
    std::vector<IndexRange> positions;
    if (changed.empty()) return positions;
    const metadb_handle_list &list = handlesOf(tracks);
    const t_size count = list.get_count();
    for (t_size i = 0; i < count; i++) {
        if (changed.count(list[i].get_ptr())) appendToRuns(positions, i);
    }
    return positions;
}

// One flush's tracks, as the callbacks gathered them, shared by every panel's lookup.
class SdkChangedTracks final : public ChangedTracks {
public:
    explicit SdkChangedTracks(std::shared_ptr<const metadb_handle_list> handles) : m_handles(std::move(handles)) {}

    size_t count() const override { return m_handles ? m_handles->get_count() : 0; }

    // A pointer set against one walk of the list.
    std::vector<IndexRange> positionsIn(const TrackList &tracks) const override {
        if (!m_handles || m_handles->get_count() == 0) return {};
        std::unordered_set<const metadb_handle *> changed;
        changed.reserve(m_handles->get_count());
        for (t_size i = 0; i < m_handles->get_count(); i++) changed.insert((*m_handles)[i].get_ptr());
        return positionsOf(changed, tracks);
    }

    const metadb_handle_list *handles() const { return m_handles.get(); }

private:
    const std::shared_ptr<const metadb_handle_list> m_handles;
};

// What mergeChangedTracks makes: the tracks of every set merged into it, each once, with the pointer set that keeps them
// so, which its lookup goes by as well. While only the one who asked for it holds it, a merge adds to it in place.
class SdkMergedChangedTracks final : public ChangedTracks {
public:
    size_t count() const override { return m_handles.get_count(); }
    std::vector<IndexRange> positionsIn(const TrackList &tracks) const override { return positionsOf(m_seen, tracks); }

    // Those of handles not in it yet. Main thread, while nothing else holds it.
    void add(const metadb_handle_list &handles) {
        for (t_size i = 0; i < handles.get_count(); i++) {
            if (m_seen.insert(handles[i].get_ptr()).second) m_handles.add_item(handles[i]);
        }
    }

    const metadb_handle_list &handles() const { return m_handles; }

private:
    metadb_handle_list m_handles;
    std::unordered_set<const metadb_handle *> m_seen;
};

// The tracks of either kind, null for none.
const metadb_handle_list *changedHandles(const ChangedTracks &tracks) {
    if (const auto *merged = dynamic_cast<const SdkMergedChangedTracks *>(&tracks)) return &merged->handles();
    return dynamic_cast<const SdkChangedTracks &>(tracks).handles();
}

// saveQueue's: the queue as queue_get_contents gave it, with the numbers and tracks it had then. It needs no panel, so
// it can be replayed after the one that saved it has closed. Main thread, as its handles and the replay are.
class SdkQueueSnapshot final : public QueueSnapshot {
public:
    SdkQueueSnapshot() { playlist_manager::get()->queue_get_contents(m_items); }

    // The double click's replay, moved: playlists can change between the save and now, so a saved place is queued
    // again only while it still holds the same track, and the track goes back alone otherwise.
    void replay() const override {
        auto pm = playlist_manager::get();
        for (t_size i = 0; i < m_items.get_count(); i++) {
            const t_playback_queue_item &item = m_items[i];
            const bool playlistValid = item.m_playlist != SIZE_MAX && item.m_playlist < pm->get_playlist_count();
            const bool itemValid = playlistValid && item.m_item < pm->playlist_get_item_count(item.m_playlist);
            metadb_handle_ptr current;
            const bool sameTrack = itemValid && pm->playlist_get_item_handle(current, item.m_playlist, item.m_item) &&
                                   current == item.m_handle;
            if (decideQueueReplay(playlistValid, itemValid, sameTrack) == QueueReplay::AtSavedPlace) {
                pm->queue_add_item_playlist(item.m_playlist, item.m_item);
            } else {
                pm->queue_add_item(item.m_handle);
            }
        }
    }

private:
    pfc::list_t<t_playback_queue_item> m_items;
};

// runs as a mask over a playlist of count tracks, cut at its end: the bit table the controller builds for its masks.
void markRuns(pfc::bit_array_bittable &mask, const std::vector<IndexRange> &runs, t_size count) {
    for (const IndexRange &run : runs) {
        for (size_t i = run.begin; i < run.end && i < count; i++) mask.set(i, true);
    }
}

// How the order's work ended, sort_order_e's b: spl_probe::SortOrderOutcome's values (OpenPathTimers.h), here as well for
// the normal build, which has no spl_probe.
enum SortOutcome : int32_t { kSortDone = 1, kSortAborted = 2, kSortFailed = 3 };
#if SIMPLAYLIST_PROBE
static_assert((int)kSortDone == (int)spl_probe::sort_order_done && (int)kSortAborted == (int)spl_probe::sort_order_aborted &&
                  (int)kSortFailed == (int)spl_probe::sort_order_failed,
              "sort_order_e's b is SortOrderOutcome");
#endif

// A column header's sort (p9-design P9-D11, N3).
class FormatSort final : public SortWork {
public:
    FormatSort(TrackListPtr tracks, titleformat_object::ptr script, int direction)
        : m_tracks(std::move(tracks)), m_script(std::move(script)), m_direction(direction) {}

    Order order() override {
        const size_t count = m_tracks->count();
        Order order;
        [[maybe_unused]] int32_t outcome = kSortFailed;
        SPL_BEGIN(sort_order);
        try {
            auto made = std::make_shared<std::vector<size_t>>(count);
            // A valid permutation going in (metadb_handle_list.cpp asserts one); the v2 sort fills it again itself.
            std::iota(made->begin(), made->end(), (size_t)0);
            metadb_handle_list_helper::sort_by_format_get_order_v2(handlesOf(*m_tracks), made->data(), m_script, nullptr,
                                                                   m_direction, m_abort);
            order = std::move(made);
            outcome = kSortDone;
        } catch (const foobar2000_io::exception_aborted &) {
            outcome = kSortAborted;
        } catch (...) {
        }
        SPL_END(sort_order, (int32_t)count, outcome);
        return order;
    }
    void abort() override { m_abort.abort(); }
    bool isAborted() const override { return m_abort.is_aborting(); }

private:
    const TrackListPtr m_tracks;
    const titleformat_object::ptr m_script;
    const int m_direction;
    abort_callback_impl m_abort;
};

}  // namespace

const metadb_handle_list &handlesOf(const TrackList &tracks) {
    return dynamic_cast<const SdkTrackList &>(tracks).handles();
}

ChangedTracksPtr makeChangedTracks(std::shared_ptr<const metadb_handle_list> changed) {
    return std::make_shared<const SdkChangedTracks>(std::move(changed));
}

ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) {
    if (!earlier) return later;
    if (!later) return earlier;
    const metadb_handle_list *adding = changedHandles(*later);
    // One made here before that only the caller holds, as the set a panel keeps waiting for its next lookup is: later's
    // tracks go into it, so a stream of flushes while a lookup is out costs what each one adds, not the whole set again
    // (FX5). Made non-const (std::make_shared below), so changing it is defined, and with the only reference held here no
    // other thread can be reading it.
    const auto *gathered = dynamic_cast<const SdkMergedChangedTracks *>(earlier.get());
    if (gathered && earlier.use_count() == 1) {
        if (adding) const_cast<SdkMergedChangedTracks *>(gathered)->add(*adding);
        return earlier;
    }
    auto merged = std::make_shared<SdkMergedChangedTracks>();
    if (const metadb_handle_list *first = changedHandles(*earlier)) merged->add(*first);
    if (adding) merged->add(*adding);
    return merged;
}

uint32_t lockMaskAt(t_size index) {
    auto pm = playlist_manager::get();
    return pm->playlist_lock_is_present(index) ? pm->playlist_lock_get_filter_mask(index) : 0;
}

t_size playlistIndexOf(const PlaylistRef &ref) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    const size_t index = manager->find_playlist_by_guid(ref.toGuid<GUID>());
    return index < manager->get_playlist_count() ? index : SIZE_MAX;
}

std::optional<PlaylistRef> playlistRefAt(t_size index) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return std::nullopt;
    if (index >= manager->get_playlist_count()) return std::nullopt;
    return PlaylistRef::fromGuid(manager->playlist_get_guid(index));
}

std::vector<PlaylistRef> playlistRefs() {
    std::vector<PlaylistRef> refs;
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return refs;
    const t_size count = manager->get_playlist_count();
    refs.reserve(count);
    for (t_size i = 0; i < count; i++) refs.push_back(PlaylistRef::fromGuid(manager->playlist_get_guid(i)));
    return refs;
}

std::optional<PlaylistRef> SdkPlaylists::activePlaylist() {
    return refAt(playlist_manager::get()->get_active_playlist());
}

bool SdkPlaylists::exists(const PlaylistRef &ref) {
    return indexOf(ref) != SIZE_MAX;
}

size_t SdkPlaylists::itemCount(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    return index == SIZE_MAX ? 0 : playlist_manager::get()->playlist_get_item_count(index);
}

TrackListPtr SdkPlaylists::snapshot(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return nullptr;
    return snapshotAt(index);
}

TrackListPtr SdkPlaylists::snapshotAt(t_size index) {
    metadb_handle_list handles;
    playlist_manager::get()->playlist_get_all_items(index, handles);
    return std::make_shared<SdkTrackList>(std::move(handles), m_services.changesPending());
}

TrackListPtr SdkPlaylists::snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                              PatchOutcome *outcome) {
    *outcome = PatchOutcome::Copied;
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return nullptr;
    auto manager = playlist_manager::get();
    const auto *before = dynamic_cast<const SdkTrackList *>(previous.get());
    // Held by nothing else: no job, lookup or other panel reads it, so nobody sees it change, and with this the only
    // reference no other thread can make another.
    const bool canBuildOn = before && previous.use_count() == 1 && !before->notesPending() &&
                            before->count() == patch.oldCount &&
                            manager->playlist_get_item_count(index) == patch.newCount &&
                            !m_services.changesPending();
    if (!canBuildOn) return snapshotAt(index);

    metadb_handle_list &old = const_cast<SdkTrackList *>(before)->handlesToMoveFrom();
    // What the panel can't vouch for: notes come only from playlist_callback_single, the active playlist's, so an edit made
    // while the host had switched away and back before the panel's switch block ran, with the count kept, was never
    // noted, and the list built on here would keep it wrong, as no whole copy follows. The session's switch block opens
    // the list again for such an edit by its mark (PlaylistViewportSession::openIfDifferent), unless a heard edit came
    // after it, whose flush lands here first. Held to the playlist next to each edit and across the list before anything
    // moves (patchCheckPlaces): an edit elsewhere still gets past.
    for (const PatchCheck &check : patchCheckPlaces(patch)) {
        metadb_handle_ptr now;
        if (!manager->playlist_get_item_handle(now, index, check.now) || now != old[check.before]) {
            *outcome = PatchOutcome::Mismatch;
            return snapshotAt(index);
        }
    }
    const uint64_t *oldHashes = before->hashesToCopyFrom();
    metadb_handle_list handles;
    handles.set_size(patch.newCount);
    // The hashes worked out for the tracks kept go with them, so the span's fingerprint reads them (E1).
    uint64_t *hashes = oldHashes && patch.newCount > 0 ? static_cast<uint64_t *>(std::calloc(patch.newCount, sizeof(uint64_t)))
                                                       : nullptr;
    std::vector<IndexRange> taken;
    size_t at = 0;
    for (const TrackPatch::Run &run : patch.runs) {
        if (run.kept) {
            // A move leaves nothing in old and counts no reference.
            for (size_t i = 0; i < run.count; i++) handles[at + i] = std::move(old[run.from + i]);
            if (hashes) std::memcpy(hashes + at, oldHashes + run.from, run.count * sizeof(uint64_t));
        } else {
            taken.push_back({at, at + run.count});
        }
        at += run.count;
    }
    size_t read = 0;
    if (!taken.empty()) {
        manager->playlist_enum_items(index, [&](size_t i, const metadb_handle_ptr &handle, bool) {
            if (i < patch.newCount) {
                handles[i] = handle;
                read++;
            }
            return true;
        }, TakenPlaces(std::move(taken)));
    }
    previous.reset();
    if (at != patch.newCount || read != patch.taken()) {
        std::free(hashes);
        return snapshotAt(index);
    }
#if defined(DEBUG)
    // The whole list, against what was made of it: a patch that doesn't hold is a flush that missed an edit.
    {
        metadb_handle_list whole;
        manager->playlist_get_all_items(index, whole);
        bool same = whole.get_count() == handles.get_count();
        for (size_t i = 0; same && i < whole.get_count(); i++) same = whole[i] == handles[i];
        if (!same) {
            FB2K_console_formatter() << "[SimPlaylist] A patched list differs from the playlist: an edit no flush brought";
            std::free(hashes);
            return std::make_shared<SdkTrackList>(std::move(whole), false);
        }
    }
#endif
    *outcome = PatchOutcome::Patched;
    return std::make_shared<SdkTrackList>(std::move(handles), false, hashes);
}

std::optional<size_t> SdkPlaylists::focusItem(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return std::nullopt;
    const t_size focus = playlist_manager::get()->playlist_get_focus_item(index);
    if (focus == SIZE_MAX) return std::nullopt;
    return (size_t)focus;
}

// --- PlaylistEditHost ---

uint32_t SdkPlaylists::lockMask(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return 0;
    return lockMaskAt(index);
}

std::vector<IndexRange> SdkPlaylists::selection(const PlaylistRef &ref) {
    std::vector<IndexRange> runs;
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return runs;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(index);
    pfc::bit_array_bittable mask(count);
    pm->playlist_get_selection_mask(index, mask);
    // One run a stretch of set bits, so the view takes select-all as one range (PanelCommands::hostSelection).
    t_size i = mask.find_first(true, 0, count);
    while (i < count) {
        const t_size runEnd = mask.find_first(false, i + 1, count);
        runs.push_back({i, runEnd});
        i = mask.find_first(true, runEnd, count);
    }
    return runs;
}

std::optional<size_t> SdkPlaylists::playingItem(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return std::nullopt;
    t_size playingPlaylist, playingIndex;
    if (!playlist_manager::get()->get_playing_item_location(&playingPlaylist, &playingIndex) ||
        playingPlaylist != index) {
        return std::nullopt;
    }
    return (size_t)playingIndex;
}

TrackListPtr SdkPlaylists::tracksAt(const PlaylistRef &ref, const std::vector<size_t> &positions) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return nullptr;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(index);
    metadb_handle_list handles;
    handles.prealloc(positions.size());
    for (size_t position : positions) {
        metadb_handle_ptr handle;
        if (position >= count || !pm->playlist_get_item_handle(handle, index, position)) return nullptr;
        handles.add_item(handle);
    }
    return std::make_shared<SdkTrackList>(std::move(handles), m_services.changesPending());
}

void SdkPlaylists::undoBackup(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index != SIZE_MAX) playlist_manager::get()->playlist_undo_backup(index);
}

bool SdkPlaylists::undoRestore(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    return index != SIZE_MAX && playlist_manager::get()->playlist_undo_restore(index);
}

bool SdkPlaylists::redoRestore(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    return index != SIZE_MAX && playlist_manager::get()->playlist_redo_restore(index);
}

void SdkPlaylists::setSelection(const PlaylistRef &ref, const std::vector<IndexRange> &runs) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(index);
    pfc::bit_array_bittable mask(count);
    markRuns(mask, runs, count);
    pm->playlist_set_selection(index, pfc::bit_array_true(), mask);
}

void SdkPlaylists::setFocusItem(const PlaylistRef &ref, size_t item) {
    const t_size index = indexOf(ref);
    if (index != SIZE_MAX) playlist_manager::get()->playlist_set_focus_item(index, item);
}

bool SdkPlaylists::removeItems(const PlaylistRef &ref, const std::vector<IndexRange> &runs) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return false;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(index);
    pfc::bit_array_bittable mask(count);
    markRuns(mask, runs, count);
    return pm->playlist_remove_items(index, mask);
}

bool SdkPlaylists::reorderItems(const PlaylistRef &ref, const std::vector<size_t> &order) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return false;
    auto pm = playlist_manager::get();
    if (!isPermutation(order, pm->playlist_get_item_count(index))) return false;
    return pm->playlist_reorder_items(index, order.data(), order.size());
}

std::optional<size_t> SdkPlaylists::insertTracks(const PlaylistRef &ref, std::optional<size_t> at,
                                                    const TrackList &tracks, bool select) {
    const metadb_handle_list &handles = handlesOf(tracks);
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return std::nullopt;
    auto pm = playlist_manager::get();
    const t_size position = resolveInsertion(at, pm->playlist_get_item_count(index));
    const t_size first = pm->playlist_insert_items(index, position, handles, pfc::bit_array_val(select));
    if (first == SIZE_MAX) return std::nullopt;
    return (size_t)first;
}

SortJobPtr SdkPlaylists::startSortOrder(TrackListPtr tracks, const std::string &pattern, bool descending,
                                        std::function<void(std::optional<std::vector<size_t>>)> done) {
    if (!tracks || m_services.gate.isShuttingDown()) return nullptr;
    titleformat_object::ptr script = TitleFormatHelper::compileWithFallback(pattern.c_str(), nullptr);
    if (script.is_empty()) return nullptr;
    return m_services.sorts.start(std::make_unique<FormatSort>(std::move(tracks), std::move(script), descending ? -1 : 1),
                                  std::move(done));
}

bool SdkPlaylists::sortByFormat(const PlaylistRef &ref, const char *patternOrNull, bool selectionOnly) {
    const t_size index = indexOf(ref);
    return index != SIZE_MAX && playlist_manager::get()->playlist_sort_by_format(index, patternOrNull, selectionOnly);
}

TrackListPtr trackListOf(metadb_handle_list_cref tracks) {
    return std::make_shared<SdkTrackList>(metadb_handle_list(tracks), false);
}

TrackListPtr SdkPlaylists::tracksFromLocations(const std::vector<std::string> &paths,
                                                  const std::vector<uint32_t> &subsongs) {
    if (paths.size() != subsongs.size()) return nullptr;
    // Direct handles keep the order given and exact subsongs; process_locations would expand cue sheets.
    auto db = metadb::get();
    metadb_handle_list handles;
    handles.prealloc(paths.size());
    for (size_t i = 0; i < paths.size(); i++) handles.add_item(db->handle_create(paths[i].c_str(), subsongs[i]));
    // Not taken from a playlist, so no note can be waiting on what it holds.
    return std::make_shared<SdkTrackList>(std::move(handles), false);
}

void SdkPlaylists::importURLs(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> urls,
                                 bool keepOrder) {
    std::vector<ImportSource> sources;
    sources.reserve(urls.size());
    for (const std::string &url : urls) {
        if (std::optional<ImportSource> source = m_services.importSource(url)) sources.push_back(std::move(*source));
    }
    startTrackImport(ref, at, std::move(sources), keepOrder, m_services.nameOrder);
}

void SdkPlaylists::importPaths(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> paths) {
    std::vector<ImportSource> sources;
    sources.reserve(paths.size());
    for (std::string &path : paths) {
        if (std::optional<ImportSource> source = importSourceOfPath(std::move(path))) sources.push_back(std::move(*source));
    }
    startTrackImport(ref, at, std::move(sources), false, m_services.nameOrder);
}

bool SdkPlaylists::executeDefaultAction(const PlaylistRef &ref, size_t item) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return false;
    auto pm = playlist_manager::get();
    if (item >= pm->playlist_get_item_count(index)) return false;
    playDefault(index, item);
    return true;
}

void SdkPlaylists::playDefault(t_size index, size_t item) {
    playlist_manager::get()->playlist_execute_default_action(index, item);
}

size_t SdkPlaylists::queueCount() {
    return playlist_manager::get()->queue_get_count();
}

QueueSnapshotPtr SdkPlaylists::saveQueue() {
    return std::make_shared<const SdkQueueSnapshot>();
}

void SdkPlaylists::queueItem(const PlaylistRef &ref, size_t item) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return;
    auto pm = playlist_manager::get();
    if (item < pm->playlist_get_item_count(index)) pm->queue_add_item_playlist(index, item);
}

void SdkPlaylists::togglePlayPause() { playOrPause(); }

void SdkPlaylists::playOrPause() {
    auto pc = playback_control::get();
    if (pc->is_playing() || pc->is_paused()) {
        pc->toggle_pause();
    } else {
        pc->play_or_unpause();
    }
}

bool SdkPlaylists::isPlaying() {
    return playback_control::get()->is_playing();
}

PlaylistRole SdkPlaylists::roleOf(const PlaylistRef &ref) {
    if (!browsingOn()) return PlaylistRole::None;
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return PlaylistRole::None;
    return roleAt(index);
}

bool SdkPlaylists::playFromBrowser(const PlaylistRef &ref, size_t item) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return false;
    return playFromBrowserAt(index, item);
}

void SdkPlaylists::queueTracks(const PlaylistRef &ref, const std::vector<size_t> &positions) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return;
    queueTracksAt(index, positions);
}

bool SdkPlaylists::show(const PlaylistRef &ref, const std::vector<size_t> &positions) {
    if (!browsingOn()) return false;
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return false;
    return showAt(index, positions);
}

JL_COMPONENT_END
