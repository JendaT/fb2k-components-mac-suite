//
//  ShellDependencyRules.h
//  foo_simplaylist_mac
//
//  JL Shell as a jl_dependency dependency of the Try JL Shell card (p9-design P9-10, P9-D20, corrections N10 and N14):
//  what its releases are called, the oldest version the card installs, and when the shell counts as installed and loaded.
//  Integration/ShellDependency.mm hands these to the shared JLDependencyManager.
//
//  Releases (release_component.sh, p9-design section 5): tag shell-v<version>, asset foo_jl_shell.fb2k-component, both in
//  the suite's one repository, with a SHA256SUMS asset beside them; jl_dependency refuses a release without one.
//
//  kShellMinVersion is the shell's first release (p9-design section 12, question 5). No shell release exists yet, so it
//  is the version the design names as the example; it must be set to the real first release before that release is
//  checked from the card.
//
//  The shared core, shared/jl_dependency/jl_dependency_core.h, is included under hidden visibility (N10), after the
//  standard headers it uses, and the functions here with it, so none of its inline functions, and nothing naming its
//  types, is exported from this bundle.
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/ShellDependencyTests.mm.
//

#pragma once

#include "ShellTrial.h"

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <optional>
#include <sstream>
#include <string>
#include <vector>

// The shared core and the functions below that take its types are hidden alike, so no symbol naming jl_dep is exported.
#pragma GCC visibility push(hidden)
#include "../../../../shared/jl_dependency/jl_dependency_core.h"

namespace simplaylist {

inline constexpr const char *kShellDisplayName = "JL Shell";
inline constexpr const char *kShellReleaseTagPrefix = "shell-v";
inline constexpr const char *kShellReleaseAsset = "foo_jl_shell.fb2k-component";
inline constexpr const char *kShellMinVersion = "0.2.0";
inline constexpr const char *kShellRepository = "JendaT/fb2k-components-mac-suite";
inline constexpr const char *kShellDependentName = "SimPlaylist";

// jl_dependency's serviceAvailable for the shell (P9-10, N14): jl_shell resolves and, when the loaded version can be read
// through componentversion (ShellTrial.h's shellVersionFrom), it is at least kShellMinVersion. The gate's state is
// Available as soon as this says so, before it compares any version (jl_dependency_core.h, gateState), so the version
// has to be checked here. A version that can't be read, or doesn't parse as X.Y.Z, is unknown, and then jl_shell
// resolving is enough: the gate never waits at "restart" for a version it can't read.
inline bool shellServiceAvailable(bool shellResolves, const std::optional<std::string> &loadedVersion) {
    if (!shellResolves) return false;
    if (!loadedVersion) return true;
    const jl_dep::Version loaded = jl_dep::parseVersion(*loadedVersion);
    if (!loaded.valid) return true;
    return jl_dep::compare(loaded, jl_dep::parseVersion(kShellMinVersion)) >= 0;
}

// The newest published shell release among GitHub's releases, as JLComponentInstaller's lookup picks it: a shell-v tag,
// no draft or prerelease, the package and SHA256SUMS each at the release's own download URL.
inline jl_dep::Pick pickShellRelease(const std::vector<jl_dep::Release> &releases) {
    return jl_dep::pickRelease(releases, kShellRepository, kShellReleaseTagPrefix, kShellReleaseAsset);
}

// Whether a picked release may be installed: the lookup refuses one older than the minimum version (JLComponentInstaller,
// findRelease, with the descriptor's minVersion).
inline bool shellReleaseMeetsMinimum(const jl_dep::Pick &pick) {
    return pick.found && jl_dep::compare(pick.version, jl_dep::parseVersion(kShellMinVersion)) >= 0;
}

}  // namespace simplaylist

#pragma GCC visibility pop
