#include "common/tests/Check.h"
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/BuiltIns.h"
#include <algorithm>
#include <cmath>
#include <map>
#include <random>

using namespace jl;
using namespace jl::playback_controls;

namespace {
using enum ItemType;

Solved solved(const Arrangement& a, Size view, double time = 64, double scale = 1) {
    return solve(a, [time](const Item& i) { return measureOf(i, {time, 14}); }, view, scale);
}

// Row by row, zone by zone. Ids from 1 on in the order of the arrangement.
struct Build {
    std::vector<Item> lead, trail;
    std::vector<std::array<std::vector<Item>, 3>> rows;
    double spacing = 6, rowGap = 4;
    bool margins = false;
    Arrangement make() const {
        Arrangement a;
        a.lead = lead;
        a.trail = trail;
        a.spacing = spacing;
        a.rowGap = rowGap;
        a.margins = margins;
        for (const auto& zones : rows) a.rows.push_back({.zones = zones});
        ItemId id = 0;
        const auto number = [&](const auto& self, std::vector<Item>& items) -> void {
            for (Item& i : items) {
                i.id = ++id;
                self(self, i.children);
            }
        };
        number(number, a.lead);
        for (Row& row : a.rows) for (auto& zone : row.zones) number(number, zone);
        number(number, a.trail);
        return a;
    }
};
Item sized(ItemType type, ItemSize size) { Item i(type); i.size = size; return i; }
Item kept(ItemType type, Keep keep) { Item i(type); i.keep = keep; return i; }
Item wide(ItemType type, double width) { Item i(type); i.width = width; return i; }
Item flexible() { Item i(Space); i.flexible = true; return i; }
Item group(std::vector<Item> items, bool background = false) { Item i(Group); i.children = std::move(items); i.background = background; return i; }

const Placed* find(const Solved& s, ItemId id) {
    for (const Placed& p : s.items) if (p.id == id) return &p;
    return nullptr;
}
Rect at(const Solved& s, ItemId id) { const Placed* p = find(s, id); return p ? p->frame : Rect{-999, -999, 0, 0}; }
std::string text(const std::vector<ItemId>& ids) {
    std::string s;
    for (const ItemId id : ids) s += (s.empty() ? "" : " ") + std::to_string(id);
    return s;
}
std::string shown(const Solved& s) {
    std::vector<ItemId> ids;
    for (const Placed& p : s.items) ids.push_back(p.id);
    return text(ids);
}
bool whole(const Solved& s) { return s.overflow.empty() && s.hidden.empty() && !s.overflowButton; }

// Of the player bar: 1 title, 2 Previous, 3 Stop, 4 Play, 5 Next, 6 space, 7 time, 8 volume.
const Arrangement& bar() { return *builtIn(kPlayerBarId); }
// With more medium buttons between Next and the time.
Arrangement barWith(int more) {
    Arrangement a = bar();
    auto& left = a.rows[1].zones[0];
    for (int i = 0; i < more; i++) {
        Item button(Random);
        button.id = static_cast<ItemId>(100 + i);
        left.insert(left.begin() + 4 + i, button);
    }
    return a;
}
}

// As the view of 0.2.0 placed them: halves of a pixel go up. PlayerBarFramesTests in the component compares with what was
// recorded from it.
namespace {
struct BarFrames { Rect title, previous, stop, play, next, time, volume; };
BarFrames barFrames(Size view, double time, double scale) {
    const auto whole = [scale](double v) { return scale > 0 ? std::floor(v * scale + 0.5) / scale : v; };
    const auto frame = [&](double x, double y, double w, double h) {
        const double left = whole(x), bottom = whole(y);
        return Rect{left, bottom, whole(x + w) - left, whole(y + h) - bottom};
    };
    const double bottom = (view.h - 52) / 2, middle = bottom + 16;
    const auto item = [&](double x, double w, double h) { return frame(x, middle - h / 2, w, h); };
    return {frame(0, bottom + 36, view.w, 16), item(0, 28, 28), item(34, 28, 28), item(68, 32, 32), item(106, 28, 28),
            item(146, std::min(time, view.w - 238), 14), item(view.w - 80, 80, 24)};
}
}

TEST(thePlayerBarAsItWas) {
    for (const double scale : {1.0, 2.0}) {
        for (const double time : {0.0, 25.0, 64.0, 2000.0}) {
            for (const double h : {52.0, 59.0, 60.0, 63.0, 120.0}) {
                for (int w = 238; w <= 1000; w++) {
                    const Size view{static_cast<double>(w), h};
                    const Solved s = solved(bar(), view, time, scale);
                    const BarFrames f = barFrames(view, time, scale);
                    CHECK(at(s, 1) == f.title);
                    CHECK(at(s, 2) == f.previous);
                    CHECK(at(s, 3) == f.stop);
                    CHECK(at(s, 4) == f.play);
                    CHECK(at(s, 5) == f.next);
                    CHECK(at(s, 8) == f.volume);
                    CHECK(!s.overflowButton && s.overflow.empty());
                    // A scrap of the time is hidden.
                    if (f.time.w < std::min(30.0, time)) CHECK_EQ(text(s.hidden), "7");
                    else CHECK(at(s, 7) == f.time && s.hidden.empty());
                }
            }
        }
    }
}

