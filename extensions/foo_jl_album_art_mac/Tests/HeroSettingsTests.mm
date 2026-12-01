//
//  HeroSettingsTests.mm
//  foo_jl_album_art_mac
//
//  The view and Slideshow rules (Core/HeroSettings.h): the view resolution
//  order (view=, Classic for type=, stored choice, Hero), which values count,
//  when the layout decides, the key for each slot, the track rule (Classic
//  always selection first; Hero on the page follows playback, D406), and the
//  Slideshow settings' parsing.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/HeroSettings.h"

#include <cstring>
#include <optional>
#include <string>

using namespace albumart_hero;
using albumart_host::HostSlot;

namespace {

using Opt = std::optional<std::string>;

void testResolve() {
    TEST_CONTEXT("resolve view");
    CHECK_TRUE(resolveView(std::nullopt, false, std::nullopt) == ViewChoice::Hero, "nothing chosen is hero");
    CHECK_TRUE(resolveView(std::nullopt, false, Opt("classic")) == ViewChoice::Classic, "stored classic");
    CHECK_TRUE(resolveView(std::nullopt, false, Opt("hero")) == ViewChoice::Hero, "stored hero");
    CHECK_TRUE(resolveView(Opt("classic"), false, Opt("hero")) == ViewChoice::Classic, "the parameter beats the store");
    CHECK_TRUE(resolveView(Opt("hero"), false, Opt("classic")) == ViewChoice::Hero,
               "the parameter beats the store (hero)");
    CHECK_TRUE(resolveView(Opt("CLASSIC"), false, std::nullopt) == ViewChoice::Classic, "parameter in any case");
    CHECK_TRUE(resolveView(Opt("Hero"), false, Opt("classic")) == ViewChoice::Hero, "mixed case");
    CHECK_TRUE(resolveView(Opt("big"), false, Opt("classic")) == ViewChoice::Classic,
               "an unknown parameter falls through");
    CHECK_TRUE(resolveView(Opt(""), false, Opt("classic")) == ViewChoice::Classic, "an empty parameter falls through");
    CHECK_TRUE(resolveView(Opt("big"), false, Opt("tiny")) == ViewChoice::Hero, "unknown both ways is hero");
    CHECK_TRUE(resolveView(std::nullopt, false, Opt("")) == ViewChoice::Hero, "an empty store is no choice");
    CHECK_TRUE(resolveView(std::nullopt, false, Opt("classic ")) == ViewChoice::Hero, "values match whole");
    CHECK_TRUE(resolveView(std::nullopt, false, Opt("heros")) == ViewChoice::Hero, "a longer word is no choice");
}

// D407: a panel with type= is set up for one type (a front + back pair), so it
// keeps Classic unless view= says otherwise, whatever the store holds.
void testTypeKeepsClassic() {
    TEST_CONTEXT("type= keeps classic");
    CHECK_TRUE(resolveView(std::nullopt, true, std::nullopt) == ViewChoice::Classic, "type= alone is classic");
    CHECK_TRUE(resolveView(std::nullopt, true, Opt("hero")) == ViewChoice::Classic, "type= beats a stored hero");
    CHECK_TRUE(resolveView(std::nullopt, true, Opt("classic")) == ViewChoice::Classic, "and a stored classic");
    CHECK_TRUE(resolveView(Opt("hero"), true, std::nullopt) == ViewChoice::Hero, "view=hero beats type=");
    CHECK_TRUE(resolveView(Opt("Hero"), true, Opt("classic")) == ViewChoice::Hero, "view=hero in any case");
    CHECK_TRUE(resolveView(Opt("classic"), true, Opt("hero")) == ViewChoice::Classic, "view=classic with type=");
    CHECK_TRUE(resolveView(Opt("wide"), true, Opt("hero")) == ViewChoice::Classic,
               "an unknown view= falls through to type=");
}

void testParamDecides() {
    TEST_CONTEXT("parameter decides");
    CHECK_TRUE(viewParamDecides(Opt("hero"), false), "hero decides");
    CHECK_TRUE(viewParamDecides(Opt("Classic"), false), "classic decides");
    CHECK_FALSE(viewParamDecides(std::nullopt, false), "absent doesn't");
    CHECK_FALSE(viewParamDecides(Opt("wide"), false), "unknown doesn't");
    CHECK_TRUE(viewParamDecides(std::nullopt, true), "type= decides, as view= does");
    CHECK_TRUE(viewParamDecides(Opt("wide"), true), "type= with an unknown view=");
    CHECK_TRUE(viewParamDecides(Opt("hero"), true), "type= with view=hero");
    CHECK_TRUE(std::strcmp(viewStoredName(ViewChoice::Hero), "hero") == 0, "stored name hero");
    CHECK_TRUE(std::strcmp(viewStoredName(ViewChoice::Classic), "classic") == 0, "stored name classic");
    CHECK_TRUE(parseView(std::string(viewStoredName(ViewChoice::Classic))) == ViewChoice::Classic, "round trip");
}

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

void testSlideshow() {
    TEST_CONTEXT("slideshow");
    CHECK_TRUE(slideshowOn(std::nullopt), "absent is on");
    CHECK_FALSE(slideshowOn(0LL), "0 is off");
    CHECK_TRUE(slideshowOn(1LL), "1 is on");
    CHECK_TRUE(slideshowOn(-5LL), "anything else is on");
    CHECK_EQ(slideshowSeconds(std::nullopt), 10, "absent is 10");
    CHECK_EQ(slideshowSeconds(5LL), 5, "5");
    CHECK_EQ(slideshowSeconds(10LL), 10, "10");
    CHECK_EQ(slideshowSeconds(20LL), 20, "20");
    CHECK_EQ(slideshowSeconds(30LL), 30, "30");
    CHECK_EQ(slideshowSeconds(15LL), 10, "15 is not a choice");
    CHECK_EQ(slideshowSeconds(0LL), 10, "0 is not a choice");
    CHECK_EQ(slideshowSeconds(-10LL), 10, "negative is not a choice");
    CHECK_EQ(slideshowSeconds(3000000000LL), 10, "huge is not a choice");
    CHECK_TRUE(std::strcmp(kSlideshowKey, "hero.slideshow") == 0, "slideshow key");
    CHECK_TRUE(std::strcmp(kSlideshowSecondsKey, "hero.slideshow_seconds") == 0, "interval key");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testResolve();
        testTypeKeepsClassic();
        testParamDecides();
        testKeys();
        testTrackSource();
        testSlideshow();
    }
    return test_summary("HeroSettingsTests");
}
