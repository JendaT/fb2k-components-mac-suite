//
//  BrowsingPrefsTests.cpp
//  foo_simplaylist_mac
//
//  Preferences' Browsing box (Core/BrowsingPrefs.h, p7-design W14, 3.12, D210): the checkbox reflects jl.browsing.mode as
//  the router reads it (checked at 1 only, absent reading as 0), a click writes 1 or 0 and nothing else, a round trip
//  through the box keeps the mode, and the box's texts and its two layout lines are 3.12's, its Welcome Sheet button's
//  p8-design 4.6's. Pure C++, compiled standalone;
//  run by Scripts/build.sh.
//

#include "../src/Core/BrowsingPrefs.h"
#include "../../../shared/JLPlayRouterCore.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstring>
#include <string>

using namespace simplaylist;

namespace {

// What the router makes of a stored value (jl_router::Router::browsingOn): on at 1 only.
bool routerOn(int64_t mode) {
    return mode == 1;
}

}  // namespace

int main() {
    g_context = "the box reflects the key";
    // Absent reads as the default the box passes, 0.
    CHECK(!browsingBoxChecked(0), "0 (or absent): unchecked");
    CHECK(browsingBoxChecked(1), "1: checked");
    for (int64_t other : {int64_t(-1), int64_t(2), int64_t(7), INT64_MAX, INT64_MIN}) {
        CHECK(!browsingBoxChecked(other), "any other value: unchecked, as the router reads it off");
    }
    for (int64_t mode = -3; mode <= 3; mode++) {
        CHECK(browsingBoxChecked(mode) == routerOn(mode), "the box says what the router does");
    }

    g_context = "a click writes 0 or 1";
    CHECK_EQ(browsingModeOfBox(true), 1, "checked: 1");
    CHECK_EQ(browsingModeOfBox(false), 0, "unchecked: 0");
    for (bool checked : {false, true}) {
        CHECK(browsingBoxChecked(browsingModeOfBox(checked)) == checked, "what it writes reads back as the box");
        CHECK(routerOn(browsingModeOfBox(checked)) == checked, "and the router does what the box says");
    }
    // A stray value the box shows unchecked; a click on it turns it on with 1, a second click off with 0.
    const int64_t stray = 2;
    const bool shown = browsingBoxChecked(stray);
    CHECK(!shown, "a stray value shows unchecked");
    const int64_t first = browsingModeOfBox(!shown);
    CHECK_EQ(first, 1, "the first click writes 1");
    CHECK_EQ(browsingModeOfBox(!browsingBoxChecked(first)), 0, "the next writes 0");

    g_context = "the key";
    CHECK(std::strcmp(jl_router::kModeKey, "jl.browsing.mode") == 0, "the suite key D210 names");

    g_context = "texts (3.12)";
    CHECK(std::string(kBrowsingBoxTitle) == "Browsing", "the box");
    CHECK(std::string(kBrowsingCheckboxTitle) ==
              "Play from the Browser in a Now Playing playlist (your playlists stay untouched)",
          "the checkbox");
    CHECK(std::string(kBrowsingNote) ==
              "Adds two playlists, Browser and Now Playing, the first time they're needed. \xE2\x8C\x98Z in Now Playing "
              "brings back what a Play replaced. Turning this off leaves them as ordinary playlists. Other JL components "
              "follow this setting once they support it.",
          "the note, with the command key sign");
    CHECK(std::string(kCopyBrowserLineTitle) == "Copy Browser Panel Line", "the first button");
    CHECK(std::string(kCopyNowPlayingLineTitle) == "Copy Now Playing Panel Line", "the second button");
    CHECK(std::string(kWelcomeSheetButtonTitle) == "Welcome Sheet\xE2\x80\xA6", "the third button, with an ellipsis (Z7)");

    g_context = "the layout lines";
    CHECK(roleLayoutLine(PanelRole::Browser) == "simplaylist jl_bind=role:browser", "Browser");
    CHECK(roleLayoutLine(PanelRole::NowPlaying) == "simplaylist jl_bind=role:nowplaying", "Now Playing");

    TEST_MAIN_END();
}