TEST(aBarThatIsNotOnAScreen) {
    CHECK_EQ(at(solved(bar(), {320.3, 60}, 64, 0), 8).right(), 320.3);
    CHECK_EQ(at(solved(bar(), {320.3, 60}, 64, 2), 8).right(), 320.5);
}

TEST(theClassicViewAsItWas) {
    const Arrangement& a = *builtIn(kClassicId);
    for (int w = 348; w <= 1000; w++) {
        const Solved s = solved(a, {static_cast<double>(w), 50});
        CHECK(whole(s));
        const double x[] = {8, 40, 72, 104, 136, 240};
        for (ItemId id = 1; id <= 6; id++) {
            CHECK_EQ(at(s, id).x, x[id - 1]);
            CHECK_EQ(at(s, id).w, id <= 4 ? 28 : id == 5 ? 100 : w - 248);
        }
        CHECK_EQ(at(s, 1).y, 11.0);
        CHECK_EQ(at(s, 5).y, 13.0);
    }
    CHECK(whole(solved(a, {288, 50})));                        // the text at 40
    const Solved compact = solved(*builtIn(kCompactId), {400, 32});
    CHECK(at(compact, 4) == (Rect{104, 4, 60, 24}));
    CHECK(at(compact, 1) == (Rect{8, 2, 28, 28}));             // the margins give way first
}

TEST(theOtherBuiltIns) {
    Solved s = solved(*builtIn("builtin.player-bar-plus"), {320, 60});
    CHECK(whole(s));
    CHECK(at(s, 1) == (Rect{0, 40, 262, 16}));
    CHECK(at(s, 2) == (Rect{274, 38, 20, 20}));
    CHECK(at(s, 3) == (Rect{300, 38, 20, 20}));
    CHECK(at(s, 6) == (Rect{68, 2, 32, 32}));

    s = solved(*builtIn("builtin.artwork"), {320, 60});
    CHECK(whole(s));
    CHECK(at(s, 1) == (Rect{0, 4, 52, 52}));
    CHECK(at(s, 2) == (Rect{64, 40, 256, 16}));
    CHECK(at(s, 3) == (Rect{64, 6, 28, 28}));
    CHECK(at(s, 7) == (Rect{240, 8, 80, 24}));
    CHECK(whole(solved(*builtIn("builtin.artwork"), {290, 60})));   // 226 for the buttons

    s = solved(*builtIn("builtin.full"), {600, 120}, 30);
    CHECK(whole(s));
    CHECK(at(s, 2).x == 0 && at(s, 3) == (Rect{36, 60, 528, 16}) && at(s, 4).x == 570);
}

TEST(narrowBars) {
    Solved s = solved(bar(), {304, 60});
    CHECK(whole(s));
    for (const double w : {184.0, 204.0}) {
        s = solved(bar(), {w, 60});
        CHECK_EQ(shown(s), "1 2 3 4 5 8");
        CHECK(find(s, 8) && find(s, 8)->collapsed);
        CHECK(at(s, 8) == (Rect{w - 28, 8, 28, 24}));
        CHECK_EQ(text(s.hidden), "7");
        CHECK(s.overflow.empty());
    }
    s = solved(bar(), {206, 60});                              // the slider at its shortest
    CHECK(!find(s, 8)->collapsed);
    CHECK_EQ(at(s, 8).w, 60.0);
    s = solved(bar(), {215, 60});
    CHECK_EQ(at(s, 8).w, 69.0);
    CHECK_EQ(solved(bar(), {268, 60}, 200).hidden.size(), 0u);
    CHECK_EQ(text(solved(bar(), {267, 60}, 200).hidden), "7");
}

TEST(theBarWithMoreButtons) {
    const auto at320 = [](int more) { return solved(barWith(more), {320, 60}, 70); };
    CHECK_EQ(at(at320(1), 7).w, 48.0);
    CHECK_EQ(text(at320(2).hidden), "7");
    CHECK_EQ(at(at320(2), 8).w, 80.0);
    CHECK_EQ(at(at320(3), 8).w, 72.0);
    CHECK(find(at320(4), 8)->collapsed);
    CHECK(at320(4).overflow.empty());
    const Solved s = at320(5);                                 // without the volume it would be 344 with "..."
    CHECK_EQ(text(s.overflow), "104 8");
    CHECK(s.overflowButton == (Rect{292, 6, 28, 28}));
    CHECK(at(s, 103) == (Rect{242, 6, 28, 28}));
}

