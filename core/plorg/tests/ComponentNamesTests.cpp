//
//  ComponentNamesTests.cpp
//  foo_plorg
//
//  Saved layouts and other components know these.
//

#include "common/tests/Check.h"
#include "plorg/ComponentNames.h"

#include <string>
#include <vector>

using namespace jl::plorg;

TEST(names) {
    CHECK_EQ(JL_COMPONENT_FILE, "foo_jl_plorg");
    CHECK_EQ(JL_LAYOUT_NAME, "plorg");
    CHECK_EQ(JL_LAYOUT_PARAMETERS, "");
    CHECK_EQ(JL_PLORG_NAME, "Playlist Organizer");
    const std::vector<std::string> aliases = {JL_LAYOUT_ALIASES};
    CHECK(aliases == (std::vector<std::string>{"Playlist Organizer", "playlist_organizer", "playlist-organizer", "foo_plorg", "foo_jl_plorg", "jl_plorg"}));
}

TEST(ids) {
    CHECK_EQ(kElementId.text(true), "A1B2C3D4-E5F6-7890-ABCD-EF1234567890");
    CHECK_EQ(kPreferencesId.text(true), "B2C3D4E5-F678-9012-BCDE-F12345678901");
}
