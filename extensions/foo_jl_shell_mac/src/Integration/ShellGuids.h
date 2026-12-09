#pragma once

//
// ShellGuids.h
// foo_jl_shell
//

#include <foobar2000/SDK/foobar2000.h>

// FROZEN: foobar2000 stores layouts by element GUID; changing it makes the
// element vanish from saved layouts. Generated with uuidgen on 2026-11-04.
// Defined in Main.mm; JLShellHost.mm uses it to refuse hosting the shell
// inside itself.
extern const GUID g_guid_jl_shell_element;

// FROZEN: the Preferences page (Display > JL Shell). Generated with uuidgen
// on 2026-11-27. Defined in Main.mm; the shell's context menu opens it.
extern const GUID g_guid_jl_shell_prefs_page;
