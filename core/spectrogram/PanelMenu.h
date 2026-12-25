#pragma once

#include "common/Input.h"

JL_COMPONENT_BEGIN(spectrogram)

// The panel's context menu.
enum MenuCommand { CommandFullScreen = 1, CommandFreeze, CommandClear, CommandPreferences };

inline std::vector<MenuItem> panelMenu(bool fullScreenOpen, bool frozen) {
    const MenuItem line{.kind = MenuItem::Kind::Separator};
    return {
        {.id = CommandFullScreen, .title = fullScreenOpen ? "Exit Full Screen" : "Full Screen"},
        line,
        {.id = CommandFreeze, .title = "Freeze", .checked = frozen},
        {.id = CommandClear, .title = "Clear"},
        line,
        {.id = CommandPreferences, .title = "Preferences..."},
    };
}

JL_COMPONENT_END
