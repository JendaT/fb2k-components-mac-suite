//
//  IntakeSwap.cpp
//  foo_jl_intake
//
//  See IntakeSwap.h. Threading: SwapState is touched on the main thread
//  only; the lanes read sidecars, the mount table and what is on the disk,
//  and post their results to the main thread.
//

#include "intake/fb2k/IntakeSwap.h"

#include <optional>
#include <unordered_map>
#include <utility>

#include "common/Text.h"
#include "fb2k/SdkServices.h"
#include "intake/IntakeActivity.h"
#include "intake/IntakeLog.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "intake/fb2k/IntakeStatusProvider.h"

JL_COMPONENT_BEGIN(intake)

namespace {

struct SwapState {
    bool stopped = false;
    bool running = false;
    uint64_t serial = 0;  // the last swap's (B14: its status-bar key)
    std::shared_ptr<Lane> lane = intakeExecutor()->makeLane("intake swap", Priority::UserInitiated);
    // swapReadPlacedFiles (the Delete confirmation)
    std::shared_ptr<Lane> readLane = intakeExecutor()->makeLane("intake swap-read", Priority::UserInitiated);
};

// Leaked on purpose (like the actions' state): a lane's result may come back
// after on_quit.
SwapState &swapState() {
    static SwapState *state = new SwapState();
    return *state;
}

struct SwapJob {
    uint64_t serial = 0;  // activitySwapKey
    PlaylistRef playlist;
    std::vector<std::string> playlistForms;  // the volume forms of the playlist's items at the click
    std::vector<SwapRow> rows;
    SwapWork work;  // its rows are `rows`, one for one
    std::function<void(const SwapResult &)> done;
};

std::string stripFileScheme(std::string_view path) {
    constexpr std::string_view kFile = "file://";
    if (text::startsWithAsciiCase(path, kFile)) path.remove_prefix(kFile.size());
    return std::string(path);
}

SwapConversions conversions() {
    SwapConversions c;
    c.canonical = [](const std::string &path) {
        try {
            pfc::string8 canonical;
            filesystem::g_get_canonical_path(("file://" + path).c_str(), canonical);
            return std::string(canonical.c_str());
        } catch (...) {
            return std::string();
        }
    };
    c.native = [](const std::string &canonical) {
        try {
            pfc::string8 native;
            if (filesystem::g_get_native_path(canonical.c_str(), native)) return std::string(native.c_str());
        } catch (...) {
        }
        return std::string();
    };
    c.now = steadyNow;
    return c;
}

const char *readEndText(unsigned code) {
    return code == metadb_io::load_info_success ? "success" : code == metadb_io::load_info_aborted ? "aborted" : "errors";
}

void finish(SwapJob &job, SwapResult &result) {
    SwapState &st = swapState();
    st.running = false;
    result.line = swapResultLine(result.tally);
    const size_t skipped = result.tally.skippedTotal();
    const bool failed = result.tally.swapped == 0 && skipped > 0;
    if (failed) {
        logError(result.line);
    } else {
        logInfo(result.line);
    }
    // B14: the swap's entry ends before `done`, which may start the next
    // swap of a chain. Succeeded: "Swapped N playlist rows" (the rows
    // swapped); nothing swapped: failed, the console line as its detail.
    ActivityResult activity;
    activity.succeeded = !failed;
    if (failed) {
        activity.reason = std::to_string(skipped) + (skipped == 1 ? " row skipped" : " rows skipped");
        activity.detail = result.line;
    }
    activityHub().end(activitySwapKey(job.serial), activity,
                      failed ? std::nullopt : std::optional<size_t>(result.tally.swapped));
    if (job.done) job.done(result);
}

// Main: step 3 of IntakeSwap.h.
void applyOnMain(const std::shared_ptr<SwapJob> &job) {
    SwapState &st = swapState();
    if (st.stopped) {
        st.running = false;
        return;
    }
    SwapResult result;
    auto skipAll = [&](SwapSkip reason, const std::string &why) {
        for (const SwapWorkRow &p : job->work.rows) {
            const SwapSkip shown = p.skip == SwapSkip::None ? reason : p.skip;
            result.tally.skip(shown);
            logDebug("swap: " + p.native + ": " + swapSkipText(shown) + (why.empty() ? "" : " (" + why + ")"));
        }
    };

    auto pm = playlist_manager::get();
    const t_size playlist = findPlaylist(job->playlist);
    if (playlist == SIZE_MAX) {
        skipAll(SwapSkip::PlaylistGone, "the playlist was closed");
        finish(*job, result);
        return;
    }
    if (pm->playlist_lock_get_filter_mask(playlist) & playlist_lock::filter_replace) {
        pfc::string8 name;
        pm->playlist_get_name(playlist, name);
        skipAll(SwapSkip::PlaylistLocked, std::string("\"") + name.c_str() + "\" does not allow replacing items");
        finish(*job, result);
        return;
    }

    // Where each captured handle is now.
    std::unordered_map<const metadb_handle *, std::vector<t_size>> where;
    for (size_t r = 0; r < job->rows.size(); r++) {
        if (job->work.rows[r].skip == SwapSkip::None) where[job->rows[r].handle.get_ptr()];
    }
    metadb_handle_list items;
    pm->playlist_get_all_items(playlist, items);
    for (t_size i = 0; i < items.get_count(); i++) {
        auto found = where.find(items[i].get_ptr());
        if (found != where.end()) found->second.push_back(i);
    }

    struct Replacement {
        t_size index;
        metadb_handle_ptr handle;
        const SwapRow *row;
    };
    std::vector<Replacement> replacements;
    auto db = metadb::get();
    SwapConverter converter(job->playlistForms, conversions(), path::kNative);
    for (size_t r = 0; r < job->rows.size(); r++) {
        const SwapRow &row = job->rows[r];
        const SwapWorkRow &p = job->work.rows[r];
        if (p.skip != SwapSkip::None) {
            result.tally.skip(p.skip);
            logDebug("swap: " + row.native + ": " + swapSkipText(p.skip));
            continue;
        }
        const std::vector<t_size> &indices = where[row.handle.get_ptr()];
        if (indices.empty()) {
            result.tally.skip(SwapSkip::RowGone);
            logDebug("swap: " + row.native + ": " + swapSkipText(SwapSkip::RowGone));
            continue;
        }
        SwapSkip why = SwapSkip::None;
        // A link form (B11) is foobar2000's own spelling already: no SDK
        // conversion, so no budget either.
        const std::string canonical = p.linkPath.empty() ? converter.canonicalFor(p, why) : p.linkPath;
        if (canonical.empty()) {
            for (size_t k = 0; k < indices.size(); k++) result.tally.skip(why);
            logDebug("swap: " + row.native + ": " + swapSkipText(why) + " for " + p.libraryPath);
            continue;
        }
        const metadb_handle_ptr handle = db->handle_create(canonical.c_str(), row.subsong);
        for (t_size index : indices) replacements.push_back({index, handle, &row});
    }
    if (result.tally.skippedFor(SwapSkip::SlowConversion) > 0) {
        logInfo("swap: the path conversions took over " + std::to_string(SwapConverter::kBudget.count() / 1000) + " ms; " +
                std::to_string(result.tally.skippedFor(SwapSkip::SlowConversion)) + " row(s) left as they are");
    }
    if (!replacements.empty()) {
        pm->playlist_undo_backup(playlist);
        // A library copy that nothing in foobar2000 has read yet gets a
        // handle with no info: SimPlaylist then groups its rows under an
        // empty header until playback reads the tags (UAT check 4). Those
        // handles are read below, in the background.
        metadb_handle_list unread;
        std::unordered_set<const metadb_handle *> seen;
        for (const Replacement &r : replacements) {
            if (pm->playlist_replace_item(playlist, r.index, r.handle)) {
                result.tally.swapped++;
                logDebug("swap: row " + std::to_string(r.index) + ": " + r.row->native + " -> " +
                         r.handle->get_path());
                metadb_info_container::ptr info;
                if (seen.insert(r.handle.get_ptr()).second && !r.handle->get_info_ref(info)) unread.add_item(r.handle);
            } else {
                result.tally.skip(SwapSkip::ReplaceRefused);
                logDebug("swap: row " + std::to_string(r.index) + ": " + swapSkipText(SwapSkip::ReplaceRefused));
            }
        }
        if (unread.get_count() > 0) {
            // No dialog, no error popups; foobar2000 reads on its own
            // threads, so neither the main thread nor the decorate path
            // waits on the library volume.
            const size_t count = unread.get_count();
            logDebug("swap: reading tags of " + std::to_string(count) + " swapped file(s) with no info");
            metadb_io_v2::get()->load_info_async(
                unread, metadb_io::load_info_default, core_api::get_main_window(),
                metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors,
                fb2k::makeCompletionNotify([count](unsigned code) {
                    logDebug("swap: tags read for " + std::to_string(count) + " file(s) (" +
                             readEndText(code) + ")");
                }));
        }
    }
    finish(*job, result);
}

} // namespace

