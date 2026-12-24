#pragma once
#include "common/Input.h"

JL_COMPONENT_BEGIN(playback_controls)

// The numbers are those in the saved display_mode.
enum class DisplayMode : std::int64_t { Full = 0, Compact = 1 };

enum MenuCommand { MenuToggleEditing = 1, MenuFull, MenuCompact };

// The classic view's context menu. A display mode of another number has no check mark.
std::vector<MenuItem> controlsMenu(bool editing, DisplayMode mode);

JL_COMPONENT_END
