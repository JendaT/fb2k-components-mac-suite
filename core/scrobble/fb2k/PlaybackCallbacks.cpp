//
//  PlaybackCallbacks.cpp
//  foo_jl_scrobble_mac
//
//  foobar2000's playback events for the PlaybackWatcher
//

#include "fb2k/SdkServices.h"
#include "scrobble/Scrobbler.h"

JL_COMPONENT_BEGIN(scrobble)
namespace {

std::optional<TrackTags> tagsOf(const metadb_handle_ptr& track) {
    metadb_info_container::ptr info;
    if (!track.is_valid() || !track->get_info_ref(info)) return std::nullopt;
    const file_info& fi = info->info();
    const auto tag = [&](const char* name) {
        const char* value = fi.meta_get(name, 0);
        return value ? std::optional<std::string>(value) : std::nullopt;
    };
    return TrackTags{tag("artist"), tag("title"), tag("album"), tag("album artist"), tag("tracknumber"), fi.get_length()};
}

class ScrobblePlayCallback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track | flag_on_playback_stop | flag_on_playback_pause | flag_on_playback_seek | flag_on_playback_time |
               flag_on_playback_edited | flag_on_playback_dynamic_info_track;
    }

    void on_playback_new_track(metadb_handle_ptr track) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_new_track", [&] { watcher().newTrack(tagsOf(track)); });
    }
    void on_playback_time(double time) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_time", [&] { watcher().time(time); });
    }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_stop", [&] {
            watcher().stop(reason == play_control::stop_reason_starting_another ? PlaybackWatcher::Stop::StartingAnother
                           : reason == play_control::stop_reason_shutting_down  ? PlaybackWatcher::Stop::ShuttingDown
                                                                                : PlaybackWatcher::Stop::Ended);
        });
    }
    void on_playback_seek(double time) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_seek", [&] { watcher().seek(time); });
    }
    void on_playback_edited(metadb_handle_ptr track) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_edited", [&] { watcher().edited(tagsOf(track)); });
    }
    void on_playback_pause(bool paused) override {
        fb2kx::guarded("[Scrobble] Exception in on_playback_pause", [&] { watcher().pause(paused); });
    }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_dynamic_info_track(const file_info&) override {}
    void on_volume_change(float) override {}

private:
    static PlaybackWatcher& watcher() { return scrobbler().playback; }
};

FB2K_SERVICE_FACTORY(ScrobblePlayCallback);

} // namespace
JL_COMPONENT_END
