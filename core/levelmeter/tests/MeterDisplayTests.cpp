//
//  MeterDisplayTests.cpp
//  core/levelmeter
//

#include "levelmeter/MeterDisplay.h"
#include "levelmeter/tests/RecordingStore.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::levelmeter;

namespace {
constexpr Layers kAll{ true, true, true }, kLive{ false, true, false };
}

TEST(only_a_change_of_mono_and_stereo_concerns_the_still_layers) {
    MeterDisplay d;
    Snapshot s;
    CHECK(d.show(s) == kLive);                       // stereo from the start
    s.channels = 1;
    CHECK(d.show(s) == kAll);
    s.ch[0].peakDb = -3;
    CHECK(d.show(s) == kLive);
    CHECK_EQ(d.snapshot().ch[0].peakDb, -3.0f);
    s.channels = 2;
    CHECK(d.show(s) == kAll);
    CHECK(d.show(s) == kLive);
}

TEST(settings_concern_every_layer) {
    RecordingStore store;
    MeterDisplay d;
    CHECK(d.load(store, true) == kAll);
    CHECK_EQ(d.settings().palette.background, 0xFF0A0A0Au);
    CHECK(d.load(store, false) == kAll);
    CHECK_EQ(d.settings().palette.background, 0xFFF4F4F4u);
    CHECK(!d.settings().palette.dark);
    store.values["foo_jl_levelmeter.style"] = 1;
    CHECK_EQ(d.settings().style, MeterStyle::Digital);
    d.load(store, false);
    CHECK_EQ(d.settings().style, MeterStyle::Analog);
}

TEST(the_colour_set_is_pinned_or_the_hosts) {
    RecordingStore store;
    CHECK(!pinnedDark(store));
    const auto with = [&](std::int64_t v) { store.values["foo_jl_levelmeter.color_mode"] = v; return pinnedDark(store); };
    CHECK(!with(0));
    CHECK(with(1) == std::optional(false));
    CHECK(with(2) == std::optional(true));
    CHECK(with(7) == std::optional(true));           // outside the range: the nearest
    CHECK(!with(-3));
}

TEST(glass) {
    RecordingStore store;
    CHECK(!hasGlass(store));
    store.values["foo_jl_levelmeter.glass_background"] = 5;
    CHECK(hasGlass(store));
}

TEST(the_context_menu) {
    RecordingStore store;
    const auto text = [&] {
        std::string s;
        for (const MenuItem &i : contextMenu(store)) {
            s += i.kind == MenuItem::Kind::Separator ? "-" : (i.checked ? "*" : "") + i.title + "=" + std::to_string(i.id);
            s += "|";
            CHECK(i.enabled);
        }
        return s;
    };
    CHECK_EQ(text(), "Reset Peaks=1|Reset Loudness=2|-|*Digital=3|Analog VU=4|-|Preferences...=5|");
    store.values["foo_jl_levelmeter.style"] = 1;
    CHECK_EQ(text(), "Reset Peaks=1|Reset Loudness=2|-|Digital=3|*Analog VU=4|-|Preferences...=5|");
    store.values["foo_jl_levelmeter.style"] = 9;
    CHECK_EQ(text(), "Reset Peaks=1|Reset Loudness=2|-|Digital=3|*Analog VU=4|-|Preferences...=5|");
    store.values["foo_jl_levelmeter.style"] = -1;
    CHECK_EQ(text(), "Reset Peaks=1|Reset Loudness=2|-|*Digital=3|Analog VU=4|-|Preferences...=5|");
}

TEST(what_the_menu_commands_do) {
    // The style each command leaves in the store; -1: it writes nothing.
    const auto check = [](int id, HitArea area, int style) {
        RecordingStore store;
        CHECK(resetBy((MenuCommand)id) == area);
        CHECK_EQ(chooseStyle(store, (MenuCommand)id), style >= 0);
        CHECK_EQ(store.values.size(), style >= 0 ? 1u : 0u);
        CHECK_EQ(store.getInt("foo_jl_levelmeter.style", -1), style);
    };
    check(1, HitArea::Peaks, -1);
    check(2, HitArea::Loudness, -1);
    check(3, HitArea::None, 0);
    check(4, HitArea::None, 1);
    check(5, HitArea::None, -1);
    check(0, HitArea::None, -1);                     // no command
    check(6, HitArea::None, -1);
}
