#include <SDK/foobar2000.h>
#include "playback_controls/ControlsSettings.h"
#include "playback_controls/fb2k/ControlsHost.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
class PlaybackControlsInitQuit : public initquit {
public:
    void on_init() override {
        Log& log = *services().log;
        log.line("Initializing...");
        const ControlsSettings settings(services().settings);
        log.line("Top format: " + settings.topRowFormat());
        log.line("Bottom format: " + settings.bottomRowFormat());
        log.line("Initialized successfully");
    }
    void on_quit() override {
        services().log->line("Shutting down...");
        volumeMemory().save();
    }
};

FB2K_SERVICE_FACTORY(PlaybackControlsInitQuit);
}

JL_COMPONENT_END
