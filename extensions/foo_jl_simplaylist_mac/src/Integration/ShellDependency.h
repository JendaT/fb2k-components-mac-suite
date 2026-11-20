//
//  ShellDependency.h
//  foo_simplaylist_mac
//
//  JL Shell as the dependency of Preferences' Try JL Shell card (p9-design P9-10, P9-D20, docs/jl-dependency.md step 3):
//  the one shared JLDependencyManager for foo_jl_shell, which the card's install gate (JLDependencyGate) shows when the
//  shell is missing, older than Core/ShellDependencyRules.h's kShellMinVersion, being installed, waiting for a restart,
//  failed, or being installed from another component.
//
//  Network only through jl_dependency, and only after the user clicks Install in the gate: an ephemeral NSURLSession to
//  GitHub's API and the release's download hosts, off the main thread, with no SDK call on that path. Opening the card
//  only reads: the gate's refresh reads the installed bundle's version and opens the install lock read-only.
//
//  The jl_dependency headers come in under hidden visibility (N10), after the system headers they use.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>

#include <vector>

#include "JLDependencyPrefix.h"

#pragma GCC visibility push(hidden)
#import "../../../../shared/jl_dependency/JLDependencyGate.h"
#pragma GCC visibility pop

NS_ASSUME_NONNULL_BEGIN

// The manager for JL Shell, made once: component foo_jl_shell, tags shell-v<version>, asset foo_jl_shell.fb2k-component,
// the suite's repository, kShellMinVersion; serviceAvailable is jl_shell resolving with a loaded version, when one can be
// read, of at least kShellMinVersion (Core/ShellDependencyRules.h's shellServiceAvailable); after an install the restart
// reopens SimPlaylist's page; no feature to switch on. Main thread.
JLDependencyManager *simplaylistShellDependency(void);

// At launch, from initquit::on_init (docs/jl-dependency.md step 5): jl_dependency's resumeAfterLaunch for JL Shell. It
// reads the resume note (one config read) and acts only on one SimPlaylist wrote for JL Shell; it removes bundles an
// earlier install set aside, if there are any. Nothing of the shell trial runs here (P9-D17).
void simplaylistResumeShellDependency(void);

NS_ASSUME_NONNULL_END
