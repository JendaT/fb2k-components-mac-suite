#include "common/tests/Check.h"
#include "playback_controls/BuiltIns.h"
#include "playback_controls/OldSettings.h"
#include "playback_controls/tests/FaultySettings.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
// The items by the numbers of the old order: 0 Previous, 1 Stop, 2 Play, 3 Next, 4 Volume, 5 track info.
std::string numbers(const Arrangement& a) {
    std::string s;
    for (const Item& i : a.rows[0].zones[0]) {
        const char* n = i.type == ItemType::Previous ? "0" : i.type == ItemType::Stop ? "1" : i.type == ItemType::PlayPause ? "2"
            : i.type == ItemType::Next ? "3" : i.type == ItemType::Volume ? "4" : i.type == ItemType::Text ? "5" : "?";
        s += (s.empty() ? "" : ",") + std::string(n);
    }
    return s;
}
std::string imported(const std::string& json, bool compact, HostSlot slot = HostSlot::Classic) {
    return numbers(importedFrom({.buttonOrder = json, .displayMode = compact ? 1 : 0}, slot));
}
}

TEST(orders) {
    struct { const char *json, *full, *compact; } const rows[] = {
        {"[0,1,2,3,4,5]", "0,1,2,3,4,5", "0,2,3,4"},
        {"[5,4,3,2,1,0]", "5,4,3,2,1,0", "4,3,2,0"},
        {"[4,0,2,3]", "4,0,2,3,1,5", "4,0,2,3"},               // saved by a move in the compact view
        {"[2,0,5]", "2,0,5,1", "2,0"},
        {"[]", "1,5", ""},
        {"[0,1,0,2,1,5]", "0,2,1,5", "0,2"},                   // twice: at the last place
        {"[-1,6,99,3,1,5,9223372036854775807,-9223372036854775808]", "3,1,5", "3"},
        {" [ 5 , 1 ] ", "5,1", ""},
        {"[3,1,5,]", "3,1,5", "3"},
        {"[1.7,\"2\",true,4,5]", "2,1,4,5", "2,4"},
        {"[1.0,2e0,-0.5,5]", "1,2,0,5", "2,0"},
        {"[\" 3 x\",\"x\",1,5]", "3,0,1,5", "3,0"},
    };
    for (const auto& r : rows) {
        CHECK_EQ(imported(r.json, false), r.full);
        CHECK_EQ(imported(r.json, true), r.compact);
        CHECK_EQ(imported(r.json, false, HostSlot::Pane), r.full);
    }
}

TEST(textThatIsNoOrder) {
    for (const char* json : {"", "x", "{}", "{\"0\":1}", "1", "\"[0]\"", "null", "[0,1", "[null]", "[3,[1]]", "[{}]", "[\xff]"}) {
        CHECK_EQ(imported(json, false), "0,1,2,3,4,5");
        CHECK_EQ(imported(json, true), "0,2,3,4");
    }
}

TEST(displayModes) {
    struct { std::int64_t stored; const char* id; } const rows[] = {
        {0, kClassicId}, {1, kCompactId}, {2, kClassicId}, {-1, kClassicId}, {4294967296, kClassicId}, {4294967297, kCompactId}};
    for (const auto& r : rows) CHECK(sameContent(importedFrom({.displayMode = r.stored}, HostSlot::Classic), *builtIn(r.id)));
}

TEST(texts) {
    const OldSettings old{.topRow = "%title%", .bottomRow = ""};
    const Arrangement full = importedFrom(old, HostSlot::Classic);
    CHECK_EQ(full.rows[0].zones[0][5].top, "%title%");
    CHECK_EQ(full.rows[0].zones[0][5].bottom.value_or("-"), "");
    CHECK(!sameContent(full, *builtIn(kClassicId)));
    CHECK(full.id.empty() && full.name.empty());

    // The compact view has no text, so nothing differs.
    CHECK(sameContent(importedFrom({.displayMode = 1, .topRow = "%title%"}, HostSlot::Classic), *builtIn(kCompactId)));
}

TEST(theBar) {
    for (const HostSlot slot : {HostSlot::Bar, HostSlot::Top}) {
        // The order and the display mode never counted there.
        CHECK(sameContent(importedFrom({.buttonOrder = "[4,3]", .displayMode = 1}, slot), *builtIn(kPlayerBarId)));
        const Arrangement a = importedFrom({.topRow = "%title%", .bottomRow = "%length%"}, slot);
        CHECK_EQ(a.rows[0].zones[0][0].top, "%title%");
        CHECK(!a.rows[0].zones[0][0].bottom);
        CHECK_EQ(a.rows[1].zones[0][5].format, "%length%");
    }
}

TEST(reading) {
    FaultySettings store;
    const auto usual = readOldSettings(store, std::nullopt);
    CHECK(usual && sameContent(importedFrom(*usual, HostSlot::Classic), *builtIn(kClassicId)));

    const std::pair<std::optional<std::string>, std::string> panels[] = {
        {std::nullopt, "foo_playback_controls."}, {"top bar", "foo_playback_controls.top bar."}};
    for (const auto& [instance, prefix] : panels) {
        store.setString(prefix + "button_order", "[2]" + prefix);
        store.setInt(prefix + "display_mode", 1);
        store.setString(prefix + "top_row_format", "top" + prefix);
        store.setString(prefix + "bottom_row_format", "bottom" + prefix);
        store.written.clear();
        const auto old = readOldSettings(store, instance);
        CHECK(old.has_value());
        if (!old) continue;
        CHECK_EQ(old->buttonOrder, "[2]" + prefix);
        CHECK_EQ(old->displayMode, 1);
        CHECK_EQ(old->topRow, "top" + prefix);
        CHECK_EQ(old->bottomRow, "bottom" + prefix);
        for (const char* key : {"button_order", "display_mode", "top_row_format", "bottom_row_format"}) {
            store.unreadable = {prefix + key};
            CHECK(!readOldSettings(store, instance));
        }
        store.unreadable.clear();
        CHECK(store.written.empty());
    }
}
