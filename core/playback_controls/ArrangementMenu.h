#pragma once
#include "common/Input.h"
#include "playback_controls/ArrangementStore.h"

JL_COMPONENT_BEGIN(playback_controls)

enum ArrangementCommand { MenuCustomize = 1, MenuSaveAsNew, MenuSeparate, MenuSettings, MenuFirstArrangement };   // the last one and those above it: an arrangement

// A panel's context menu.
struct ArrangementMenu {
    std::vector<MenuItem> items;                               // none in JL Shell's bar and top band, whose own menu shows there
    std::vector<std::string> arrangements;                     // the ids, for the commands from MenuFirstArrangement on
};
// `shown` is the id of the arrangement that the panel shows.
ArrangementMenu arrangementMenu(const PanelKey& panel, const std::vector<ArrangementInfo>& all, const std::string& shown);

// The line for foobar2000's layout that gives a panel an arrangement of its own, with an id that none of those has.
std::string separateLine(const std::vector<PanelKey>& panels);
constexpr int kCopyLine = 0;                                   // the button of separatePrompt that copies the line
Prompt separatePrompt(const std::string& line);

JL_COMPONENT_END
