//
//  IntakeTagAddress.h
//  foo_jl_intake
//
//  How the tag review addresses a release and how long its calls may run
//  (tag plan Part 1 "Where it is offered", "CLI calls"; doc 03 v1.3
//  "Timeouts", amendment 004.2 and 004.13). Pure: no filesystem access, no
//  SDK.
//
//  Budgets:
//   - Every read (`tags`, `tag-apply --dry-run`) is killed at 5 min
//     (KillAtBudget, CliRunOptions::limits). Doc 03 lets a consumer kill an
//     offline call by sidecar at 60 s; the component does not, because an
//     offline read of a large album on the NAS can pass 60 s, and Preview
//     and Pick all better would then fail every time on such an album.
//   - The 60 s is a report only: an offline call by an id the current
//     `status` lists (its sidecar exists) still running at 60 s makes the
//     window say so. A release found through the journal (an id `status`
//     no longer lists) or by `--release-dir` has its audio hashed even
//     offline, and an online call may run a MusicBrainz lookup: no 60 s
//     line for them.
//   - A real `tag-apply` (TagWrite) is reported at 10 s and never killed;
//     its status bar entry ends at 30 min (the call still holds the lane).
//
//  The release dir (`--release-dir`, Find intake record for this folder…):
//  a library folder as the Mac sees it, mapped into the CLI's namespace,
//  which matches it NFC against the journal's paths and resolves no
//  symlinks (releaseDirForCli):
//   1. lexical clean and NFC (IntakePath; file:// stripped);
//   2. a share link (B11) it lies under, the longest first, byte for byte:
//      the link becomes its target (LinkEntry::rawTarget);
//   3. a second mount of an SMB share ("/Volumes/<share>-1", the suffix
//      macOS gives a second mount): the path moves to the share's first
//      mount point (the suffix dropped) when that point is not mounted, or
//      is mounted from the same share (smbShareKey). A mount point named
//      like its share ("music-1" for //host/music-1) is not a second mount.
//      The mount point part is matched ignoring ASCII case, as volume names
//      are;
//   4. the library prefix pair backwards: under swap_prefix_to (the Mac
//      side, put through step 3 too) it becomes swap_prefix_from (the
//      NAS side) plus the rest; outside the pair it stays as it is (the CLI
//      may report Mac paths itself);
//   5. refused when it is at or under an income folder (whole components),
//      or when it is the root folder. Both sides are compared before and
//      after steps 2-4 (an income folder on the share may be spelled on
//      either side of the pair), so a folder the CLI would refuse with
//      E_BAD_ARGS is never sent.
//  The income folders go to CliRequest::incomeFolders in the same forms
//  (incomeGuardFolders), so IntakeCommandArgs checks them again before
//  anything is spawned.
//
//  Find intake record for this folder… (findRecordOffered): offered for a
//  folder outside every income folder; with a usable prefix pair only
//  under its library side (swap_prefix_to), so it does not show on every
//  folder of the Mac. One helper, so a later change can switch the rule to
//  tier roots or share links (the prefix pair may go away).
//
//  Thread-safety: pure functions.
//

#pragma once

#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "IntakeCommandArgs.h"
#include "IntakeMountAliases.h"
#include "IntakeProcess.h"
#include "IntakeSwapPlanner.h"  // LibraryPrefix

namespace intake {

// --- budgets ---

inline constexpr double kTagReadBudgetSeconds = 5.0 * 60.0;   // every read: killed here
inline constexpr double kTagReportSeconds = 60.0;             // offline by a listed id: the window's line
inline constexpr double kTagWriteReportSeconds = 10.0;        // TagWrite: one Info line, not stopped
inline constexpr double kTagWriteDeadlineSeconds = 30.0 * 60; // TagWrite: the status bar entry ends

// `base` with the budget of `request`: 5 min for a read (tags, tag-apply
// --dry-run), 10 s (the report) for a real tag-apply; any other command
// keeps `base`.
ProcessLimits tagCallLimits(const CliRequest &request, ProcessLimits base = ProcessLimits());

// When the window adds "Reading the files is taking longer than usual;
// still waiting (up to 5 min)": kTagReportSeconds for an offline read
// (`tags --offline`, `tag-apply --dry-run --offline`) by an id the current
// `status` lists (`idListedByStatus`), 0 (never) otherwise.
double tagReportSeconds(const CliRequest &request, bool idListedByStatus);

// --- the release dir ---

// What maps a Mac folder into the CLI's namespace (see the top of this
// file).
struct CliPathMapping {
    LibraryPrefix prefix;                          // swap_prefix_from (CLI) / swap_prefix_to (Mac)
    std::vector<MountEntry> mounts;                // the mount table
    std::vector<MountAliases::LinkEntry> links;    // the share links the alias table maps
};

enum class ReleaseDirStatus {
    Ok,       // `dir` is the folder in the CLI's namespace
    Unusable, // empty, relative, another scheme, or the root folder
    InIncome, // at or under an income folder
};

struct ReleaseDirResult {
    ReleaseDirStatus status = ReleaseDirStatus::Unusable;
    std::string dir;  // Ok: absolute, lexically clean, NFC
    std::string why;  // otherwise: one line for the log
};

// Steps 1-5 above. `incomeFolders` as incomeGuardFolders returns them.
ReleaseDirResult releaseDirForCli(std::string_view localDir, const CliPathMapping &mapping,
                                  const std::vector<std::string> &incomeFolders);

// The income folders (from `income --json`, and any the caller adds) in
// the forms CliRequest::incomeFolders takes: each lexically clean and NFC,
// then also put through steps 2-4, each form once; entries that are not
// absolute paths are dropped.
std::vector<std::string> incomeGuardFolders(const std::vector<std::string> &folders, const CliPathMapping &mapping);

// --- Find intake record for this folder… ---

// See the top of this file. `folder` is a native path (or file://);
// `incomeFolders` the income folders as the CLI or the preferences spell
// them; `aliases` (optional) rewrites every side through the mount aliases
// before comparing, so a second mount of the share counts as the same
// place.
bool findRecordOffered(std::string_view folder, const LibraryPrefix &prefix,
                       const std::vector<std::string> &incomeFolders, const MountAliases *aliases = nullptr);

// The album folder of the selected files (native paths): their common
// folder when every file sits in it, or in a disc folder of it ("CD1",
// "CD 2", "Disc 1", "Disk02", either case, at most 2 digits); "" when they
// span two albums, or a path is not absolute.
std::string tagAlbumFolder(const std::vector<std::string> &files);

} // namespace intake
