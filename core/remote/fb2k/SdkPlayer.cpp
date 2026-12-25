//
//  SdkPlayer.cpp
//

#include "remote/fb2k/SdkPlayer.h"

#include "remote/RemoteApi.h"
#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(remote)

namespace {

static_assert(kNoIndex == pfc_infinite);

class SdkPlayer final : public Player {
public:
    void playOrPause() override { control()->play_or_pause(); }
    void playOrUnpause() override { control()->play_or_unpause(); }
    void pause() override { control()->pause(true); }
    void stop() override { control()->stop(); }
    void next() override { control()->next(); }
    void previous() override { control()->previous(); }
    void toggleMute() override { control()->volume_mute_toggle(); }
    void volumeUp() override { control()->volume_up(); }
    void volumeDown() override { control()->volume_down(); }
    void setVolume(double db) override { control()->set_volume(static_cast<float>(db)); }
    void seek(double seconds) override { control()->playback_seek(seconds); }
    void playItem(std::size_t playlist, std::size_t item) override { playlists()->playlist_execute_default_action(playlist, item); }

    bool isPlaying() override { return control()->is_playing(); }
    bool isPaused() override { return control()->is_paused(); }
    double volume() override { return control()->get_volume(); }
    // is_muted() compares get_volume() with -100 dB, which means nothing with
    // device-controlled volume: ask the device's volume control (2.25+) then.
    bool isMuted() override {
        const auto pc = control();
        if (!pc->custom_volume_is_active()) return pc->is_muted();
        playback_control_v4::ptr pc4;
        if (playback_control_v4::tryGet(pc4)) {
            const volume_control::ptr vc = pc4->get_volume_interface();
            if (vc.is_valid() && vc->getStyle() == volume_control::styleArbitrary) return vc->arbitraryGetMute();
        }
        return pc->is_muted();
    }
    bool deviceControlsVolume() override { return control()->custom_volume_is_active(); }
    bool canSeek() override { return control()->playback_can_seek(); }
    double length() override { return control()->playback_get_length(); }
    NowPlaying nowPlaying() override {
        const auto pc = control();
        const Scripts& s = scripts();
        const auto text = [&pc](const titleformat_object::ptr& script) {
            pfc::string8 out;
            if (!pc->playback_format_title(nullptr, out, script, nullptr, playback_control::display_level_titles)) return std::string();
            return std::string(out.c_str());
        };
        return {{text(s.title), text(s.artist), text(s.album)}, pc->playback_get_position(), pc->playback_get_length(),
                pc->playback_can_seek()};
    }

    std::size_t playlistCount() override { return playlists()->get_playlist_count(); }
    std::string playlistName(std::size_t playlist) override {
        pfc::string8 name;
        playlists()->playlist_get_name(playlist, name);
        return name.c_str();
    }
    std::size_t itemCount(std::size_t playlist) override { return playlists()->playlist_get_item_count(playlist); }
    std::size_t activePlaylist() override { return playlists()->get_active_playlist(); }
    PlaylistPosition playingItem() override {
        PlaylistPosition at;
        if (!playlists()->get_playing_item_location(&at.playlist, &at.item)) return {};
        return at;
    }
    PlaylistItem item(std::size_t playlist, std::size_t item) override {
        const auto pm = playlists();
        const Scripts& s = scripts();
        const auto text = [&](const titleformat_object::ptr& script) {
            pfc::string8 out;
            pm->playlist_item_format_title(playlist, item, nullptr, out, script, nullptr, playback_control::display_level_none);
            return std::string(out.c_str());
        };
        PlaylistItem result{{text(s.title), text(s.artist), text(s.album)}, 0, std::nullopt};
        metadb_handle_ptr track;
        if (pm->playlist_get_item_handle(track, playlist, item)) {
            result.length = track->get_length();
            result.key = keyOf(track);
        }
        return result;
    }
    std::optional<std::uint64_t> itemKeyAt(std::size_t playlist, std::size_t item) override {
        metadb_handle_ptr track;
        if (!playlists()->playlist_get_item_handle(track, playlist, item)) return std::nullopt;
        return keyOf(track);
    }

private:
    struct Scripts {
        titleformat_object::ptr title, artist, album;
    };

    static playback_control_v3::ptr control() { return playback_control_v3::get(); }   // v3: device volume
    static playlist_manager::ptr playlists() { return playlist_manager::get(); }
    static std::uint64_t keyOf(const metadb_handle_ptr& track) {
        return itemKey(track->get_path(), track->get_subsong_index());
    }
    // Compiled once, on first use.
    const Scripts& scripts() {
        if (!scripts_) {
            Scripts made;
            const auto compiler = titleformat_compiler::get();
            compiler->compile_safe(made.title, "%title%");      // Falls back to the file name
            compiler->compile_safe(made.artist, "[%artist%]");
            compiler->compile_safe(made.album, "[%album%]");
            scripts_ = made;
        }
        return *scripts_;
    }

    std::optional<Scripts> scripts_;
};

} // namespace

std::unique_ptr<Player> makeSdkPlayer() { return std::make_unique<SdkPlayer>(); }

JL_COMPONENT_END
