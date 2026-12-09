//
//  ShellDependency.h
//  foo_simplaylist_mac
//
//  JL Shell as the dependency of Preferences' Try JL Shell card (p9-design P9-10, P9-D20, docs/jl-dependency.md step 3),
//  installed together with Album Art and Playback Controls, the two suite components the shell's default layout needs
//  (P14): one JLDependencyManager for the set, which the card's install gate (JLDependencyGate) shows when any member is
//  missing or older than its minimum version (Core/ShellDependencyRules.h's kShellSet), while the set is installed,
//  waiting for a restart, failed, or while another component installs.
//
//  The manager is a SimPlaylist subclass of jl_dependency's JLDependencyManager: the shared gate reads only the
//  manager's public properties and calls only its public methods, and the subclass overrides all of them, so the gate
//  shows the set's flow unchanged while shared/jl_dependency stays byte for byte origin/main's (P9-D16). One click looks
//  up each member's release, asks once, installs them one after another with one JLComponentInstaller each, and asks
//  once to restart; that restart can also switch the window to JL Shell where the card would offer the switch (P17).
//  After the restart a resume note (jl.dependency.simplaylist_set) lets the gate say what was installed, or which
//  member foobar2000 did not load.
//
//  Network only through jl_dependency's installer, and only after the user clicks Install in the gate: an ephemeral
//  NSURLSession to GitHub's API and the release's download hosts, off the main thread, with no SDK call on that path.
//  Opening the card only reads: the gate's refresh reads the loaded components' versions, the installed bundles'
//  versions, and opens the install lock read-only.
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

// The manager for the set, made once: JL Shell (tags shell-v<version>, asset foo_jl_shell.fb2k-component), Album Art
// (albumart-v, foo_jl_album_art.fb2k-component) and Playback Controls (playback-controls-v,
// foo_jl_playback_controls.fb2k-component), all in the suite's repository, each with its minimum version. A member counts
// as loaded and new enough by Core/ShellDependencyRules.h's shellSetMemberAvailable: the shell by jl_shell resolving,
// the others by their componentversion entry, the version the loaded one or, unreadable, the one on disk. After an
// install the restart reopens SimPlaylist's page. Should jl_dependency's manager ever lose the initializer the subclass
// needs, it is jl_dependency's own manager for JL Shell alone, as before P14, and the console says so. Main thread.
JLDependencyManager *simplaylistShellDependency(void);

// At launch, from initquit::on_init (docs/jl-dependency.md step 5): every member's installer removes bundles an earlier
// install set aside, if there are any; then the set's resume note is read (one config read), deleted, and acted on when
// fresh: once the main window is up, each member it lists is checked loaded and SimPlaylist's page reopens. Nothing of
// the shell trial runs here (P9-D17).
void simplaylistResumeShellDependency(void);

NS_ASSUME_NONNULL_END
