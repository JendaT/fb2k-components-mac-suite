#pragma once

//
// Names this component is known by: the About text and the layout element's
// match_name read them from here.
//

#include "../../../../shared/version.h"

#define JL_COMPONENT_FILE "foo_jl_shell"
#define JL_COMPONENT_VERSION SHELL_VERSION
#define JL_LAYOUT_NAME "jl_shell"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "JL Shell", "jl-shell", "foo_jl_shell"
#define JL_LAYOUT_PARAMETERS \
    "mode=window|tabs titles=<label,label,...> " \
    "sidebar=<element|none> pages=<element,element,...> inspector=<element,element,...|none> " \
    "controls=<element|none> seekbar=<element|none> " \
    "sidebar_drawer=<element,...|none> inspector_drawer=<element,...|none> meter=1|0"
#define JL_PREFERENCES_PATH "Display > JL Shell"

#include "../../../../shared/component_info.h"
