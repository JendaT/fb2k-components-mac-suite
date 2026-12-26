#include <SDK/foobar2000.h>
#include "fb2k/SdkServices.h"
#include "playback_controls/fb2k/ControlsHost.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
class PlaybackControlsInitQuit : public initquit {
public:
    void on_init() override {
        Log& log = *services().log;
        log.line("Initializing...");
        log.line("Initialized successfully");
    }
    void on_quit() override {
        services().log->line("Shutting down...");
        volumeMemory().save();
    }
};

FB2K_SERVICE_FACTORY(PlaybackControlsInitQuit);
}

PanelShared panelShared() {
    return {arrangements(), services().log, playerUpdates(), volumeMemory(), selectors(), menuCommands(), services().settings};
}

bool shellInstalled() {
    bool found = false;
    fb2kx::guarded("[PlaybackControls] Failed to look for JL Shell", [&] {
        for (const auto& component : componentversion::enumerate()) {
            pfc::string8 file;
            component->get_file_name(file);
            const std::string_view path = fb2kx::view(file);
            const std::string_view name = path.substr(path.find_last_of("/\\") + 1);
            found = found || name.substr(0, name.find('.')) == "foo_jl_shell";
        }
    });
    return found;
}

JL_COMPONENT_END
