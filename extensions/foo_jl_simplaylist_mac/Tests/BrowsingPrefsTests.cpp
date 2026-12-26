//
//  BrowsingPrefsTests.cpp
//  foo_simplaylist_mac
//
//  Browsing's switch as SimPlaylist reads it (core/simplaylist/BrowsingPrefs.h, D250, p9-design P9-1, P9-D2): with Browsing not
//  offered (core/simplaylist/BrowsingOffered.h, checked false here, so flipping it is a conscious test edit) the router reads a probe's
//  value when there is one and 0 otherwise, and the stored value is never read; offered, the stored value. The switch's
//  key is jl.browsing.enabled (N16). Then what Preferences' Browsing box did (p7-design W14, 3.12, D210), kept for when
//  Browsing comes back: the checkbox reflects the key as the router reads it (checked at 1 only, absent reading as 0), a
//  click writes 1 or 0 and nothing else, a round trip through the box keeps the mode, and the box's texts and its two
//  layout lines are 3.12's, its Welcome Sheet button's p8-design 4.6's. Pure C++, compiled standalone;
//  run by Scripts/build.sh.
//

#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/FileInfoModel.h"
#include "../src/Core/CoreNames.h"
#include "../../../shared/JLPlayRouterCore.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstring>
#include <optional>
#include <string>

using namespace simplaylist;

namespace {

// What the router makes of a stored value (jl_router::Router::browsingOn): on at 1 only.
bool routerOn(int64_t mode) {
    return mode == 1;
}

}  // namespace