t_size activePlaylist() {
    auto pm = playlist_manager::get();
    const t_size active = pm->get_active_playlist();
    return active < pm->get_playlist_count() ? active : SIZE_MAX;
}

PlaylistRef playlistRefFor(t_size playlist) {
    PlaylistRef ref;
    auto pm = playlist_manager::get();
    if (playlist == SIZE_MAX || playlist >= pm->get_playlist_count()) return ref;
    ref.index = playlist;
    auto v5 = playlist_manager_v5::tryGet();
    if (v5.is_valid()) {
        const GUID id = v5->playlist_get_guid(playlist);
        if (!(id == pfc::guid_null)) ref.id = fb2kx::fromGuid(id);
    }
    return ref;
}

t_size findPlaylist(const PlaylistRef &ref) {
    auto pm = playlist_manager::get();
    t_size playlist = SIZE_MAX;
    if (ref.id) {
        auto v5 = playlist_manager_v5::tryGet();
        if (v5.is_valid()) playlist = v5->find_playlist_by_guid(fb2kx::toGuid(*ref.id));
    } else {
        playlist = ref.index;
    }
    return playlist < pm->get_playlist_count() ? playlist : SIZE_MAX;
}

namespace {

// What one handle maps to.
enum class RowMatch { None, Income, Unchecked };

// `census`: the Delete census's rule (censusEntry): a row under a share
// link off the share is unchecked, even when it maps to an income path.
// Swap's own scans keep it an income row, so Swap decides about it.
RowMatch matchRow(const metadb_handle_ptr &handle, const std::unordered_set<std::string> &rootIds,
                  const IntakeView &view, NativePathMenuBudget *budget, pfc::string8 &native, ViewScratch &scratch,
                  SwapRow &out, bool census = false) {
    bool refused = false;
    const char *path = intakeNativePath(handle->get_path(), native, budget, &refused);
    const IntakeRecord *record = path != nullptr ? view.recordFor(path, scratch) : nullptr;
    const bool income = record != nullptr && rootIds.count(record->id);
    if (census) {
        const bool offShareLink = path != nullptr && view.underOffShareLink(path, scratch);
        const CensusEntry entry = censusEntry(path == nullptr && refused, offShareLink, income);
        if (entry != CensusEntry::Income) return entry == CensusEntry::Unchecked ? RowMatch::Unchecked : RowMatch::None;
    } else if (path == nullptr) {
        return refused ? RowMatch::Unchecked : RowMatch::None;
    }
    if (!income) return RowMatch::None;
    out.handle = handle;
    out.path = handle->get_path();
    out.subsong = handle->get_subsong_index();
    out.native = stripFileScheme(path);
    out.rootId = record->id;
    return RowMatch::Income;
}

// One playlist's income rows: each handle once, with its entries.
struct PlaylistScan {
    std::vector<SwapRow> rows;
    std::vector<size_t> entries;  // per row
    std::vector<t_size> indices;  // every income entry, ascending
    size_t unchecked = 0;         // entries not converted (census: also those under a share link off the share)
};

// `census`: as matchRow's.
PlaylistScan scanPlaylist(t_size playlist, const std::unordered_set<std::string> &rootIds, const IntakeView &view,
                          NativePathMenuBudget *budget, bool census = false) {
    PlaylistScan out;
    auto pm = playlist_manager::get();
    if (playlist == SIZE_MAX || playlist >= pm->get_playlist_count()) return out;
    metadb_handle_list items;
    pm->playlist_get_all_items(playlist, items);
    // Per handle: the row index, or -1 (no match), or -2 (unchecked).
    std::unordered_map<const metadb_handle *, std::int64_t> seen;
    pfc::string8 native;
    ViewScratch scratch;
    for (t_size i = 0; i < items.get_count(); i++) {
        pfc::inAutoReleasePool([&] {
            const metadb_handle_ptr handle = items[i];
            if (!handle.is_valid()) return;
            auto known = seen.find(handle.get_ptr());
            std::int64_t state;
            if (known != seen.end()) {
                state = known->second;
            } else {
                SwapRow row;
                const RowMatch match = matchRow(handle, rootIds, view, budget, native, scratch, row, census);
                if (match == RowMatch::Income) {
                    state = static_cast<std::int64_t>(out.rows.size());
                    out.rows.push_back(std::move(row));
                    out.entries.push_back(0);
                } else {
                    state = match == RowMatch::Unchecked ? -2 : -1;
                }
                seen.emplace(handle.get_ptr(), state);
            }
            if (state >= 0) {
                out.entries[static_cast<size_t>(state)]++;
                out.indices.push_back(i);
            } else if (state == -2) {
                out.unchecked++;
            }
        });
    }
    return out;
}

} // namespace