TEST(orderOfDropping) {
    // 1 random low, 2 stop normal, 3 play always, 4 next high, 5 order normal
    const Arrangement a = Build{.rows = {{{{kept(Random, Keep::Low), Item(Stop), Item(PlayPause), Item(Next), Item(Order)}, {}, {}}}}}.make();
    const std::pair<double, const char*> rows[] = {{164, ""}, {163, "1 5"}, {136, "1 5"}, {135, "1 2 5"}, {102, "1 2 5"}, {101, "1 2 4 5"}, {68, "1 2 4 5"}};
    for (const auto& [w, gone] : rows) {
        const Solved s = solved(a, {w, 28});
        CHECK_EQ(text(s.overflow), gone);
        CHECK_EQ(s.overflowButton.has_value(), *gone != 0);
        if (s.overflowButton) CHECK_EQ(s.overflowButton->right(), w);
    }
    for (const auto& [w, left] : {std::pair{67.0, "3 4"}, std::pair{61.0, "3"}}) {   // Play comes before "..."
        const Solved tight = solved(a, {w, 28});
        CHECK_EQ(shown(tight), left);
        CHECK(!tight.overflowButton);
    }
    CHECK(solved(a, {27, 28}).items.empty());

    // What nobody can operate just hides.
    const Arrangement b = Build{.rows = {{{{Item(PlayPause), Item(Divider), Item(Text)}, {}, {Item(Art)}}}}}.make();
    const Solved s = solved(b, {100, 28});
    CHECK_EQ(text(s.hidden), "4");
    CHECK(!s.overflowButton);
    CHECK_EQ(shown(solved(b, {50, 28})), "1 2");
}

TEST(alwaysAndTimes) {
    const Arrangement a = Build{.rows = {{{{Item(PlayPause), kept(Time, Keep::Always), Item(Time), Item(Volume)}, {}, {}}}}}.make();
    Solved s = solved(a, {205, 28});                           // 206 with both times at 30
    CHECK_EQ(text(s.hidden), "3");
    CHECK_EQ(at(s, 2).w, 64.0);                                // the other one is whole again
    s = solved(a, {129, 28});
    CHECK(find(s, 4) && find(s, 4)->collapsed);
    CHECK_EQ(at(s, 2).w, 30.0);
    s = solved(a, {64, 28});
    CHECK_EQ(shown(s), "1 2");
}

TEST(zones) {
    const Arrangement a = Build{.rows = {{{{Item(Stop)}, {Item(PlayPause)}, {Item(Next), Item(Mute)}}}}}.make();
    CHECK_EQ(at(solved(a, {300, 28}), 2).x, 136.0);            // in the middle
    CHECK_EQ(at(solved(a, {160, 28}), 2).x, 58.0);             // pushed aside: 160 - 62 - 12 - 28
    CHECK_EQ(at(solved(a, {142, 28}), 2).x, 40.0);
    CHECK_EQ(at(solved(a, {300, 28}), 4).right(), 300.0);

    // Texts beside a centre grow up to it, and one in the centre takes all.
    const Arrangement b = Build{.rows = {{{{Item(Text)}, {Item(PlayPause)}, {Item(Mute)}}}}}.make();
    CHECK_EQ(at(solved(b, {300, 28}), 1).w, 124.0);
    CHECK_EQ(at(solved(b, {300, 28}), 2).x, 136.0);
    const Arrangement c = Build{.rows = {{{{Item(Stop)}, {Item(Seek)}, {Item(Mute)}}}}}.make();
    CHECK(at(solved(c, {300, 28}), 2) == (Rect{40, 6, 220, 16}));
    const Arrangement d = Build{.rows = {{{{Item(Text)}, {}, {Item(Text), Item(Mute)}}}}}.make();
    CHECK_EQ(at(solved(d, {300, 28}), 1).w, 127.0);
    CHECK_EQ(at(solved(d, {300, 28}), 2).w, 127.0);
}

TEST(spaces) {
    // 1 random (low), 2 space, 3 order (low), 4 space, 5 play
    const Arrangement a = Build{.rows = {{{{Item(PlayPause), wide(Space, 50), kept(Order, Keep::Low), wide(Space, 9), Item(Next)}, {}, {}}}}}.make();
    CHECK_EQ(at(solved(a, {200, 28}), 3).x, 78.0);
    CHECK_EQ(at(solved(a, {200, 28}), 5).x, 115.0);
    const Solved s = solved(a, {142, 28});                     // one short: Order goes with the space before it
    CHECK_EQ(shown(s), "1 4 5");
    CHECK_EQ(at(s, 5).x, 37.0);
    CHECK_EQ(text(s.overflow), "3");
    CHECK(s.hidden.empty());

    const Arrangement b = Build{.rows = {{{{Item(Stop), flexible(), Item(Next), flexible(), Item(Mute)}, {}, {}}}}}.make();
    CHECK_EQ(at(solved(b, {200, 28}), 3).x, 86.0);
    CHECK_EQ(at(solved(b, {200, 28}), 5).x, 172.0);
}

