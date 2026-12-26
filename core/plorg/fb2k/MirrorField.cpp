//
//  MirrorField.cpp
//  foo_plorg
//

#include "plorg/fb2k/MirrorField.h"

#include <SDK/foobar2000.h>

#include <cstring>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace {

class plorg_mirror_field_provider : public metadb_display_field_provider {
public:
    t_uint32 get_field_count() override { return 1; }

    void get_field_name(t_uint32 index, pfc::string_base &out) override {
        if (index == 0) out = "plorg_mirror_status";
    }

    bool process_field(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) override {
        if (index != 0 || !handle || !out) return false;
        try {
            const auto snapshot = currentMirrorSnapshot();
            const char *path = snapshot ? handle->get_path() : nullptr;
            const char *text = path ? mirrorValueText(mirrorValueForPath(snapshot.get(), path, std::strlen(path))) : nullptr;
            if (!text) return false;
            out->write(titleformat_inputtypes::unknown, text);
            return true;
        } catch (...) {
            return false;
        }
    }
};

FB2K_SERVICE_FACTORY(plorg_mirror_field_provider);

// Every track that can show the field: all playlists, the Media Library and
// the playing track.
void collect(metadb_handle_list &out) {
    const auto playlists = playlist_manager::get();
    const size_t count = playlists->get_playlist_count();
    for (size_t i = 0; i < count; i++) {
        metadb_handle_list items;
        playlists->playlist_get_all_items(i, items);
        out.add_items(items);
    }
    metadb_handle_list library;
    library_manager::get()->get_all_items(library);
    out.add_items(library);
    metadb_handle_ptr playing;
    if (playback_control::get()->get_now_playing(playing)) out.add_item(playing);
}

} // namespace

struct MirrorRefresh::Work {
    metadb_handle_list tracks;  // taken and let go on the main thread only
    std::shared_ptr<const MirrorSnapshot> from, to;
    std::vector<size_t> changed;  // indexes into tracks
    MonoTime begun{};
    size_t collected = 0;
};

MirrorRefresh::MirrorRefresh(Services services)
    : services_(std::move(services)), lane_(services_.executor->makeLane("com.foobar2000.plorg.mirror-refresh", Priority::Default)) {}

void MirrorRefresh::schedule() {
    if (scheduled_ || quitting_.cancelled()) return;
    scheduled_ = true;
    services_.executor->postMain([this] {
        scheduled_ = false;
        start();
    });
}

void MirrorRefresh::start() {
    if (quitting_.cancelled()) return;
    if (running_) {
        pending_ = true;
        return;
    }
    const auto target = currentMirrorSnapshot();
    if (mirrorSnapshotsEquivalent(last_.get(), target.get())) {
        last_ = target;
        return;
    }

    running_ = true;
    // By hand: after quitting the tracks must not be let go, as foobar2000 may be gone.
    Work *work = new Work();
    work->from = last_;
    work->to = target;
    work->begun = services_.clock->awake();
    collect(work->tracks);
    work->collected = work->tracks.get_count();

    lane_->post([this, work, quitting = quitting_] {
        work->tracks.sort_by_pointer_remove_duplicates();
        const size_t count = work->tracks.get_count();
        for (size_t i = 0; i < count; i++) {
            if ((i & 4095) == 0 && quitting.cancelled()) break;
            const char *path = work->tracks[i]->get_path();
            if (!path) continue;
            const size_t length = std::strlen(path);
            // Old and new values each use their own snapshot's prefixes, so a
            // changed share folder or a feature turned off empties old rows.
            if (mirrorValueForPath(work->from.get(), path, length) != mirrorValueForPath(work->to.get(), path, length)) work->changed.push_back(i);
        }
        services_.executor->postMain([this, work] { finish(work); });
    });
}

void MirrorRefresh::finish(Work *work) {
    if (quitting_.cancelled()) return;

    metadb_handle_list changed;
    for (const size_t i : work->changed) changed.add_item(work->tracks[i]);
    if (changed.get_count() > 0) metadb_io::get()->dispatch_refresh(changed);
    last_ = work->to;
    if (services_.passed) {
        services_.passed({.seconds = std::chrono::duration<double>(services_.clock->awake() - work->begun).count(),
                          .collected = work->collected,
                          .unique = work->tracks.get_count(),
                          .changed = work->changed.size()});
    }
    delete work;

    running_ = false;
    if (std::exchange(pending_, false)) start();
}

size_t playlistTracksUnderShare() {
    const auto snapshot = currentMirrorSnapshot();
    if (!snapshot || snapshot->prefixes.empty()) return 0;
    size_t total = 0;
    const auto playlists = playlist_manager::get();
    const size_t count = playlists->get_playlist_count();
    for (size_t i = 0; i < count; i++) {
        metadb_handle_list items;
        playlists->playlist_get_all_items(i, items);
        for (size_t row = 0; row < items.get_count(); row++) {
            const char *path = items[row]->get_path();
            uint64_t key = 0;
            if (path && keyForTrackPath(path, std::strlen(path), snapshot->prefixes, key)) total++;
        }
    }
    return total;
}

JL_COMPONENT_END