int main() {
    g_context = "Browsing is offered again (U2-2, design 4.2)";
    CHECK(kBrowsingOffered, "kBrowsingOffered is true: unified search brings Browsing back (2.0 hid it, D250)");

    g_context = "the switch as the router reads it (P9-D2)";
    {
        int calls = 0;
        int64_t storedValue = 1;
        const auto stored = [&]() -> int64_t {
            calls++;
            return storedValue;
        };
        // Not offered: a probe's value, else 0, and the store is never read.
        CHECK_EQ(effectiveBrowsingMode(std::nullopt, false, stored), 0, "no probe value, stored 1: 0");
        CHECK_EQ(calls, 0, "and stored wasn't called");
        storedValue = 0;  // what a missing key reads as through the shared read's default
        CHECK_EQ(effectiveBrowsingMode(std::nullopt, false, stored), 0, "no probe value, stored absent: 0");
        storedValue = 1;
        CHECK_EQ(effectiveBrowsingMode(std::optional<int64_t>(1), false, stored), 1, "probe value 1: 1");
        CHECK_EQ(effectiveBrowsingMode(std::optional<int64_t>(0), false, stored), 0, "probe value 0: 0");
        CHECK_EQ(effectiveBrowsingMode(std::optional<int64_t>(7), false, stored), 7, "probe value 7: 7");
        CHECK(!routerOn(effectiveBrowsingMode(std::optional<int64_t>(7), false, stored)), "which the router reads as off");
        CHECK_EQ(calls, 0, "stored is never called while Browsing isn't offered");
        // Offered: the stored value when there is no probe value.
        CHECK_EQ(effectiveBrowsingMode(std::nullopt, true, stored), 1, "offered, no probe value, stored 1: 1");
        CHECK_EQ(calls, 1, "the one read of the store");
        CHECK_EQ(effectiveBrowsingMode(std::optional<int64_t>(0), true, stored), 0, "offered, probe value 0: 0");
        CHECK_EQ(calls, 1, "a probe value still wins, with no read");
        CHECK(routerOn(effectiveBrowsingMode(std::nullopt, kBrowsingOffered, stored)),
              "this build: a stored 1 turns Browsing on");
        storedValue = 0;
        CHECK(!routerOn(effectiveBrowsingMode(std::nullopt, kBrowsingOffered, stored)),
              "and a stored 0, or none, leaves it off");
    }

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
    CHECK(std::strcmp(jl_router::kModeKey, "jl.browsing.enabled") == 0, "the suite key, renamed in P9-1 (N16, D276)");

    g_context = "texts (3.12)";
    CHECK(std::string(kBrowsingSearchCardTitle) == "Browsing and Search", "the card (S20)");
    CHECK(std::string(kBrowsingCheckboxTitle) ==
              "Play from the Browser in a Now Playing playlist (your playlists stay untouched)",
          "the checkbox");
    CHECK(std::string(kBrowsingNote) ==
              "Adds two playlists, Browser and Now Playing, the first time they're needed. \xE2\x8C\x98Z in Now Playing "
              "brings back what a Play replaced. Turning this off leaves them as ordinary playlists; turning it on again "
              "uses the same two and replaces what is in them. Other JL components follow this setting once they "
              "support it.",
          "the note, with the command key sign");
    CHECK(std::string(kCopyBrowserLineTitle) == "Copy Browser Panel Line", "the first button");
    CHECK(std::string(kCopyNowPlayingLineTitle) == "Copy Now Playing Panel Line", "the second button");
    CHECK(std::string(kCopySearchLineTitle) == "Copy Search Panel Line", "the search element's button (U2-2)");
    CHECK(std::string(kCopyFileInfoLineTitle) == "Copy File Info Panel Line", "the File Info element's button (B.5)");
    CHECK(std::string(kPanelLinesHelp).find("File Info panel: the selected track's tags, technical details and file "
                                            "location, or the playing track's when nothing is selected.") != std::string::npos,
          "the (?) says what the File Info panel is");
    CHECK(std::string(kWelcomeSheetButtonTitle) == "Welcome Sheet\xE2\x80\xA6", "the welcome sheet's, with an ellipsis (Z7)");
    CHECK(std::string(kSearchEngineHeading) == "Search engine", "the engine's heading");
    CHECK(sizeof(kSearchEngineItems) / sizeof(kSearchEngineItems[0]) == 2, "two engines");
    CHECK(std::string(kTurnOnBrowsingTitle) == "Turn On Browsing" && std::string(kNotNowTitle) == "Not Now",
          "the prompt's two buttons, design 3.2");
    CHECK(std::string(kSearchBrowsingPrompt).find("Your own playlists stay untouched.") != std::string::npos,
          "the prompt says the user's playlists stay untouched");
    CHECK(std::string(kSearchEngineItems[0]) == "foobar2000" && std::string(kSearchEngineItems[1]) == "SimPlaylist (fast)",
          "in the key's order: 0 foobar2000's index, 1 the own one (S30)");

    CHECK(std::string(kSearchModeHeading) == "Search results", "the mode's heading (S43)");
    CHECK(sizeof(kSearchModeItems) / sizeof(kSearchModeItems[0]) == 2 &&
              std::string(kSearchModeItems[0]) == "Preview while typing" &&
              std::string(kSearchModeItems[1]) == "Fill the Browser as you type",
          "its two choices in the key's order, here and in the strip's menu");
    CHECK(std::string(kSearchModeHint) ==
              "Fill needs Browsing, a Browser panel and a local source; Return always shows.",
          "its hint");
    CHECK(std::string(kSplitLocalHint) ==
              "Local lists two sources: tracks in your Media Library, and tracks only your playlists hold.",
          "the split's hint");

    g_context = "the engine pop-up reflects the key as Local reads it";
    CHECK_EQ(searchEngineItem(0), 0, "0: foobar2000");
    CHECK_EQ(searchEngineItem(1), 1, "1: SimPlaylist's own");
    for (int64_t other : {int64_t(-1), int64_t(2), int64_t(7), INT64_MAX, INT64_MIN}) {
        CHECK_EQ(searchEngineItem(other), 0, "any other value: foobar2000, as Local uses the core for it");
    }

    g_context = "the layout lines";
    CHECK(roleLayoutLine(PanelRole::Browser) == "simplaylist jl_bind=role:browser", "Browser");
    CHECK(roleLayoutLine(PanelRole::NowPlaying) == "simplaylist jl_bind=role:nowplaying", "Now Playing");
    CHECK(searchLayoutLine() == "jl_search", "the search element, by its name alone");
    CHECK(fileInfoLayoutLine() == "jl_fileinfo", "the File Info element, by its name alone");
    CHECK(fileInfoLayoutLine() == simplaylist::fileinfo::kLayoutLine &&
              simplaylist::fileinfo::fileInfoElementMatches(fileInfoLayoutLine().c_str()),
          "the line the element answers to");

    TEST_MAIN_END();
}
