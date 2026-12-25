#include "queue_manager/QueuePanel.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::queue_manager;

TEST(shownColumns) {
    CHECK_EQ(std::size(kShownColumns), 3);
    CHECK_EQ(kShownColumns[0], "queue_index");
    CHECK_EQ(kShownColumns[1], "artist_title");
    CHECK_EQ(kShownColumns[2], "duration");
    for (const char* id : kShownColumns) CHECK(findColumn(id) != nullptr);
}

TEST(columnStyles) {
    const ColumnInfo& index = *findColumn(kColumnQueueIndex);
    const ColumnInfo& title = *findColumn(kColumnArtistTitle);
    const ColumnInfo& duration = *findColumn(kColumnDuration);
    CHECK_EQ(index.align, Align::Right);
    CHECK_EQ(title.align, Align::Left);
    CHECK_EQ(duration.align, Align::Right);
    CHECK(index.fixedDigits);
    CHECK(!title.fixedDigits);
    CHECK(duration.fixedDigits);
    CHECK_EQ(textRole(index, false), Role::SecondaryText);
    CHECK_EQ(textRole(title, false), Role::Text);
    CHECK_EQ(textRole(duration, false), Role::Text);
    for (const ColumnInfo* c : {&index, &title, &duration}) CHECK_EQ(textRole(*c, true), Role::HighlightText);
    CHECK_EQ(title.unreadable, "[Invalid UTF-8]");
    CHECK_EQ(duration.unreadable, "--:--");
}

TEST(cells) {
    const QueueRow row{"Example Artist - Example Title", "3:45"};
    CHECK_EQ(cellText(*findColumn(kColumnQueueIndex), row, 0), "1");
    CHECK_EQ(cellText(*findColumn(kColumnQueueIndex), row, 1233), "1234");
    CHECK_EQ(cellText(*findColumn(kColumnArtistTitle), row, 0), "Example Artist - Example Title");
    CHECK_EQ(cellText(*findColumn(kColumnDuration), row, 0), "3:45");
    CHECK_EQ(cellText(*findColumn(kColumnAlbum), row, 0), "");
    CHECK_EQ(cellText(*findColumn(kColumnArtistTitle), {"a\xFF", ""}, 0), "a\xFF");
}

TEST(accessibility) {
    CHECK_EQ(accessibilityText(0), "Playback queue with 0 items");
    CHECK_EQ(accessibilityText(1), "Playback queue with 1 items");   // the status bar says "1 item"
    CHECK_EQ(accessibilityText(12), "Playback queue with 12 items");
}

TEST(menu) {
    for (const bool on : {false, true}) for (const bool once : {false, true}) {
        const auto items = contextMenu(on, once);
        CHECK_EQ(items.size(), 2);
        CHECK_EQ(items[0].item.id, MenuStopAfterQueue);
        CHECK_EQ(items[0].item.title, "Stop After Queue");
        CHECK_EQ(items[0].indent, 0);
        CHECK_EQ(items[0].item.checked, on);
        CHECK(items[0].item.enabled);
        CHECK_EQ(items[1].item.id, MenuOnlyOnce);
        CHECK_EQ(items[1].item.title, "Turn Off After Stopping Once");
        CHECK_EQ(items[1].indent, 1);
        CHECK_EQ(items[1].item.checked, once);                     // the choice still shows while it can't be changed
        CHECK_EQ(items[1].item.enabled, on);
    }
}

TEST(keys) {
    CHECK_EQ(actionFor({.key = Key::Backspace}), PanelAction::RemoveSelected);
    CHECK_EQ(actionFor({.key = Key::Return}), PanelAction::PlaySelected);
    CHECK_EQ(actionFor({.key = Key::Return, .modifiers = ModPrimary}), PanelAction::PlaySelected);
    CHECK_EQ(actionFor({.key = Key::Delete}), PanelAction::None);  // the forward delete key
    CHECK_EQ(actionFor({.key = Key::Space}), PanelAction::None);
    CHECK_EQ(actionFor({.key = Key::Character, .text = "a"}), PanelAction::None);
}
