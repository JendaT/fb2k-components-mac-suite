//
//  PlaylistFindIndex.mm
//  foo_simplaylist_mac
//
//  See PlaylistFindIndex.h.
//

#include "PlaylistFindIndex.h"

#include "LocalSearch.h"
#include "../Core/ShutdownGate.h"

#include <exception>
#include <utility>

namespace simplaylist::find {

namespace {

constexpr size_t kCancelStride = 4096;  // the build looks at its cancel flag and the gate this often

dispatch_queue_t findQueue() {
    static dispatch_queue_t queue = dispatch_queue_create(
        "jl.simplaylist.find", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    return queue;
}

}  // namespace

void buildPlaylistFindIndex(t_size playlist, std::shared_ptr<std::atomic<bool>> cancel, IndexReady ready) {
    struct Work {
        metadb_handle_list tracks;
    };
    auto work = std::make_shared<GateHeld<Work>>(hostShutdownGate());
    if (!*work) return;
    auto manager = playlist_manager::get();
    if (playlist < manager->get_playlist_count()) manager->playlist_get_all_items(playlist, work->value().tracks);
    std::shared_ptr<std::atomic<bool>> flag = std::move(cancel);
    IndexReady done = [ready copy];
    dispatch_async(findQueue(), ^{
        std::shared_ptr<TextIndex> index;
        try {
            const metadb_handle_list &tracks = work->value().tracks;
            const size_t count = tracks.get_count();
            auto built = std::make_shared<TextIndex>();
            built->reserve(count, count * 64);
            for (size_t i = 0; i < count; i++) {
                if ((i % kCancelStride) == 0 && (flag->load() || hostIsShuttingDown())) return;
                built->add(simplaylist::search::ownSearchText(tracks[i]));
            }
            index = std::move(built);
        } catch (const std::exception &) {
            index.reset();
        } catch (...) {
            index.reset();
        }
        std::shared_ptr<const TextIndex> result = std::move(index);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (flag->load() || hostIsShuttingDown()) return;
            done(result);
        });
    });
}

}  // namespace simplaylist::find
