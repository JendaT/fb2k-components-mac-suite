//
//  HeroSettingsTests.cpp
//
//  The view and Slideshow rules (album_art/HeroSettings.h): the view resolution
//  order (view=, Classic for type=, stored choice, Hero), which values count,
//  when the layout decides, the keys, the track rule (Classic
//  always selection first; Hero on the page follows playback, D406), and the
//  Slideshow settings' parsing.
//

#include "album_art/HeroSettings.h"
#include "common/tests/Check.h"

#include <cstring>
#include <optional>
#include <string>

using namespace jl::album_art;
using jl::HostSlot;

namespace {

using Opt = std::optional<std::string>;

TEST(resolve) {
    CHECK(resolveView(std::nullopt, false, std::nullopt) == ViewChoice::Hero);  // nothing chosen is hero
    CHECK(resolveView(std::nullopt, false, Opt("classic")) == ViewChoice::Classic);  // stored classic
    CHECK(resolveView(std::nullopt, false, Opt("hero")) == ViewChoice::Hero);  // stored hero
    CHECK(resolveView(Opt("classic"), false, Opt("hero")) == ViewChoice::Classic);  // the parameter beats the store
    CHECK(resolveView(Opt("hero"), false, Opt("classic")) == ViewChoice::Hero);  // the parameter beats the store (hero)
    CHECK(resolveView(Opt("CLASSIC"), false, std::nullopt) == ViewChoice::Classic);  // parameter in any case
    CHECK(resolveView(Opt("Hero"), false, Opt("classic")) == ViewChoice::Hero);  // mixed case
    CHECK(resolveView(Opt("big"), false, Opt("classic")) == ViewChoice::Classic);  // an unknown parameter falls through
    CHECK(resolveView(Opt(""), false, Opt("classic")) == ViewChoice::Classic);  // an empty parameter falls through
    CHECK(resolveView(Opt("big"), false, Opt("tiny")) == ViewChoice::Hero);  // unknown both ways is hero
    CHECK(resolveView(std::nullopt, false, Opt("")) == ViewChoice::Hero);  // an empty store is no choice
    CHECK(resolveView(std::nullopt, false, Opt("classic ")) == ViewChoice::Hero);  // values match whole
    CHECK(resolveView(std::nullopt, false, Opt("heros")) == ViewChoice::Hero);  // a longer word is no choice
}

// D407: a panel with type= is set up for one type (a front + back pair), so it
// keeps Classic unless view= says otherwise, whatever the store holds.
TEST(typeKeepsClassic) {
    CHECK(resolveView(std::nullopt, true, std::nullopt) == ViewChoice::Classic);  // type= alone is classic
    CHECK(resolveView(std::nullopt, true, Opt("hero")) == ViewChoice::Classic);  // type= beats a stored hero
    CHECK(resolveView(std::nullopt, true, Opt("classic")) == ViewChoice::Classic);  // and a stored classic
    CHECK(resolveView(Opt("hero"), true, std::nullopt) == ViewChoice::Hero);  // view=hero beats type=
    CHECK(resolveView(Opt("Hero"), true, Opt("classic")) == ViewChoice::Hero);  // view=hero in any case
    CHECK(resolveView(Opt("classic"), true, Opt("hero")) == ViewChoice::Classic);  // view=classic with type=
    // an unknown view= falls through to type=
    CHECK(resolveView(Opt("wide"), true, Opt("hero")) == ViewChoice::Classic);
}

TEST(paramDecides) {
    CHECK(viewParamDecides(Opt("hero"), false));  // hero decides
    CHECK(viewParamDecides(Opt("Classic"), false));  // classic decides
    CHECK(!viewParamDecides(std::nullopt, false));  // absent doesn't
    CHECK(!viewParamDecides(Opt("wide"), false));  // unknown doesn't
    CHECK(viewParamDecides(std::nullopt, true));  // type= decides, as view= does
    CHECK(viewParamDecides(Opt("wide"), true));  // type= with an unknown view=
    CHECK(viewParamDecides(Opt("hero"), true));  // type= with view=hero
    CHECK(std::strcmp(viewStoredName(ViewChoice::Hero), "hero") == 0);  // stored name hero
    CHECK(std::strcmp(viewStoredName(ViewChoice::Classic), "classic") == 0);  // stored name classic
    CHECK(parseView(std::string(viewStoredName(ViewChoice::Classic))) == ViewChoice::Classic);  // round trip
}

TEST(keys) {
    CHECK(viewKey(HostSlot::Classic) == "view.layout");  // layout panels
    CHECK(viewKey(HostSlot::Page) == "view.shell.page");  // the slot's name in JL Shell
    CHECK(viewKey(HostSlot::Other) == "view.shell.shell");  // an unknown slot
}

TEST(trackSource) {
    for (HostSlot slot : {HostSlot::Classic, HostSlot::Page}) {
        for (bool follows : {false, true}) {
            // classic is always selection first
            CHECK(trackSourceFor(slot, ViewChoice::Classic, follows) == TrackSource::SelectionFirst);
            // hero follows playback only on the page, only when set
            CHECK((trackSourceFor(slot, ViewChoice::Hero, follows) == TrackSource::PlayingFirst) == (slot == HostSlot::Page && follows));
        }
    }
    CHECK(kPageFollowsPlayback);  // D406: the Now Playing page follows playback
    CHECK(trackSourceFor(HostSlot::Page, ViewChoice::Hero) == TrackSource::PlayingFirst);  // which is the default
}

TEST(track) {
    using Track = std::optional<int>;
    const auto show = [](TrackSource source, Track playing, Track selected) {
        std::string asked;
        const Track got = trackFor(source, [&] { asked += 'p'; return playing; }, [&] { asked += 's'; return selected; });
        return asked + ":" + (got ? std::to_string(*got) : "none");
    };
    CHECK_EQ(show(TrackSource::SelectionFirst, 1, 2), "s:2");
    CHECK_EQ(show(TrackSource::SelectionFirst, 1, {}), "sp:1");
    CHECK_EQ(show(TrackSource::PlayingFirst, 1, 2), "p:1");
    CHECK_EQ(show(TrackSource::PlayingFirst, {}, 2), "ps:2");
    CHECK_EQ(show(TrackSource::PlayingFirst, {}, {}), "ps:none");
}

TEST(slideshow) {
    CHECK(slideshowOn(std::nullopt));  // absent is on
    CHECK(!slideshowOn(0LL));  // 0 is off
    CHECK(slideshowOn(1LL));  // 1 is on
    CHECK(slideshowOn(-5LL));  // anything else is on
    CHECK_EQ(slideshowSeconds(std::nullopt), 10);  // absent is 10
    CHECK_EQ(slideshowSeconds(5LL), 5);  // 5
    CHECK_EQ(slideshowSeconds(10LL), 10);  // 10
    CHECK_EQ(slideshowSeconds(20LL), 20);  // 20
    CHECK_EQ(slideshowSeconds(30LL), 30);  // 30
    CHECK_EQ(slideshowSeconds(15LL), 10);  // 15 is not a choice
    CHECK_EQ(slideshowSeconds(0LL), 10);  // 0 is not a choice
    CHECK_EQ(slideshowSeconds(-10LL), 10);  // negative is not a choice
    CHECK_EQ(slideshowSeconds(3000000000LL), 10);  // huge is not a choice
    CHECK(std::strcmp(kSlideshowKey, "hero.slideshow") == 0);  // slideshow key
    CHECK(std::strcmp(kSlideshowSecondsKey, "hero.slideshow_seconds") == 0);  // interval key
}

}  // namespace
