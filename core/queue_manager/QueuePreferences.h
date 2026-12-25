#pragma once
#include "common/Geometry.h"
#include "common/Settings.h"
JL_COMPONENT_BEGIN(queue_manager)

// The preferences page, in points with y down.
struct PlacedRow {
    SettingRow row;
    Rect box, help;                                                // help is empty if the row has no help text
    // Only after a change of such a row are the rows asked again whether they are enabled. The menus change settings too, and
    // an answer that is newer than the switches on show would contradict them.
    bool decidesEnabled = false;
};
struct PreferencesPage {
    std::string title;
    Size size;
    Rect titleBox;
    std::vector<PlacedRow> rows;
};

// setStopAfterQueue stores that switch: turning it off also takes back a stop that is waiting, which needs the player.
PreferencesPage preferencesPage(std::function<void(bool on)> setStopAfterQueue);

JL_COMPONENT_END
