#include <SDK/foobar2000.h>
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkArt.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
struct Copied { album_art_data::ptr art; SharedBytes file; };
Copied& copied() {
    static Copied last;
    return last;
}

class PlayingCoverWatch : public initquit {
public:
    void on_init() override {
        now_playing_album_art_notify_manager::ptr manager;
        if (now_playing_album_art_notify_manager::tryGet(manager)) {
            m_notify = manager->add([](album_art_data::ptr) { playerUpdates().coverChanged(); });
        }
    }
    void on_quit() override {
        if (m_notify) now_playing_album_art_notify_manager::get()->remove(m_notify);
        m_notify = nullptr;
        copied() = {};
    }

private:
    now_playing_album_art_notify* m_notify = nullptr;
};

FB2K_SERVICE_FACTORY(PlayingCoverWatch);
}

SharedBytes playingCover() {
    now_playing_album_art_notify_manager::ptr manager;
    if (core_api::is_shutting_down() || !now_playing_album_art_notify_manager::tryGet(manager)) return nullptr;
    const album_art_data::ptr now = manager->current();
    if (now.is_empty() || now->get_size() == 0) return nullptr;
    if (!album_art_data::equals(copied().art, now)) {          // often the same for a whole album
        const auto* bytes = static_cast<const std::uint8_t*>(now->get_ptr());
        copied() = {now, std::make_shared<const Bytes>(bytes, bytes + now->get_size())};
    }
    return copied().file;
}

JL_COMPONENT_END
