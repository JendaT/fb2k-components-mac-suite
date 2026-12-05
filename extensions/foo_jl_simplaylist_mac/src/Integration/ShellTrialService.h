//
//  ShellTrialService.h
//  foo_simplaylist_mac
//
//  The host's side of the shell trial (p9-design P9-9, P9-D19, D347, correction N14): the profile folder the trial's
//  files live in, which of the shell's default panels resolve, whether JL Shell itself resolves, its loaded version, the
//  loaded components' versions (Try JL Shell's set, P14), and the restart that makes a switch, a restore or an install
//  take effect.
//
//  The SDK has no layout call: ui_element_mac has only instantiate, match_name, get_name and get_guid
//  (ui_element_mac.h:10-16). So a switch is a file (Core/ShellTrialFiles.h) plus a restart.
//
//  Nothing here runs at launch. Preferences' Try JL Shell card (P9-10) calls it when the page opens, to read the mode
//  (reading only), and from its buttons; the sandbox's shell_trial trial (P9-9b) calls it too. Main thread only.
//

#pragma once

#include "../Core/ShellTrial.h"
#include "../Core/ShellTrialFiles.h"

#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

// The foobar2000 profile folder as a plain path: core_api::get_profile_path() with its file:// taken off, as
// LayoutCache does. Empty when the profile isn't a file:// URL, which the trial can't write to.
std::string shellTrialProfileDirectory();

// The trial's files in that folder. With no local profile their mode is Error, and every switch and restore refuses.
// Their switchToShell and restoreLayout outcomes reach the caller as they are: a Back whose state.txt couldn't be
// removed is RecordNotRemoved, never Done, for the card to say so (N17; the card shows it).
ShellTrialFiles shellTrialFiles();

// Whether a ui_element_mac answers to `name`.
bool elementResolves(const char *name);

// Whether a ui_element_mac answers to jl_shell.
bool shellElementResolves();

// The shell's default panels, each by whether a ui_element_mac answers to its layout name (the sandbox reports them).
ShellElements resolvedShellElements();

// The line a switch writes now: `jl_shell` alone (D347), so nothing is looked up for it.
inline std::string shellTrialLayoutLine() { return shellLayoutLine(ShellElements{}); }

// The loaded JL Shell's version, read through componentversion (N14). No match, or an empty version, is unknown:
// what the host reports as a component's file name on the Mac is unverified, and whatever goes by the version falls
// back to shellElementResolves() alone, so nothing waits on a version it can't read.
std::optional<std::string> loadedShellVersion();

// Every loaded component's componentversion entry, its file name and version (P14: Try JL Shell's set reads each
// member's from them, Core/ShellTrial.h's componentVersionFrom). One component that throws costs only its own entry.
std::vector<ComponentVersionEntry> loadedComponentVersions();

// P9-D19: foobar2000's own restart command, standard_commands::main_restart(). It returns whether the command resolved
// and ran, not whether the restart happened; on false the caller asks the user to quit and reopen. There is no
// /usr/bin/open fallback, which could start the daily instance from a sandboxed one. In probe builds nothing restarts:
// the call is only counted, and returns true.
bool restartForShellTrial();

#if SIMPLAYLIST_PROBE
// How many times restartForShellTrial() was called in this process (probe builds only, where that is all it does).
int shellTrialRestartsRecorded();

// The SHA-256 of the host's Mac.UI.layoutID setting, read with configStore::getConfigString and never written;
// nullopt when it isn't set or the store can't be read. Its role is unverified (p9-design section 10, item 2).
std::optional<std::string> shellTrialLayoutIdSha256();
#endif

}  // namespace simplaylist
