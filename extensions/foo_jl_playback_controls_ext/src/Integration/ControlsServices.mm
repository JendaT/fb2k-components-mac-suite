//
//  ControlsServices.mm
//  foo_jl_playback_controls_ext
//
//  What core's SDK layer and the panels ask of the Mac.
//

#include "playback_controls/fb2k/ControlsHost.h"
#include "Services.h"

const jl::Services& jl::playback_controls::services() {
    // Background work still uses it while the app exits
    static const std::shared_ptr<Services>& made = *new std::shared_ptr<Services>([] {
        const std::shared_ptr<Services> services = makeServices({.logPrefix = "[PlaybackControls]"});
        services->settings->onFailedWrite([log = services->log](const std::string& key, std::string_view) {
            log->line("Setting not saved: " + key);
        });
        return services;
    }());
    return *made;
}
