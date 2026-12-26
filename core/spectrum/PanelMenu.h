#pragma once

#include "common/Input.h"

JL_COMPONENT_BEGIN(spectrum)

// The panel's context menu.
enum MenuCommand { CommandFullScreen = 1, CommandPreferences };

inline std::vector<MenuItem> panelMenu(bool fullScreenOpen) {
    return {
        {.id = CommandFullScreen, .title = fullScreenOpen ? "Exit Full Screen" : "Full Screen"},
        {.kind = MenuItem::Kind::Separator},
        {.id = CommandPreferences, .title = "Preferences..."},
    };
}

JL_COMPONENT_END
