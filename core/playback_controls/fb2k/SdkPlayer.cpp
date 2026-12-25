#include "playback_controls/fb2k/SdkPlayer.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
std::optional<std::string> format(playback_control& player, const titleformat_object::ptr& script) {
    pfc::string8 text;
    if (!player.playback_format_title(nullptr, text, script, nullptr, playback_control::display_level_all)) return std::nullopt;
    return text.c_str();
}
}

void SdkPlayer::report(const char* what) {
    console::error((std::string("[PlaybackControls] Failed to ") + what).c_str());
}

template <class F> bool SdkPlayer::attempt(const char* what, F f) {
    try {
        f();
        return true;
    } catch (...) {
        report(what);
        return false;
    }
}

void SdkPlayer::setFormats(const std::string& topRow, const std::string& bottomRow) {
    attempt("compile titleformat scripts", [&] {
        const auto compiler = titleformat_compiler::get();
        compiler->compile_safe(topRow_, topRow.c_str());
        compiler->compile_safe(bottomRow_, bottomRow.c_str());
    });
}

std::optional<Player::State> SdkPlayer::state() {
    State now;
    const bool known = attempt("update playback state", [&] {
        const auto player = playback_control::get();
        now.playing = player->is_playing();
        now.paused = player->is_paused();
        now.canSeek = player->playback_can_seek();
        now.stopAfterCurrent = player->get_stop_after_current();
        const auto manager = playlist_manager::get();
        if (const t_size order = manager->playback_order_get_active(); order < manager->playback_order_get_count()) {
            now.order = manager->playback_order_get_name(order);
        }
        t_size playlist = 0, item = 0;
        now.inPlaylist = now.playing && manager->get_playing_item_location(&playlist, &item);
    });
    return known ? std::optional(now) : std::nullopt;
}

std::optional<Player::Track> SdkPlayer::track() {
    Track now;
    const bool known = attempt("update track info", [&] {
        const auto player = playback_control::get();
        now.playing = player->is_playing();
        if (!now.playing) return;
        if (topRow_.is_valid()) now.topRow = format(*player, topRow_);
        if (bottomRow_.is_valid()) now.bottomRow = format(*player, bottomRow_);
        now.time = player->playback_get_position();
        metadb_handle_ptr track;
        if (player->get_now_playing(track)) now.length = track->get_length();
    });
    return known ? std::optional(std::move(now)) : std::nullopt;
}

std::optional<Player::Volume> SdkPlayer::volume() {
    Volume now;
    const bool known = attempt("read the volume", [&] {
        const auto player = playback_control_v3::get();
        now.custom = player->custom_volume_is_active();
        if (!now.custom) {
            now.db = player->get_volume();
            return;
        }
        now.lowest = player->custom_volume_min();
        now.highest = player->custom_volume_max();
        now.value = player->custom_volume_get();
        playback_control_v4::ptr newer;
        if (!playback_control_v4::tryGet(newer)) return;
        const auto device = newer->get_volume_interface();     // not kept: it goes with the output
        if (device.is_valid() && device->getStyle() == volume_control::styleArbitrary) now.muted = device->arbitraryGetMute();
    });
    return known ? std::optional(now) : std::nullopt;
}

std::optional<std::string> SdkPlayer::text(const std::string& format) {
    std::optional<std::string> made;
    attempt("make a text", [&] {
        const auto player = playback_control::get();
        if (!player->is_playing()) return;
        if (compiled_.size() >= 64 && !compiled_.contains(format)) compiled_.clear();   // left from arrangements since changed
        titleformat_object::ptr& script = compiled_[format];
        if (script.is_empty()) titleformat_compiler::get()->compile_safe(script, format.c_str());
        made = playback_controls::format(*player, script);
    });
    return made;
}

bool SdkPlayer::checkFormat(const std::string& format) {
    bool good = false;
    attempt("check a title format", [&] {
        titleformat_object::ptr script;
        good = titleformat_compiler::get()->compile(script, format.c_str());
    });
    return good;
}

std::vector<std::string> SdkPlayer::orders() {
    std::vector<std::string> names;
    attempt("list the playback orders", [&] {
        const auto manager = playlist_manager::get();
        const t_size count = manager->playback_order_get_count();
        for (t_size i = 0; i < count; i++) names.emplace_back(manager->playback_order_get_name(i));
    });
    return names;
}

void SdkPlayer::setOrder(std::size_t index) {
    attempt("set the playback order", [&] {
        const auto manager = playlist_manager::get();
        if (index < manager->playback_order_get_count()) manager->playback_order_set_active(index);
    });
}

void SdkPlayer::run(const Item& item) {
    switch (item.type) {
        case ItemType::PlayPause: playOrPause(); break;
        case ItemType::Stop: stop(); break;
        case ItemType::Previous: previous(); break;
        case ItemType::Next: next(); break;
        case ItemType::Random:
            attempt("play a random track", [] { playback_control::get()->start(playback_control::track_command_rand); });
            break;
        case ItemType::JumpBack:
        case ItemType::JumpForward:
            attempt("jump", [&] {
                playback_control::get()->playback_seek_delta(item.type == ItemType::JumpBack ? -item.seconds : item.seconds);
            });
            break;
        case ItemType::StopAfterCurrent:
            attempt("change stop after current", [] { playback_control::get()->toggle_stop_after_current(); });
            break;
        default: break;
    }
}

void SdkPlayer::playOrPause() { attempt("play/pause", [] { playback_control::get()->play_or_pause(); }); }
void SdkPlayer::stop() { attempt("stop", [] { playback_control::get()->stop(); }); }
void SdkPlayer::previous() { attempt("go to previous", [] { playback_control::get()->previous(); }); }
void SdkPlayer::next() { attempt("go to next", [] { playback_control::get()->next(); }); }

bool SdkPlayer::setVolume(float db) {
    bool custom = false;
    attempt("set volume", [&] {
        const auto player = playback_control_v3::get();
        custom = player->custom_volume_is_active();
        if (!custom) player->set_volume(db);
    });
    return !custom;
}

void SdkPlayer::stepVolume(int direction) {
    attempt("step volume", [direction] {
        const auto player = playback_control::get();
        if (direction > 0) player->volume_up();
        else if (direction < 0) player->volume_down();
    });
}

void SdkPlayer::toggleDeviceMute() { attempt("mute the device", [] { playback_control::get()->volume_mute_toggle(); }); }

void SdkPlayer::showPlayingTrack() {
    attempt("navigate to playing track", [] {
        const auto manager = playlist_manager::get();
        t_size playlist = 0, item = 0;
        if (!manager->get_playing_item_location(&playlist, &item)) return;
        // Activate first, as foobar2000's Show now playing does: playlist views and lists that follow the active
        // playlist switch to it.
        manager->set_active_playlist(playlist);
        manager->playlist_ensure_visible(playlist, item);
        manager->playlist_set_focus_item(playlist, item);
    });
}

JL_COMPONENT_END
