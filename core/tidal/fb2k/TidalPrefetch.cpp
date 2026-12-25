//
//  TidalPrefetch.cpp
//
//  When a track starts, resolves and downloads the one that plays after it, so
//  that it opens without a gap
//

#include "tidal/PlaybackPolicy.h"
#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalHost.h"

JL_COMPONENT_BEGIN(tidal)
namespace {

// Every reason not to is logged: a prefetch that never ran would look exactly
// like one that ran and missed, and show only as a gap before the next track.
void logSkip(const char *reason) { logDebug(std::string("Prefetch skipped: ") + reason); }

/// The track foobar2000 will play after `current`, or an empty handle.
///
/// The queue wins: what is in it plays next whatever the playlist has. Else it
/// is the entry after the playing one. The SDK's own lookup for that position
/// gives up when the playing item has left the playlist it started from, so
/// then look for the handle in the playing playlist (the first one; with
/// duplicates it may be the wrong neighbour, which only costs a cache miss).
metadb_handle_ptr nextTrackAfter(const metadb_handle_ptr &current) {
    const auto playlists = playlist_manager::get();

    if (playlists->queue_get_count() > 0) {
        pfc::list_t<t_playback_queue_item> queue;
        playlists->queue_get_contents(queue);
        if (queue.get_count() > 0) return queue[0].m_handle;
    }

    constexpr t_size none = ~static_cast<t_size>(0);
    t_size playlist = none, item = none;
    if (!playlists->get_playing_item_location(&playlist, &item)) {
        playlist = playlists->get_playing_playlist();
        if (playlist == none || playlist >= playlists->get_playlist_count()) {
            logSkip("no playing playlist");
            return {};
        }
        if (current.is_empty() || !playlists->playlist_find_item(playlist, current, item)) {
            logSkip("playing track not found in the playing playlist");
            return {};
        }
    }
    if (item + 1 >= playlists->playlist_get_item_count(playlist)) {
        logSkip("playing track is the last in its playlist");
        return {};
    }
    return playlists->playlist_get_item_handle(playlist, item + 1);
}

void prefetch(const char *path) {
    const auto parsed = parseUrl(path);
    if (!parsed || parsed->type != ContentType::Track) return logSkip("next track is not a Tidal track");

    // The entry's own quality, if it has one: what the decoder will ask for.
    const Quality wanted = parsed->quality.value_or(TidalConfig::getPreferredQuality());
    TidalComponent &tidal = component();
    tidal.platform.services.streams.resolveStream(
        parsed->id, wanted, [&tidal, id = parsed->id, wanted](const Shared<PlaybackInfo> &info, const std::optional<Failure> &failure) {
            if (!info) {
                return logInfo(("Prefetch of next track " + id + " failed: " + (failure ? failure->message : "no playback info")).c_str());
            }
            // The decoder waits for the tags, too.
            tidal.platform.services.streams.fetchTrack(id, [](const Shared<Track> &, const std::optional<Failure> &) {});

            if (!isInSegments(*info, true)) return;
            // At the resolved quality, which is what the decoder looks for, and
            // may be lower than the one asked for.
            logDebug("Prefetching next track " + id + " at " + std::string(qualityName(info->quality)) + " (requested " +
                     std::string(qualityName(wanted)) + ", " + std::to_string(info->dashSegmentCount) + " segments)");
            tidal.platform.dash.prefetch(dashTrack(id, *info));
        });
}

class TidalPrefetch : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track; }

    void on_playback_new_track(metadb_handle_ptr track) override {
        logDebug("Prefetch: track started, looking up the next one");
        if (!TidalConfig::isDASHEnabled()) return logSkip("DASH disabled");

        // Playlist calls can throw, and an exception that leaves this callback
        // ends foobar2000.
        metadb_handle_ptr next;
        try {
            next = nextTrackAfter(track);
        } catch (const std::exception &e) {
            return logSkip(e.what());
        }
        if (next.is_valid()) prefetch(next->get_path());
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

FB2K_SERVICE_FACTORY(TidalPrefetch);

}
JL_COMPONENT_END
