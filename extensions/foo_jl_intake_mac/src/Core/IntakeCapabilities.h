//
//  IntakeCapabilities.h
//  foo_jl_intake
//
//  Which commands a CLI accepts, from the `data` of `intake version --json`
//  (doc 03 v1.2, "Versioning").
//
//   - Contract v1.2 (CLI 0.3.0 and later): `data.commands` is an array of
//     the command names the CLI accepts, and it is the answer: a command is
//     supported when its word (cliCommandWord) is listed. Resume is
//     `execute`: a v1.2 CLI scopes `execute <ids> --resume` to the named
//     roots (the all-roots form is `execute --resume` without roots).
//   - Without a `commands` array (CLI 0.2.1 and older), the `cli` semver
//     decides (IntakeSemver): Reject from 0.2.0, per-root Resume from 0.2.1,
//     Income never (it is new in 0.3.0), Scan never (B12's automatic scan
//     runs only on a CLI that lists it). Every other command exists since
//     CLI 0.1.0. An unparseable `cli` never satisfies a minimum, so Reject
//     and Resume stay off. Tags and TagApply (contract v1.3) are never
//     offered without `commands`.
//  A `commands` member that is not an array counts as absent; entries that
//  are not strings are ignored.
//
//  Setup commands (contract v1.4, CLI 0.6.0; amendment 005): Init and
//  Doctor need `commands` and their word in it, with no semver fallback.
//  Bootstrap needs that and the feature `bootstrap-safe` in `features`
//  (an older CLI lists a `bootstrap` that is never run). `features` is read
//  like `commands`: an array of strings, anything else ignored; entries
//  that are not strings are skipped.
//
//  What CLI 0.5.0 changes in the replies and the behaviour of commands that
//  were there before (amendment 004, its component items) adds no command,
//  so the `cli` semver decides alone, whatever `commands` lists: from 0.5.0,
//  a pre-release of it not included (IntakeSemver). One check per item, so
//  a later change of the contract moves only one. A reply without the new
//  field still means "not given" (doc 03: new fields are optional).
//
//  The version gate (`schema == 1`) is a separate check (B2); this module
//  reads only `cli`, `commands` and `features`.
//
//  Thread-safety: pure functions, no shared state. parseCliVersionInfo
//  reads Foundation objects and adds its own autorelease pool.
//

#pragma once

#import <Foundation/Foundation.h>

#include <string>
#include <vector>

#include "IntakeCommandArgs.h"
#include "IntakeNames.h"

namespace intake JL_HIDDEN {

struct CliVersionInfo {
    std::string cli;                   // `cli`; empty when absent or not a string
    bool hasCommands = false;          // `commands` was an array (contract v1.2)
    std::vector<std::string> commands; // its string entries, in order
    bool hasFeatures = false;          // `features` was an array (contract v1.4)
    std::vector<std::string> features; // its string entries, in order
};

// The feature that lets a consumer run `bootstrap` (doc 03 v1.4).
inline constexpr const char *_Nonnull kFeatureBootstrapSafe = "bootstrap-safe";

// Reads `cli`, `commands` and `features` from the `data` of a version
// envelope. Anything but a dictionary gives an empty info.
CliVersionInfo parseCliVersionInfo(id _Nullable data);

// `features` lists `name`.
bool cliHasFeature(const CliVersionInfo &info, const std::string &name);

// Whether the CLI described by `info` accepts `command` (see above).
bool cliSupportsCommand(const CliVersionInfo &info, CliCommand command);

// --- CLI 0.5.0 (amendment 004) ---

// `gc --dry-run` lists the files it would dispose of (`paths`, 004.16).
bool cliListsGcPaths(const CliVersionInfo &info);
// `status` says why a root has no target and why it needs review
// (`placement_blocker`, `review_signals`; 004.20).
bool cliReportsBlockers(const CliVersionInfo &info);
// `scan` leaves archives for the next scan (`deferred`, 004.15).
bool cliDefersScans(const CliVersionInfo &info);
// `scan` rebuilds a `new` root whose files changed and lists it in
// `written` under its old id (004.18).
bool cliRebuildsGrownRoots(const CliVersionInfo &info);

} // namespace intake
