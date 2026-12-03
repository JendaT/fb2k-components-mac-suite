#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "../../../../shared/version.h"

JL_COMPONENT_ABOUT(
    "Bandcamp",
    BANDCAMP_VERSION,
    "Streams your Bandcamp purchases in foobar2000 macOS.\n\n"
    "Matches them with your local library: local files play from disk, the rest stream."
);

VALIDATE_COMPONENT_FILENAME("foo_jl_bandcamp.component");
