#pragma once

//
// Names this component is known by: the About text, the layout element's
// match_name and the preferences info popover all read them from here.
// Also the preferences page's GUID, for whatever opens that page.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/version.h"

#define JL_COMPONENT_FILE "foo_jl_cloud_streamer"
#define JL_COMPONENT_VERSION CLOUD_STREAMER_VERSION
#define JL_LAYOUT_NAME "cloud_browser"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Cloud Browser", "CloudBrowser", "Cloud browser", \
    "cloud browser", "foo_jl_cloud_browser", "jl_cloud_browser"
#define JL_LAYOUT_PARAMETERS ""
#define JL_PREFERENCES_PATH "Tools > Cloud Streamer"

#include "../../../../shared/component_info.h"

// Never change it: foobar2000 knows the page by it.
// {C4D5E6F7-8A9B-0C1D-2E3F-4A5B6C7D8E9F}
inline constexpr GUID guid_cloud_streamer_preferences =
    { 0xc4d5e6f7, 0x8a9b, 0x0c1d, { 0x2e, 0x3f, 0x4a, 0x5b, 0x6c, 0x7d, 0x8e, 0x9f } };
