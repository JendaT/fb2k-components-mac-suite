//
//  ShellGuids.h
//  foo_jl_shell
//

#pragma once

#include <SDK/foobar2000.h>

#include "common/Base.h"

JL_COMPONENT_BEGIN(shell)

// FROZEN: foobar2000 stores layouts by element GUID; changing it makes the
// element vanish from saved layouts. Generated with uuidgen on 2026-11-04.
// The shell also uses it to refuse hosting itself.
extern const GUID kShellElementGuid;

// FROZEN: the Preferences page (Display > JL Shell). Generated with uuidgen
// on 2026-11-27. The shell's context menu opens it.
extern const GUID kShellPrefsPageGuid;

JL_COMPONENT_END