TEST(groups) {
    // 1 group of 2 random, 3 play; 4 next
    const Arrangement a = Build{.rows = {{{{group({Item(Random), Item(PlayPause)}, true), Item(Next)}, {}, {}}}}}.make();
    Solved s = solved(a, {200, 40});
    CHECK(at(s, 1) == (Rect{0, 4, 70, 32}));
    CHECK(at(s, 2) == (Rect{4, 6, 28, 28}));
    CHECK(at(s, 3) == (Rect{38, 6, 28, 28}));
    CHECK_EQ(at(s, 4).x, 76.0);
    s = solved(a, {103, 40});                                  // its items go one by one
    CHECK_EQ(text(s.overflow), "2 4");
    CHECK_EQ(at(s, 1).w, 36.0);

    // Its Keep stands for theirs, but Play stays.
    Build low{.rows = {{{{group({Item(Next), Item(PlayPause)}), Item(Stop), Item(Mute)}, {}, {}}}}};
    low.rows[0][0][0].keep = Keep::Low;
    CHECK_EQ(text(solved(low.make(), {129, 28}).overflow), "2 5");
    CHECK_EQ(shown(solved(low.make(), {129, 28})), "1 3 4");
    // Without items there is no frame.
    CHECK(solved(Build{.rows = {{{{group({}, true)}, {}, {}}}}}.make(), {100, 28}).items.empty());
}

TEST(blocks) {
    // 1 art at the left; 2 text, 3 play; 4 mute, extra large at the right
    const Build build{.lead = {Item(Art)}, .trail = {sized(Mute, ItemSize::Extra)}, .rows = {{{{Item(Text)}, {}, {}}}, {{{Item(PlayPause)}, {}, {}}}}};
    Solved s = solved(build.make(), {300, 100});               // the rows are 48 high
    CHECK(whole(s));
    CHECK(at(s, 1) == (Rect{0, 26, 48, 48}));
    CHECK(at(s, 2) == (Rect{60, 58, 180, 16}));
    CHECK(at(s, 4) == (Rect{252, 26, 48, 48}));
    CHECK(s.lead == (Rect{0, 0, 48, 100}));
    CHECK(s.trail == (Rect{252, 0, 48, 100}));

    // Higher than the one row, and lower.
    const Arrangement high = Build{.lead = {sized(Stop, ItemSize::Extra)}, .trail = {sized(Next, ItemSize::Small)}, .rows = {{{{Item(PlayPause)}, {}, {}}}}}.make();
    s = solved(high, {200, 60});
    CHECK(at(s, 1) == (Rect{0, 6, 48, 48}));
    CHECK(at(s, 2) == (Rect{60, 16, 28, 28}));
    CHECK(at(s, 3) == (Rect{180, 20, 20, 20}));
    CHECK_EQ(find(solved(high, {200, 40}), 1)->size, ItemSize::Large);   // too high: one step down

    // The art is at least 28 and at most 160.
    CHECK_EQ(at(solved(Build{.lead = {Item(Art)}, .rows = {{{{Item(Text)}, {}, {}}}}}.make(), {300, 100}), 1).w, 28.0);
    Build tall{.lead = {Item(Art)}, .rowGap = 40};
    tall.rows.assign(3, {{{sized(Stop, ItemSize::Extra)}, {}, {}}});
    CHECK_EQ(at(solved(tall.make(), {300, 300}), 1).w, 160.0);
}

TEST(blocksGoWhenARowDoesntFit) {
    // 1 art (low); 2 stop, 3 play, 4 art (low); 5 divider (normal) at the right end
    const Arrangement a = Build{.lead = {Item(Art)}, .trail = {Item(Divider)}, .rows = {{{{Item(Stop), Item(PlayPause), Item(Art)}, {}, {}}}}}.make();
    const std::pair<double, const char*> rows[] = {{149, ""}, {148, "1"}, {109, "1"}, {108, "1 4"}, {75, "1 4"}, {74, "1 4 5"}, {62, "1 4 5"}};
    for (const auto& [w, gone] : rows) {                       // of equal ones the block's go first
        const Solved s = solved(a, {w, 28});
        CHECK_EQ(text(s.hidden), gone);
        CHECK_EQ(at(s, 2).x, *gone ? 0.0 : 40.0);
        CHECK(s.overflow.empty());
    }
    // The "..." for a block's items is in the last row.
    const Arrangement b = Build{.lead = {Item(Order), Item(Mute)}, .rows = {{{{Item(Text)}, {}, {}}}, {{{Item(PlayPause)}, {}, {}}}}}.make();
    CHECK(whole(solved(b, {114, 60})));
    const Solved s = solved(b, {110, 60});
    CHECK_EQ(text(s.overflow), "2");
    CHECK(s.overflowButton == (Rect{82, 6, 28, 28}));
}

