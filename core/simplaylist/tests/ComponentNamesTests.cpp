//
//  ComponentNamesTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for ComponentNames: saved layouts and other components know these. Run by Scripts/build.sh.
//

#include "simplaylist/ComponentNames.h"
#include "TestHarness.h"

#include <vector>

int main() {
    g_context = "names";
    CHECK(jl::simplaylist::componentGuidText() == "8FE5C4B4-619D-4D89-8567-1D96C32E2162", "the element's GUID");
    CHECK(std::string(JL_COMPONENT_FILE) == "foo_jl_simplaylist", "the file");
    CHECK(std::string(JL_LAYOUT_NAME) == "simplaylist", "the layout name");
    const std::vector<std::string> aliases = {JL_LAYOUT_ALIASES}, expected = {
        "SimPlaylist", "sim_playlist", "Simple Playlist", "foo_simplaylist", "foo_jl_simplaylist", "jl_simplaylist"};
    CHECK(aliases == expected, "and every other name a layout may have");
    TEST_MAIN_END();
}
