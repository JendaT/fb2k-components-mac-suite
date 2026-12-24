//
//  HeroSlotsTests.mm
//  foo_jl_album_art_mac
//
//  Core/HeroSlots.h: the stored key for each slot, and the track rule for each
//  (Classic always selection first; Hero on the page follows playback, D406).
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/HeroSlots.h"

using namespace albumart_hero;
using jl::album_art::kPageFollowsPlayback;
using jl::album_art::TrackSource;
using jl::album_art::ViewChoice;
using albumart_host::HostSlot;

namespace {

void testKeys() {
    TEST_CONTEXT("keys");
    CHECK_TRUE(viewKey(HostSlot::Classic) == "view.layout", "layout panels");
    CHECK_TRUE(viewKey(HostSlot::Page) == "view.shell.page", "page");
    CHECK_TRUE(viewKey(HostSlot::Sidebar) == "view.shell.sidebar", "sidebar");
    CHECK_TRUE(viewKey(HostSlot::Inspector) == "view.shell.inspector", "inspector");
    CHECK_TRUE(viewKey(HostSlot::Drawer) == "view.shell.drawer", "drawer");
    CHECK_TRUE(viewKey(HostSlot::Pane) == "view.shell.pane", "pane");
    CHECK_TRUE(viewKey(HostSlot::Top) == "view.shell.top", "top");
    CHECK_TRUE(viewKey(HostSlot::Bar) == "view.shell.bar", "bar");
    CHECK_TRUE(viewKey(HostSlot::Other) == "view.shell.shell", "an unknown slot");
}

void testTrackSource() {
    TEST_CONTEXT("track source");
    const HostSlot slots[] = {HostSlot::Classic, HostSlot::Bar,     HostSlot::Top,       HostSlot::Pane, HostSlot::Page,
                              HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer, HostSlot::Other};
    for (HostSlot slot : slots) {
        for (bool follows : {false, true}) {
            CHECK_TRUE(trackSourceFor(slot, ViewChoice::Classic, follows) == TrackSource::SelectionFirst,
                       "classic is always selection first");
            const bool expectPlaying = follows && slot == HostSlot::Page;
            CHECK_TRUE((trackSourceFor(slot, ViewChoice::Hero, follows) == TrackSource::PlayingFirst) == expectPlaying,
                       "hero follows playback only on the page, only when set");
        }
    }
    CHECK_TRUE(kPageFollowsPlayback, "D406: the Now Playing page follows playback");
    CHECK_TRUE(trackSourceFor(HostSlot::Page, ViewChoice::Hero) == TrackSource::PlayingFirst,
               "Hero on the page follows the playing track by default");
    CHECK_TRUE(trackSourceFor(HostSlot::Page, ViewChoice::Classic) == TrackSource::SelectionFirst,
               "Classic on the page keeps the selection first");
    CHECK_TRUE(trackSourceFor(HostSlot::Classic, ViewChoice::Hero) == TrackSource::SelectionFirst,
               "Hero in a layout panel keeps the selection first");
    CHECK_TRUE(trackSourceFor(HostSlot::Sidebar, ViewChoice::Hero) == TrackSource::SelectionFirst,
               "Hero in another shell slot keeps the selection first");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testKeys();
        testTrackSource();
    }
    return test_summary("HeroSlotsTests");
}
