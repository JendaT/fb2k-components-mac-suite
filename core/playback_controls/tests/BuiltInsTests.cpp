#include "common/tests/Check.h"
#include "playback_controls/BuiltIns.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
std::string types(const std::vector<Item>& items) {
    std::string s;
    for (const Item& i : items) s += (s.empty() ? "" : " ") + std::to_string(static_cast<int>(i.type));
    return s;
}
std::string types(std::initializer_list<ItemType> list) {
    std::vector<Item> items;
    for (const ItemType t : list) items.emplace_back(t);
    return types(items);
}
}

// The ids are in the profiles of users.
TEST(idsAndNames) {
    const std::pair<const char*, const char*> expected[] = {
        {"builtin.classic", "Classic"}, {"builtin.compact", "Compact"}, {"builtin.player-bar", "Player Bar"},
        {"builtin.player-bar-plus", "Player Bar Plus"}, {"builtin.artwork", "With Artwork"}, {"builtin.full", "Everything"}};
    CHECK_EQ(builtIns().size(), std::size(expected));
    for (std::size_t i = 0; i < std::size(expected); i++) {
        CHECK_EQ(builtIns()[i].id, expected[i].first);
        CHECK_EQ(builtIns()[i].name, expected[i].second);
        CHECK(builtIn(expected[i].first) == &builtIns()[i]);
    }
    CHECK(builtIn("builtin.none") == nullptr);
    CHECK(builtIn("") == nullptr);
}

TEST(nothingInThemIsUnknown) {
    const auto check = [](const std::vector<Item>& items) {
        for (const Item& i : items) {
            CHECK(i.type != ItemType::Unknown);
            CHECK(i.rest.asObject() && i.rest.asObject()->empty());
        }
    };
    for (const Arrangement& a : builtIns()) {
        CHECK(a.rest.asObject() && a.rest.asObject()->empty());
        check(a.lead);
        check(a.trail);
        for (const Row& row : a.rows) {
            CHECK(row.rest.asObject() && row.rest.asObject()->empty());
            for (const auto& zone : row.zones) check(zone);
        }
        for (const Arrangement& b : builtIns()) CHECK_EQ(sameContent(a, b), &a == &b);
    }
}

TEST(contents) {
    using enum ItemType;
    const Arrangement& classic = *builtIn(kClassicId);
    CHECK_EQ(types(classic.rows[0].zones[0]), types({Previous, Stop, PlayPause, Next, Volume, Text}));
    CHECK(classic.margins);
    CHECK_EQ(classic.spacing, 4.0);
    CHECK_EQ(classic.rows[0].zones[0][4].width, 100.0);
    CHECK_EQ(classic.rows[0].zones[0][5].top, "%artist% - %title%");
    CHECK_EQ(classic.rows[0].zones[0][5].bottom.value_or("-"), "%playback_time% / %length%");

    const Arrangement& compact = *builtIn(kCompactId);
    CHECK_EQ(types(compact.rows[0].zones[0]), types({Previous, PlayPause, Next, Volume}));
    CHECK_EQ(compact.rows[0].zones[0][3].width, 60.0);

    const Arrangement& bar = *builtIn(kPlayerBarId);
    CHECK_EQ(types(bar.rows[0].zones[0]), types({Text}));
    CHECK_EQ(types(bar.rows[1].zones[0]), types({Previous, Stop, PlayPause, Next, Space, Time}));
    CHECK_EQ(types(bar.rows[1].zones[2]), types({Volume}));
    CHECK(bar.rows[1].zones[0][2].disc);
    CHECK(!bar.rows[0].zones[0][0].bottom);
}

TEST(defaultOfEachSlot) {
    for (const HostSlot slot : {HostSlot::Bar, HostSlot::Top}) CHECK_EQ(defaultFor(slot).id, kPlayerBarId);
    for (const HostSlot slot : {HostSlot::Classic, HostSlot::Pane, HostSlot::Page, HostSlot::Sidebar, HostSlot::Inspector, HostSlot::Drawer,
                                HostSlot::Other}) {
        CHECK_EQ(defaultFor(slot).id, kClassicId);
    }
}
