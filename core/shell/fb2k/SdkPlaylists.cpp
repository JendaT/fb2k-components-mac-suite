//
//  SdkPlaylists.cpp
//  foo_jl_shell
//

#include "shell/fb2k/SdkPlaylists.h"

#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellContext.h"

JL_COMPONENT_BEGIN(shell)

namespace {

static_assert(pfc_infinite == SIZE_MAX);

class ActivationCallback final : public playlist_callback_impl_base {
public:
    explicit ActivationCallback(ActivePlaylistSource::Changed changed)
        : playlist_callback_impl_base(flag_on_playlist_activate), changed_(std::move(changed)) {}
    void on_playlist_activate(t_size before, t_size now) override {
        fb2kx::guarded("JL Shell: active playlist", [&] { changed_(before, now); });
    }

private:
    const ActivePlaylistSource::Changed changed_;
};

class SdkPlaylists final : public ActivePlaylistSource {
public:
    std::shared_ptr<void> watch(Changed changed) override {
        return std::make_shared<ActivationCallback>(std::move(changed));
    }

    std::optional<GuidBytes> guidAt(std::size_t index) override {
        if (index == SIZE_MAX) return std::nullopt;
        try {
            auto manager = playlist_manager_v5::get();
            if (index >= manager->get_playlist_count()) return std::nullopt;
            return fb2kx::fromGuid(manager->playlist_get_guid(index)).bytes;
        } catch (...) {
            return std::nullopt;
        }
    }

    std::optional<GuidBytes> active() override {
        try {
            return guidAt(playlist_manager::get()->get_active_playlist());
        } catch (...) {
            return std::nullopt;
        }
    }
};

}  // namespace

ActivePlaylistWatch& activePlaylistWatch() {
    static SdkPlaylists source;
    // Never destroyed: quitting has stopped it by the time the process ends.
    static ActivePlaylistWatch& watch = *new ActivePlaylistWatch(source, config(), quitState(), shellLog(), *platform().executor,
                                                                 platform().mouseButtonDown);
    return watch;
}

JL_COMPONENT_END