std::vector<SwapRow> swapRowsFromHandles(metadb_handle_list_cref handles, const std::unordered_set<std::string> &rootIds,
                                         const IntakeView &view, NativePathMenuBudget *budget, size_t *unchecked) {
    std::vector<SwapRow> out;
    if (unchecked) *unchecked = 0;
    std::unordered_set<const metadb_handle *> seen;
    pfc::string8 native;
    ViewScratch scratch;
    for (t_size i = 0; i < handles.get_count(); i++) {
        pfc::inAutoReleasePool([&] {
            const metadb_handle_ptr handle = handles[i];
            if (!handle.is_valid() || !seen.insert(handle.get_ptr()).second) return;
            SwapRow row;
            const RowMatch match = matchRow(handle, rootIds, view, budget, native, scratch, row);
            if (match == RowMatch::Income) {
                out.push_back(std::move(row));
            } else if (match == RowMatch::Unchecked && unchecked) {
                (*unchecked)++;
            }
        });
    }
    return out;
}

std::vector<SwapRow> swapIncomeRows(t_size playlist, const std::unordered_set<std::string> &rootIds,
                                    const IntakeView &view, NativePathMenuBudget *budget, size_t *unchecked) {
    PlaylistScan scan = scanPlaylist(playlist, rootIds, view, budget);
    if (unchecked) *unchecked = scan.unchecked;
    return std::move(scan.rows);
}

