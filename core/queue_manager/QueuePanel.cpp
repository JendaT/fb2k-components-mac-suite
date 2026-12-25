#include "queue_manager/QueuePanel.h"
JL_COMPONENT_BEGIN(queue_manager)

std::string cellText(const ColumnInfo& column, const QueueRow& row, std::size_t index) {
    const std::string_view id = column.identifier;
    if (id == kColumnQueueIndex) return std::to_string(index + 1);
    if (id == kColumnArtistTitle) return row.artistTitle;
    if (id == kColumnDuration) return row.duration;
    return {};
}

Role textRole(const ColumnInfo& column, bool selected) { return selected ? Role::HighlightText : column.text; }

std::string accessibilityText(std::size_t count) { return "Playback queue with " + std::to_string(count) + " items"; }

std::vector<PanelMenuItem> contextMenu(bool stopAfterQueue, bool onlyOnce) {
    return {
        {{.id = MenuStopAfterQueue, .title = "Stop After Queue", .checked = stopAfterQueue}, 0},
        {{.id = MenuOnlyOnce, .title = "Turn Off After Stopping Once", .enabled = stopAfterQueue, .checked = onlyOnce}, 1},
    };
}

PanelAction actionFor(const KeyInput& key) {
    switch (key.key) {
        case Key::Backspace: return PanelAction::RemoveSelected;
        case Key::Return: return PanelAction::PlaySelected;
        default: return PanelAction::None;
    }
}

JL_COMPONENT_END
