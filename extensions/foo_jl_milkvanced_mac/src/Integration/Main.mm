#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "../../../../shared/version.h"
#import "../UI/MVVisualizerView.h"

#include <projectM-4/core.h>
#include <projectM-4/memory.h>

JL_COMPONENT_ABOUT(
    "MilkVanced",
    MILKVANCED_VERSION,
    "MilkDrop visualizer for foobar2000 macOS\n\n"
    "Renders MilkDrop presets with libprojectM (LGPL 2.1, bundled).\n"
    "Early work in progress."
);

VALIDATE_COMPONENT_FILENAME("foo_jl_milkvanced.component");

namespace {
    class milkvanced_init : public initquit {
    public:
        void on_init() override {
            char* version = projectm_get_version_string();
            FB2K_console_formatter() << "[MilkVanced] projectM " << (version ? version : "?");
            projectm_free_string(version);
        }

        // Before services die: stop display links, destroy projectM, release the visualisation streams.
        void on_quit() override { MVVisualizerShutdownAll(); }
    };

    FB2K_SERVICE_FACTORY(milkvanced_init);
}