IncomeRowCensus incomeRowCensus(const std::unordered_set<std::string> &rootIds, const IntakeView &view,
                                const PlaylistRef &first) {
    IncomeRowCensus out;
    auto pm = playlist_manager::get();
    const t_size count = pm->get_playlist_count();
    out.searched = count;
    const t_size firstIndex = findPlaylist(first);
    std::vector<t_size> order;
    if (firstIndex != SIZE_MAX) order.push_back(firstIndex);
    for (t_size p = 0; p < count; p++) {
        if (p != firstIndex) order.push_back(p);
    }
    NativePathMenuBudget budget;
    std::unordered_map<const metadb_handle *, size_t> rowOf;
    for (t_size p : order) {
        PlaylistScan scan = scanPlaylist(p, rootIds, view, &budget, true);
        out.unchecked += scan.unchecked;
        if (scan.indices.empty()) continue;
        out.playlists.push_back(playlistRefFor(p));
        out.total += scan.indices.size();
        if (p == firstIndex) out.inFirst = scan.indices.size();
        for (size_t r = 0; r < scan.rows.size(); r++) {
            auto known = rowOf.find(scan.rows[r].handle.get_ptr());
            if (known != rowOf.end()) {
                out.rows[known->second].entries += scan.entries[r];
                continue;
            }
            rowOf.emplace(scan.rows[r].handle.get_ptr(), out.rows.size());
            out.rows.push_back({scan.rows[r].rootId, scan.rows[r].native, scan.entries[r]});
        }
    }
    return out;
}

IncomeSwapHost incomeSwapHost() {
    IncomeSwapHost host;
    host.clock = intakeClock();
    host.activePlaylist = [] { return playlistRefFor(activePlaylist()); };
    host.census = incomeRowCensus;
    host.swap = [](const PlaylistRef &ref, const RootIds &ids, const std::shared_ptr<const IntakeView> &view,
                   std::function<void()> done, std::string &why) {
        const t_size playlist = findPlaylist(ref);
        if (playlist == SIZE_MAX) return SwapStart::NoRows;
        NativePathMenuBudget budget;
        std::vector<SwapRow> rows = swapIncomeRows(playlist, ids, *view, &budget);
        if (rows.empty()) return SwapStart::NoRows;
        const bool started =
            swapStart(playlist, std::move(rows), view, [done = std::move(done)](const SwapResult &) { done(); }, why);
        return started ? SwapStart::Started : SwapStart::Refused;
    };
    return host;
}