TEST(timesAndVolumesOfBlocksGiveWay) {
    // 1 previous, 2 stop, 3 play, 4 next: 130; 5 volume at the right end
    const Arrangement a = Build{.trail = {wide(Volume, 100)}, .rows = {{{{Item(Previous), Item(Stop), Item(PlayPause), Item(Next)}, {}, {}}}}}.make();
    const std::pair<double, double> widths[] = {{242, 100}, {241, 99}, {202, 60}, {201, 28}, {200, 28}, {170, 28}};
    for (const auto& [w, volume] : widths) {
        const Solved s = solved(a, {w, 28});
        CHECK(whole(s));
        CHECK_EQ(at(s, 5).w, volume);
        CHECK_EQ(at(s, 5).right(), w);
        CHECK(find(s, 5) && find(s, 5)->collapsed == (volume == 28));
    }
    CHECK_EQ(text(solved(a, {169, 28}).overflow), "2 5");

    // 1 time and 2 volume at the left end; 3 play, 4 time, 5 volume. The row's give way first, and of each the time.
    const Arrangement b = Build{.lead = {Item(Time), wide(Volume, 100)}, .rows = {{{{Item(PlayPause), Item(Time), wide(Volume, 100)}, {}, {}}}}}.make();
    struct { double w; const char* hidden; double time, volume, rowVolume; } const rows[] = {
        {386, "", 64, 100, 100}, {316, "4", 64, 100, 100}, {276, "4", 64, 100, 60}, {244, "4", 64, 100, 28},
        {243, "4", 63, 100, 28}, {210, "4", 30, 100, 28}, {209, "1 4", 0, 100, 63}, {174, "1 4", 0, 100, 28},
        {173, "1 4", 0, 99, 28}, {134, "1 4", 0, 60, 28}, {102, "1 4", 0, 28, 28}};
    for (const auto& r : rows) {
        const Solved s = solved(b, {r.w, 28});
        CHECK_EQ(text(s.hidden), r.hidden);
        CHECK(s.overflow.empty());
        CHECK_EQ(at(s, 1).w, r.time);
        CHECK_EQ(at(s, 2).w, r.volume);
        CHECK_EQ(at(s, 5).w, r.rowVolume);
    }
    // One that is Always only shrinks.
    const Arrangement c = Build{.lead = {kept(Time, Keep::Always)}, .rows = {{{{Item(PlayPause)}, {}, {}}}}}.make();
    CHECK_EQ(at(solved(c, {70, 28}), 1).w, 30.0);
}

TEST(roomOfADroppedItemIsGivenBack) {
    // 1 play, 2 selector (low, 160), 3 time, 4 volume
    Item selector = kept(Selector, Keep::Low);
    selector.face = Face::Text;
    const auto in = [](const Arrangement& a, double w) {
        return solve(a, [](const Item& i) { return measureOf(i, {i.type == Selector ? 148.0 : 64.0, 14}); }, {w, 28}, 1);
    };
    const Arrangement a = Build{.rows = {{{{Item(PlayPause), selector, Item(Time), wide(Volume, 100)}, {}, {}}}}}.make();
    CHECK(find(in(a, 228), 4)->collapsed);
    struct { double w; const char* hidden; double time, volume; } const rows[] = {
        {227, "", 47, 100}, {210, "", 30, 100}, {209, "3", 0, 100}, {200, "3", 0, 100}, {173, "3", 0, 99}, {133, "3", 0, 28}};
    for (const auto& r : rows) {
        const Solved s = in(a, r.w);
        CHECK_EQ(text(s.overflow), "2");
        CHECK_EQ(text(s.hidden), r.hidden);
        CHECK_EQ(at(s, 3).w, r.time);
        CHECK_EQ(at(s, 4).w, r.volume);
        CHECK(s.overflowButton && s.overflowButton->right() == r.w);
    }
    // Also to a block. 1 volume; 2 play, 3 selector
    const Arrangement b = Build{.lead = {wide(Volume, 100)}, .rows = {{{{Item(PlayPause), selector}, {}, {}}}}}.make();
    CHECK_EQ(at(in(b, 234), 1).w, 28.0);
    CHECK_EQ(text(in(b, 233).overflow), "3");
    CHECK_EQ(at(in(b, 233), 1).w, 100.0);
}

