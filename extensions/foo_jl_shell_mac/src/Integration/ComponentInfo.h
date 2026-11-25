#pragma once

//
// Names this component is known by: the About text and the layout element's
// match_name read them from here.
//
// Prototype: the version lives here until the shell is registered in
// shared/version.h with Scripts/new-component.sh. generate_xcode_project.rb
// reads SHELL_VERSION from this file.
//

#define SHELL_VERSION "0.1.3"

#define JL_COMPONENT_FILE "foo_jl_shell"
#define JL_COMPONENT_VERSION SHELL_VERSION
#define JL_LAYOUT_NAME "jl_shell"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "JL Shell", "jl-shell", "foo_jl_shell"
#define JL_LAYOUT_PARAMETERS \
    "mode=window|tabs titles=<label,label,...> " \
    "sidebar=<element|none> pages=<element,element,...> inspector=<element|none> " \
    "controls=<element|none> seekbar=<element|none> chrome=standard|fullbleed meter=1|0"
#define JL_PREFERENCES_PATH "none"

#include "../../../../shared/component_info.h"
