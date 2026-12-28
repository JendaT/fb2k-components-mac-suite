#pragma once

#include "common/Input.h"

JL_COMPONENT_BEGIN(spectrum)

// The panel's context menu.
enum MenuCommand { CommandFullScreen = 1, CommandPreferences, CommandResetPeaks };

inline std::vector<MenuItem> panelMenu(bool fullScreenOpen) {
    return {
        {.id = CommandFullScreen, .title = fullScreenOpen ? "Exit Full Screen" : "Full Screen"},
        {.id = CommandResetPeaks, .title = "Reset Peaks"},
        {.kind = MenuItem::Kind::Separator},
        {.id = CommandPreferences, .title = "Preferences..."},
    };
}

// What a press on the panel does. The first click of a double-click restarts
// the peaks as well.
enum class PanelClick { None, ContextMenu, ResetPeaks, FullScreen };

inline PanelClick clickOn(const PointerInput& input) {
    if (input.secondary) return PanelClick::ContextMenu;
    if (input.clicks == 2) return PanelClick::FullScreen;
    return input.clicks == 1 && input.modifiers == 0 ? PanelClick::ResetPeaks : PanelClick::None;
}

JL_COMPONENT_END
