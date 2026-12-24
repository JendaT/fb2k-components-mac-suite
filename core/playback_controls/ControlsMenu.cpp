#include "playback_controls/ControlsMenu.h"

JL_COMPONENT_BEGIN(playback_controls)

std::vector<MenuItem> controlsMenu(bool editing, DisplayMode mode) {
    MenuItem edit, separator, modes, full, compact;
    edit.id = MenuToggleEditing;
    edit.title = editing ? "Done Editing" : "Edit Layout";
    separator.kind = MenuItem::Kind::Separator;
    full.id = MenuFull;
    full.title = "Full";
    full.checked = mode == DisplayMode::Full;
    compact.id = MenuCompact;
    compact.title = "Compact";
    compact.checked = mode == DisplayMode::Compact;
    modes.kind = MenuItem::Kind::Submenu;
    modes.title = "Display Mode";
    modes.children = {full, compact};
    return {edit, separator, modes};
}

JL_COMPONENT_END
