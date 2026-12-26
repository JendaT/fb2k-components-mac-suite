//
//  ComponentNamesTests.cpp
//  foo_jl_scrobble_mac
//
//  Saved layouts and other components know these.
//

#include "scrobble/ComponentNames.h"

#include <string>
#include <vector>

#include "common/tests/Check.h"
#include "scrobble/PreferencesPage.h"

using namespace jl::scrobble;

TEST(names) {
    CHECK_EQ(JL_COMPONENT_FILE, "foo_jl_scrobble");
    CHECK_EQ(JL_COMPONENT_TITLE, "Last.fm Scrobbler");
    CHECK_EQ(JL_LAYOUT_NAME, "lastfm_scrobbler");
    CHECK_EQ(JL_LAYOUT_PARAMETERS, "");
    CHECK_EQ(JL_PREFERENCES_PATH, "Tools > Last.fm Scrobbler");
    const std::vector<std::string> aliases = {JL_LAYOUT_ALIASES};
    CHECK(aliases == (std::vector<std::string>{"Last.fm Scrobbler", "lastfm-scrobbler", "foo_jl_scrobble", "jl_scrobble", "scrobbler"}));
    CHECK_EQ(preferencesPage().title, JL_COMPONENT_TITLE);
}

TEST(ids) {
    CHECK_EQ(kElementId.text(true), "9C3E5B2A-1D4F-6E8A-BCDE-23456789ABCD");
    CHECK_EQ(kPreferencesId.text(true), "7A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D");
}
