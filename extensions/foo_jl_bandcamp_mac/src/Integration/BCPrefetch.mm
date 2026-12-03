//
//  BCPrefetch.mm
//  When a song starts, preloads the next song of the playlist (link, size, first block and tail).
//

#include "../fb2k_sdk.h"
#import "../Services/BCStreamStore.h"

namespace {

class BCPrefetch : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track; }

    void on_playback_new_track(metadb_handle_ptr) override {
        @autoreleasepool {
            auto pm = playlist_manager::get();
            t_size playlist = 0, item = 0;
            if (!pm->get_playing_item_location(&playlist, &item)) return;
            if (item + 1 >= pm->playlist_get_item_count(playlist)) return;
            metadb_handle_ptr next = pm->playlist_get_item_handle(playlist, item + 1);
            if (next.is_empty()) return;
            [[BCStreamStore shared] preloadPaths:@[[NSString stringWithUTF8String:next->get_path()]]];
        }
    }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_stop(play_control::t_stop_reason) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info &) override {}
    void on_playback_dynamic_info_track(const file_info &) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};

FB2K_SERVICE_FACTORY(BCPrefetch);

}  // namespace
