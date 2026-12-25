//
//  GridProvider.cpp
//  core/bpm/fb2k
//

#include "bpm/fb2k/GridProvider.h"

#include "bpm/GridLog.h"
#include "bpm/fb2k/Platform.h"
#include "bpm/fb2k/TrackDecode.h"

#include <atomic>
#include <chrono>
#include <memory>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

namespace {

// ---------------------------------------------------------------------------
// Storage: a metadb index keyed on path + subsong. Change the GUID whenever
// the hashing changes, or old data would pin to the wrong tracks.
// ---------------------------------------------------------------------------

// {4C2B7E91-0A36-4F58-B1D4-8E5A27C91F03}
const GUID guid_grid_index = { 0x4c2b7e91, 0x0a36, 0x4f58, { 0xb1, 0xd4, 0x8e, 0x5a, 0x27, 0xc9, 0x1f, 0x03 } };

// Grids of tracks no longer in the library stay this long
const t_filetimestamp kRetention = system_time_periods::week * 26;

std::atomic<bool> g_indexReady{ false };

metadb_index_hash hashLocation(const playable_location &location) {
    pfc::string8 key;
    key << location.get_path() << "|" << location.get_subsong();
    return hasher_md5::get()->process_single_string(key).xorHalve();
}

class GridIndexClient : public metadb_index_client {
public:
    metadb_index_hash transform(const file_info &, const playable_location &location) override { return hashLocation(location); }
};

metadb_index_manager::ptr indexManager() {
    static metadb_index_manager *cached = metadb_index_manager::get().detach();
    return cached;
}

class GridIndexInit : public init_stage_callback {
public:
    void on_init_stage(t_uint32 stage) override {
        if (stage != init_stages::before_config_read) return;
        auto api = indexManager();
        try {
            api->add(new service_impl_single_t<GridIndexClient>(), guid_grid_index, kRetention);
            g_indexReady = true;
        } catch (std::exception const &e) {
            api->remove(guid_grid_index);
            FB2K_console_formatter() << "[BPM] Beat grid store unavailable: " << e;
        }
    }
};
FB2K_SERVICE_FACTORY(GridIndexInit);

std::string keyOf(const metadb_handle_ptr &item) { return gridKey(item->get_path(), item->get_subsong_index()); }

// ---------------------------------------------------------------------------
// The analysis: one track at a time, at background priority, so playback and
// the consumers' own analysis come first
// ---------------------------------------------------------------------------

GridQueue<metadb_handle_ptr> &queue() {
    static auto *queue = new GridQueue<metadb_handle_ptr>;
    return *queue;
}

// Made with the first request: abort_callback_impl looks a service up when it
// is made, and there are none while the component loads (a crash at launch)
struct Worker {
    std::shared_ptr<Lane> lane = executor().makeLane("BPM beat grids", Priority::Utility);
    abort_callback_impl abort;
};
Worker *g_worker = nullptr;     // main thread

// Stores on the main thread (as the SDK's sample writes its index), then
// tells the consumers
void store(const metadb_handle_ptr &item, const StoredGrid &grid, double seconds) {
    FB2K_console_formatter() << "[BPM] " << gridLogLine(grid, seconds, item->get_path()).c_str();
    auto blob = std::make_shared<std::vector<uint8_t>>(encodeStoredGrid(grid));
    metadb_handle_ptr handle = item;
    fb2k::inMainThread([handle, blob] {
        if (g_indexReady) indexManager()->set_user_data(guid_grid_index, hashLocation(handle->get_location()), blob->data(), blob->size());
        notifyGridReady(handle);
    });
}

void fail(const metadb_handle_ptr &item, const std::string &problem) {
    FB2K_console_formatter() << "[BPM] Beat grid failed (" << problem.c_str() << "): " << item->get_path();
    queue().failed(keyOf(item));
    metadb_handle_ptr handle = item;
    fb2k::inMainThread([handle] { notifyGridReady(handle); });
}

void analyse(const metadb_handle_ptr &item, abort_callback &abort) {
    const MonoTime started = systemClock()->continuous();
    try {
        const DecodedTrack track = decodeTrack(item, abort);
        const double seconds = std::chrono::duration<double>(systemClock()->continuous() - started).count();
        if (!track.problem.empty()) {
            fail(item, track.problem);
            return;
        }
        store(item, toStored(analyseDecodedTrack(track, hintsFor(item))), seconds);
    } catch (exception_aborted const &) {
        // shutting down
    } catch (std::exception const &e) {
        fail(item, e.what());
    }
}

void analyseNext(abort_callback &abort) {
    const std::optional<metadb_handle_ptr> item = queue().next();
    if (!item) return;
    pfc::inAutoReleasePool([&] { analyse(*item, abort); });
    queue().finished();
}

class GridServiceQuit : public initquit {
public:
    void on_quit() override {
        queue().stop();
        if (!g_worker) return;
        g_worker->abort.abort();
        g_worker->lane->dropPending();
        g_worker->lane->runAndWait([] {});      // the track in work
    }
};
FB2K_SERVICE_FACTORY(GridServiceQuit);

} // namespace

std::optional<StoredGrid> loadGrid(const metadb_handle_ptr &item) {
    if (!g_indexReady || !item.is_valid()) return std::nullopt;
    mem_block_container_impl blob;
    indexManager()->get_user_data(guid_grid_index, hashLocation(item->get_location()), blob);
    if (blob.get_size() == 0) return std::nullopt;
    return decodeStoredGrid(static_cast<const uint8_t *>(blob.get_ptr()), blob.get_size());
}

GridStatus gridStatus(const metadb_handle_ptr &item) {
    if (!item.is_valid() || !g_indexReady) return GridStatus::Unavailable;
    if (const auto status = queue().status(keyOf(item))) return *status;
    const std::optional<StoredGrid> stored = loadGrid(item);
    if (!stored) return GridStatus::NotAnalysed;
    return stored->available ? GridStatus::Ready : GridStatus::Unavailable;
}

void requestGrid(const metadb_handle_ptr &item, bool urgent) {
    if (!item.is_valid() || !g_indexReady || loadGrid(item)) return;
    if (!queue().request(keyOf(item), item, urgent)) return;
    if (!g_worker) {
        systemClock();
        g_worker = new Worker;
    }
    // One task for each track that waits
    g_worker->lane->post([worker = g_worker] { analyseNext(worker->abort); });
}

void storeAnalysedGrid(const metadb_handle_ptr &item, const BeatGrid &grid, double seconds) { store(item, toStored(grid), seconds); }

JL_COMPONENT_END
