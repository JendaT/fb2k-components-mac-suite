//
//  MirrorStatusField.mm
//  foo_plorg_mac
//
//  %plorg_mirror_status%: per track, whether its file is on the mirror SSD.
//
//  process_field only looks the path up in the current snapshot (no I/O, no
//  other foobar2000 calls, no metadb lock). Callers cache the strings, so
//  after each published snapshot a refresh pass finds the handles whose value
//  changed and hands them to metadb_io::dispatch_refresh in ONE call:
//  SimPlaylist rebuilds its view on every refresh notification.
//

#include "../fb2k_sdk.h"
#import "../Core/MirrorStatusService.h"
#include "MirrorStatusField.h"
// [plorg mirror selftest] begin (temporary, revert before merge)
#include "MirrorSelfTest.h"
// [plorg mirror selftest] end

#include <atomic>
#include <cstring>
#include <memory>
#include <vector>

using namespace plorg_mirror;

namespace {

std::atomic<bool> g_quitting{false};

class plorg_mirror_field_provider : public metadb_display_field_provider {
public:
    t_uint32 get_field_count() override { return 1; }

    void get_field_name(t_uint32 index, pfc::string_base &out) override {
        if (index == 0) out = "plorg_mirror_status";
    }

    bool process_field(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) override {
        if (index != 0 || !handle || !out) return false;
        try {
            std::shared_ptr<const MirrorSnapshot> snapshot = PlorgMirrorCurrentSnapshot();
            if (!snapshot) return false;
            const char *path = handle->get_path();
            if (!path) return false;
            const char *text = mirrorValueText(mirrorValueForPath(snapshot.get(), path, strlen(path)));
            if (!text) return false;
            out->write(titleformat_inputtypes::unknown, text);
            return true;
        } catch (...) {
            return false;
        }
    }
};

FB2K_SERVICE_FACTORY(plorg_mirror_field_provider);

// --- Refresh passes (state on the main thread) ------------------------------

struct RefreshPass {
    metadb_handle_list handles;                   // owned and released on main only
    std::shared_ptr<const MirrorSnapshot> from;   // last dispatched (null = none yet)
    std::shared_ptr<const MirrorSnapshot> to;
    std::vector<size_t> changed;                  // indexes into handles
    // [plorg mirror selftest] begin (temporary, revert before merge)
    double startTime = 0;
    size_t collected = 0;
    size_t unique = 0;
    // [plorg mirror selftest] end
};

std::shared_ptr<const MirrorSnapshot> g_lastDispatched;
bool g_passRunning = false;
bool g_passPending = false;
bool g_passScheduled = false;

dispatch_queue_t refreshQueue() {
    static dispatch_queue_t queue =
        dispatch_queue_create("com.foobar2000.plorg.mirror-refresh", DISPATCH_QUEUE_SERIAL);
    return queue;
}

// Every handle that can show the field: all playlists, the Media Library and
// the playing track.
void collectHandles(metadb_handle_list &out) {
    auto pm = playlist_manager::get();
    const size_t playlists = pm->get_playlist_count();
    for (size_t p = 0; p < playlists; p++) {
        metadb_handle_list items;
        pm->playlist_get_all_items(p, items);
        out.add_items(items);
    }
    metadb_handle_list library;
    library_manager::get()->get_all_items(library);
    out.add_items(library);
    metadb_handle_ptr nowPlaying;
    if (playback_control::get()->get_now_playing(nowPlaying)) out.add_item(nowPlaying);
}

void startRefreshPass();

void finishRefreshPass(RefreshPass *pass) {
    // After on_quit the handles are never released: the core may be gone.
    if (g_quitting.load()) return;

    metadb_handle_list changed;
    for (size_t i : pass->changed) changed.add_item(pass->handles[i]);
    if (changed.get_count() > 0) metadb_io::get()->dispatch_refresh(changed);
    g_lastDispatched = pass->to;
    // [plorg mirror selftest] begin (temporary, revert before merge)
    PlorgMirrorSelfTestRefresh(CFAbsoluteTimeGetCurrent() - pass->startTime, pass->collected,
                               pass->unique, pass->changed.size());
    // [plorg mirror selftest] end
    delete pass;

    g_passRunning = false;
    if (g_passPending) {
        g_passPending = false;
        startRefreshPass();
    }
}

void startRefreshPass() {
    if (g_quitting.load()) return;
    if (g_passRunning) {
        g_passPending = true;
        return;
    }
    std::shared_ptr<const MirrorSnapshot> target = PlorgMirrorCurrentSnapshot();
    if (mirrorSnapshotsEquivalent(g_lastDispatched.get(), target.get())) {
        g_lastDispatched = target;
        return;
    }

    g_passRunning = true;
    RefreshPass *pass = new RefreshPass();
    pass->from = g_lastDispatched;
    pass->to = target;
    // [plorg mirror selftest] begin (temporary, revert before merge)
    pass->startTime = CFAbsoluteTimeGetCurrent();
    // [plorg mirror selftest] end
    collectHandles(pass->handles);
    // [plorg mirror selftest] begin (temporary, revert before merge)
    pass->collected = pass->handles.get_count();
    // [plorg mirror selftest] end

    dispatch_async(refreshQueue(), ^{
        pass->handles.sort_by_pointer_remove_duplicates();
        const size_t count = pass->handles.get_count();
        // [plorg mirror selftest] begin (temporary, revert before merge)
        pass->unique = count;
        // [plorg mirror selftest] end
        for (size_t i = 0; i < count; i++) {
            if ((i & 4095) == 0 && g_quitting.load()) break;
            const char *path = pass->handles[i]->get_path();
            if (!path) continue;
            size_t len = strlen(path);
            // Old and new values each use their own snapshot's prefixes, so a
            // changed share folder or a feature turned off empties old rows.
            if (mirrorValueForPath(pass->from.get(), path, len) !=
                mirrorValueForPath(pass->to.get(), path, len)) {
                pass->changed.push_back(i);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            finishRefreshPass(pass);
        });
    });
}

// Coalesces snapshots published in one main-queue turn into one pass.
void scheduleRefreshPass() {
    if (g_passScheduled || g_quitting.load()) return;
    g_passScheduled = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_passScheduled = false;
        startRefreshPass();
    });
}

class plorg_mirror_initquit : public initquit {
public:
    void on_init() override {
        @autoreleasepool {
            PlorgMirrorStatusService *service = [PlorgMirrorStatusService shared];
            service.snapshotPublishedHandler = ^{
                scheduleRefreshPass();
            };
            [service start];
        }
    }

    void on_quit() override {
        g_quitting.store(true);
        @autoreleasepool {
            [[PlorgMirrorStatusService shared] stop];
        }
    }
};

FB2K_SERVICE_FACTORY(plorg_mirror_initquit);

} // anonymous namespace

size_t PlorgMirrorCountPlaylistTracksUnderShare() {
    std::shared_ptr<const MirrorSnapshot> snapshot = PlorgMirrorCurrentSnapshot();
    if (!snapshot || snapshot->prefixes.empty()) return 0;
    size_t total = 0;
    auto pm = playlist_manager::get();
    const size_t playlists = pm->get_playlist_count();
    for (size_t p = 0; p < playlists; p++) {
        metadb_handle_list items;
        pm->playlist_get_all_items(p, items);
        const size_t count = items.get_count();
        for (size_t i = 0; i < count; i++) {
            const char *path = items[i]->get_path();
            uint64_t key = 0;
            if (path && keyForTrackPath(path, strlen(path), snapshot->prefixes, key)) total++;
        }
    }
    return total;
}