TEST(tooLow) {
    // 1 text; 2 stop, large; 3 play
    Build b{.rows = {{{{Item(Text)}, {}, {}}}, {{{sized(Stop, ItemSize::Large)}, {}, {}}}, {{{Item(PlayPause)}, {}, {}}}}, .rowGap = 10};
    Solved s = solved(b.make(), {200, 120});                   // 76 and two gaps
    CHECK_EQ(at(s, 1).bottom(), 108.0);
    CHECK_EQ(at(s, 3).y, 12.0);
    s = solved(b.make(), {200, 80});                           // gaps of 2
    CHECK_EQ(at(s, 1).y, 64.0);
    CHECK_EQ(at(s, 2).y, 30.0);
    CHECK_EQ(find(s, 2)->size, ItemSize::Large);
    s = solved(b.make(), {200, 79});                           // sizes, and the gaps grow again
    CHECK_EQ(find(s, 2)->size, ItemSize::Medium);
    CHECK_EQ(at(s, 3).h, 20.0);
    CHECK_EQ(at(s, 1).y - at(s, 2).bottom(), 7.0);             // 7.5, on whole pixels
    s = solved(b.make(), {200, 60});                           // the last row that matters least
    CHECK_EQ(shown(s), "1 3");
    CHECK_EQ(find(s, 3)->size, ItemSize::Medium);
    CHECK_EQ(text(s.overflow), "2");
    CHECK(s.overflowButton == (Rect{172, 3, 28, 28}));
    CHECK(s.zones[1][0].empty());
    s = solved(b.make(), {200, 24});
    CHECK_EQ(shown(s), "3");
    CHECK_EQ(at(s, 3).h, 20.0);
    s = solved(b.make(), {200, 10});                           // a single row is cut to the height
    CHECK(at(s, 3) == (Rect{0, 0, 20, 10}));

    s = solved(*builtIn("builtin.full"), {600, 60});           // the seek row before the title
    CHECK(find(s, 1) && !find(s, 3) && find(s, 8));
    CHECK(solved(*builtIn("builtin.full"), {600, 120}).hidden.empty());
}

TEST(noRoomAtAll) {
    for (const Arrangement& a : builtIns()) {
        for (const Size view : {Size{0, 0}, Size{300, 0}, Size{0, 60}, Size{-5, -5}}) {
            const Solved s = solved(a, view);
            CHECK(s.items.empty());
            CHECK(!s.overflowButton);
            CHECK(!s.overflow.empty());
            CHECK(!dropAt(a, s, {0, 0}));
        }
    }
}

TEST(unknownItemsAreHidden) {
    const Solved s = solved(Build{.rows = {{{{Item(Stop), Item(Unknown), Item(Next)}, {}, {}}}}}.make(), {200, 28});
    CHECK_EQ(text(s.hidden), "2");
    CHECK_EQ(at(s, 3).x, 34.0);
}

TEST(nothingOverlapsOrLeaves) {
    std::mt19937 random(11);
    const auto below = [&](unsigned n) { return random() % n; };
    const auto item = [&](bool inGroup) {
        Item i(static_cast<ItemType>(below(inGroup ? 19 : 21)));
        i.size = static_cast<ItemSize>(below(4));
        if (below(3) == 0) i.keep = static_cast<Keep>(below(4));
        if (i.type == Volume) i.width = 60 + below(100);
        if (i.type == Space) { i.width = 2 + below(40); i.flexible = below(3) == 0; }
        i.background = i.type == Group && below(2);
        return i;
    };
    const auto items = [&](unsigned most) {
        std::vector<Item> list;
        for (unsigned n = below(most + 1); n > 0; n--) {
            list.push_back(item(false));
            if (list.back().type == Group) for (unsigned k = below(4); k > 0; k--) list.back().children.push_back(item(true));
        }
        return list;
    };
    for (int run = 0; run < 6000; run++) {
        Build b{.lead = items(2), .trail = items(2), .spacing = static_cast<double>(below(11)), .rowGap = static_cast<double>(below(12)), .margins = below(2) == 0};
        for (unsigned n = 1 + below(3); n > 0; n--) b.rows.push_back({items(5), items(3), items(4)});
        const Arrangement a = b.make();
        const Size view{below(1400) / 2.0, below(320) / 2.0};
        const double scale = 1 + below(2), slack = 0.5 / scale + 1e-6;
        const Solved s = solved(a, view, below(120), scale);

        std::map<ItemId, int> listed;
        std::vector<Rect> frames;
        const auto isGroup = [&](ItemId id) {
            const auto in = [&](const std::vector<Item>& list) { return std::any_of(list.begin(), list.end(), [&](const Item& i) { return i.id == id && i.type == Group; }); };
            bool found = in(a.lead) || in(a.trail);
            for (const Row& row : a.rows) for (const auto& zone : row.zones) found = found || in(zone);
            return found;
        };
        for (const Placed& p : s.items) {
            listed[p.id]++;
            if (!isGroup(p.id)) frames.push_back(p.frame);
        }
        if (s.overflowButton) frames.push_back(*s.overflowButton);
        CHECK(!s.overflowButton || !s.overflow.empty());
        for (const auto* list : {&s.overflow, &s.hidden}) for (const ItemId id : *list) listed[id]++;
        for (const auto& [id, times] : listed) CHECK_EQ(times, 1);
        for (std::size_t i = 0; i < frames.size(); i++) {
            const Rect& f = frames[i];
            CHECK(f.x >= -slack && f.y >= -slack && f.right() <= view.w + slack && f.bottom() <= view.h + slack);
            for (std::size_t j = i + 1; j < frames.size(); j++) CHECK(intersection(f, frames[j]).empty());
        }
        const Point p{below(700) * 1.0, below(160) * 1.0};
        if (const auto place = dropAt(a, s, p)) {
            CHECK(place->line.x >= -slack && place->line.right() <= view.w + kDropLineWidth);
            CHECK(place->row < a.rows.size());
        }
    }
}