bool swapStart(t_size playlist, std::vector<SwapRow> rows, std::shared_ptr<const IntakeView> view,
               std::function<void(const SwapResult &result)> done, std::string &why) {
    SwapState &st = swapState();
    if (st.stopped) {
        why = "intake is not running";
        return false;
    }
    if (st.running) {
        why = "another swap is still running";
        return false;
    }
    if (!view || rows.empty()) {
        why = "no row points at an income path of these roots";
        return false;
    }
    auto pm = playlist_manager::get();
    if (playlist == SIZE_MAX || playlist >= pm->get_playlist_count()) {
        why = "no active playlist";
        return false;
    }
    auto job = std::make_shared<SwapJob>();
    job->playlist = playlistRefFor(playlist);
    {
        metadb_handle_list items;
        pm->playlist_get_all_items(playlist, items);
        // B11: the share links of the view the menu matched with; none
        // configured costs nothing here.
        const std::vector<MountAliases::LinkEntry> &links = view->aliases().links();
        std::string buffer;
        for (t_size i = 0; i < items.get_count(); i++) {
            if (!items[i].is_valid()) continue;
            const char *path = items[i]->get_path();
            noteVolumeForm(job->playlistForms, path, path::kNative);
            if (!links.empty()) noteLinkForm(job->work.linkForms, links, path, buffer, path::kNative);
        }
        if (!job->work.linkForms.links.empty()) {
            std::string used;
            for (const std::string &linkKey : job->work.linkForms.links) used += (used.empty() ? "" : ", ") + linkKey;
            logDebug("swap: the playlist uses share link(s) " + used + ": rows get the link form");
        }
        if (!job->work.linkForms.otherCase.empty()) {
            // Their rows match nothing and the link form cannot be spelled
            // as they spell it: say why, once per swap.
            std::string other;
            for (const std::string &linkKey : job->work.linkForms.otherCase) other += (other.empty() ? "" : ", ") + linkKey;
            logInfo("swap: items of the playlist spell share link(s) " + other +
                    " in another letter case; share_links must spell them as the items do");
        }
    }
    for (SwapRow &row : rows) {
        if (!job->work.records.count(row.rootId)) {
            const IntakeRecord *record = view->snapshot().recordForId(row.rootId);
            if (record != nullptr && swapQualifies(*record)) job->work.records.emplace(row.rootId, *record);
        }
        SwapWorkRow planned;
        planned.native = row.native;
        planned.rootId = row.rootId;
        job->work.rows.push_back(std::move(planned));
        job->rows.push_back(std::move(row));
    }
    job->work.view = std::move(view);
    job->done = std::move(done);
    st.running = true;
    job->serial = ++st.serial;
    logInfo("swap: starting for " + std::to_string(job->rows.size()) + " row(s) of " +
            std::to_string(job->work.records.size()) + " root(s)");
    // B14: until finish() (or quit, which clears the status bar).
    activityHub().begin(activitySwapKey(job->serial), ActivityKind::Swap, job->rows.size(), std::string());
    st.lane->post([job, executor = intakeExecutor()] {
        planSwapWork(job->work, mountTable(), {sidecarFiles(), probeFile}, path::kNative);
        executor->postMain([job] { applyOnMain(job); });
    });
    return true;
}

bool swapRunning() {
    return swapState().running;
}

void swapReadPlacedFiles(std::vector<IntakeRecord> records,
                         std::function<void(std::vector<PlacedFilesReply> replies)> done) {
    SwapState &st = swapState();
    if (st.stopped) return;
    st.readLane->post([records = std::move(records), done = std::move(done), executor = intakeExecutor()] {
        auto replies = std::make_shared<std::vector<PlacedFilesReply>>(
            readPlacedFiles(records, sidecarFiles(), path::kNative));
        executor->postMain([replies, done] {
            if (swapState().stopped) return;
            if (done) done(std::move(*replies));
        });
    });
}

void swapShutdown() {
    swapState().stopped = true;
}

JL_COMPONENT_END