TEST(drops) {
    const Arrangement& a = bar();
    const Solved s = solved(a, {320, 60});
    struct { Point p; std::size_t row; Zone zone; std::size_t index; double x; } const rows[] = {
        {{10, 20}, 1, Zone::Left, 0, 0},      {{20, 20}, 1, Zone::Left, 1, 29.5},  {{47, 20}, 1, Zone::Left, 1, 29.5},
        {{49, 20}, 1, Zone::Left, 2, 63.5},   {{141, 20}, 1, Zone::Left, 5, 144.5}, {{205, 20}, 1, Zone::Left, 6, 207},
        {{225, 20}, 1, Zone::Left, 6, 207},   {{250, 20}, 1, Zone::Right, 0, 240}, {{300, 20}, 1, Zone::Right, 1, 317},
        {{100, 50}, 0, Zone::Left, 0, 0},     {{290, 50}, 0, Zone::Left, 1, 317},  {{300, 50}, 0, Zone::Right, 0, 317},
        {{100, 900}, 0, Zone::Left, 0, 0},    {{100, -9}, 1, Zone::Left, 3, 101.5},
        {{3, 20}, 1, Zone::Lead, 0, 0},       {{315, 20}, 1, Zone::Right, 1, 317},
        {{317, 20}, 1, Zone::Trail, 0, 317}};
    for (const auto& r : rows) {
        const auto place = dropAt(a, s, r.p);
        CHECK(place.has_value());
        if (!place) continue;
        if (place->zone < Zone::Lead) CHECK_EQ(place->row, r.row);
        CHECK_EQ(place->zone, r.zone);
        CHECK_EQ(place->index, r.index);
        CHECK(!place->group);
        CHECK_EQ(place->line.w, 3.0);
        CHECK_NEAR(place->line.x, r.x, 0.51);
    }
    for (const auto& zones : s.zones) for (const Rect& zone : zones) CHECK(zone.w >= 24);
}

TEST(dropsInGroupsBlocksAndEmptyRows) {
    // 1 art; 2 group of 3 stop and 4 next, 5 play
    const Arrangement a = Build{.lead = {Item(Art)}, .rows = {{{{group({Item(Stop), Item(Next)}), Item(PlayPause)}, {}, {}}}, {{{}, {}, {}}}}}.make();
    const Solved s = solved(a, {300, 60});                     // the group from 40 to 102
    const auto group = dropAt(a, s, {60, 30});
    CHECK(group && group->group == ItemId{2} && group->index == 1);
    const auto before = dropAt(a, s, {43, 30}), after = dropAt(a, s, {99, 30});
    CHECK(before && !before->group && before->index == 0);
    CHECK(after && !after->group && after->index == 1);
    const auto lead = dropAt(a, s, {5, 30});
    CHECK(lead && lead->zone == Zone::Lead && lead->index == 0);
    CHECK_EQ(dropAt(a, s, {20, 30})->index, 1u);

    const Rect strip = s.zones[1][0];                          // right below the first row
    CHECK_EQ(strip.h, 8.0);
    CHECK(strip.bottom() < 30);
    const auto empty = dropAt(a, s, {250, strip.centre().y});
    CHECK(empty && empty->row == 1 && empty->zone == Zone::Right);

    // Items without room keep their place in the order.
    const Arrangement full = Build{.rows = {{{{Item(PlayPause), Item(Art), Item(Next)}, {}, {}}}}}.make();
    const Solved tight = solved(full, {95, 28});
    CHECK_EQ(text(tight.hidden), "2");
    CHECK_EQ(dropAt(full, tight, {40, 14})->index, 1u);
    CHECK_EQ(dropAt(full, tight, {55, 14})->index, 3u);

    const Arrangement nothing = Build{.rows = {{{{}, {}, {}}}, {{{}, {}, {}}}}}.make();
    const Solved none = solved(nothing, {300, 60});
    CHECK_EQ(dropAt(nothing, none, {150, 50})->row, 0u);
    CHECK_EQ(dropAt(nothing, none, {150, 10})->row, 1u);
    CHECK_EQ(dropAt(nothing, none, {150, 10})->zone, Zone::Centre);
}

TEST(dropsOnItems) {
    // 1 art; 2 group of 3 stop and 4 next, 5 play, 6 space, 7 text
    const Arrangement a = Build{.lead = {Item(Art)}, .rows = {{{{group({Item(Stop), Item(Next)}), Item(PlayPause), wide(Space, 40), Item(Text)}, {}, {}}}}}.make();
    const Solved s = solved(a, {400, 28});
    const auto on = [&](ItemId id, double fromMiddle) { const Point c = at(s, id).centre(); return groupAt(a, s, {c.x + fromMiddle, c.y}); };
    CHECK(on(5, 0) == ItemId{5} && on(5, 6.9) == ItemId{5} && on(5, -6.9) == ItemId{5});
    CHECK(!on(5, 7) && !on(5, -7));
    CHECK(on(1, 0) == ItemId{1});
    CHECK(on(7, 11) == ItemId{7} && !on(7, 13));                   // a wide one
    CHECK(!on(3, 0) && !on(6, 0));
    CHECK(!groupAt(a, s, {at(s, 5).centre().x, 40}));

    const auto beside = [&](double x) { return dropAt(a, s, {x, 14}, false); };
    CHECK(beside(at(s, 3).centre().x) && !beside(at(s, 3).centre().x)->group);
    CHECK_EQ(beside(at(s, 3).centre().x)->index, 0u);
    CHECK_EQ(beside(at(s, 4).centre().x)->index, 1u);
}

// At each end, from the edge on: beside all rows, beside the item in its row, and only then a group with it.
TEST(dropsBesideTheFirstAndTheLast) {
    const auto check = [](const std::vector<Item>& items, bool margins) {
        const Arrangement a = Build{.rows = {{{{items}, {}, {items}}}}, .margins = margins}.make();
        const Solved s = solved(a, {300, 60});
        const double edge = margins ? 8 : 4;
        CHECK(s.lead == (Rect{0, 0, edge, 60}));
        CHECK(s.trail == (Rect{300 - edge, 0, edge, 60}));
        for (const double in : {0.5, edge - 0.5}) {
            CHECK_EQ(dropAt(a, s, {in, 30})->zone, Zone::Lead);
            CHECK_EQ(dropAt(a, s, {300 - in, 30})->zone, Zone::Trail);
        }
        for (const double in : {edge + 0.5, edge + 5.5}) {
            CHECK(!groupAt(a, s, {in, 30}) && !groupAt(a, s, {300 - in, 30}));
            const auto first = dropAt(a, s, {in, 30}), last = dropAt(a, s, {300 - in, 30});
            CHECK(first->zone == Zone::Left && first->index == 0 && !first->group);
            CHECK(last->zone == Zone::Right && last->index == items.size() && !last->group);
        }
    };
    for (const bool margins : {false, true}) {
        for (const ItemSize size : {ItemSize::Small, ItemSize::Medium, ItemSize::Large}) {
            check({sized(Stop, size)}, margins);
            check({sized(Stop, size), sized(Next, size)}, margins);
            check({group({sized(Stop, size)})}, margins);
            check({group({sized(Stop, size), sized(Next, size)}, true)}, margins);
        }
        check({Item(Divider), Item(Next), Item(Divider)}, margins);
    }

    // No wider than the item: each half is a side.
    const Arrangement a = Build{.rows = {{{{sized(Stop, ItemSize::Small)}, {}, {}}}}}.make();
    const Solved s = solved(a, {20, 20});
    CHECK(!groupAt(a, s, {9.5, 10}) && dropAt(a, s, {9.5, 10})->index == 0);
}

TEST(measures) {
    CHECK_EQ(measureOf(Item(Time), {20, 14}).minimum, 20.0);
    CHECK_EQ(measureOf(Item(Time), {90, 14}).minimum, 30.0);
    CHECK_EQ(measureOf(sized(Next, ItemSize::Extra)).natural, 48.0);
    Item selector(Selector);
    CHECK_EQ(measureOf(selector, {50, 14}).natural, 62.0);
    selector.face = Face::Both;
    CHECK_EQ(measureOf(selector, {50, 14}).natural, 90.0);
    CHECK_EQ(measureOf(selector, {500, 14}).natural, 160.0);
    selector.face = Face::Icon;
    CHECK_EQ(measureOf(selector, {50, 14}).natural, 28.0);
}
