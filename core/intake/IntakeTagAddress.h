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
//   4. refused when it is at or under an income folder (whole components),
//      or when it is the root folder. Both sides are compared before and
//      after steps 2 and 3, so a folder the CLI would refuse with E_BAD_ARGS
//      is never sent.
//  The income folders go to CliRequest::incomeFolders in the same forms
//  (incomeGuardFolders), so IntakeCommandArgs checks them again before
//  anything is spawned.
//
//  On Windows (path::Style::Windows) the folders are drive and share paths,
//  compared as IntakePath's keys and given to the CLI with "\". Step 3 is the
//  Mac's. A drive letter can stand for a share ("Z:\" for "\\nas\music"):
//  whoever fills CliPathMapping there names each such drive in `links`, or a
//  folder in an income folder of the other spelling is not refused.
//  Not decided for Windows:
//   - whether step 4 ignores case. "D:\music\income" is not refused for
//     "D:\Music\Income" today, though Windows usually takes them for one.
//   - whether the CLI gets the folder in NFC. It may also open the folder, to
//     hash its audio, and NTFS does not find a decomposed name by its NFC form.
//
//  Find intake record for this folder… (findRecordOffered): offered for
//  every folder outside the income folders. One helper, so a later change
//  can switch the rule to tier roots or share links.
//
//  Thread-safety: pure functions.
//

#pragma once

#include "common/Base.h"

#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeProcessTypes.h"

JL_COMPONENT_BEGIN(intake)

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
    std::vector<MountEntry> mounts;                // the mount table
    std::vector<MountAliases::LinkEntry> links;    // the share links the alias table maps
};

enum class ReleaseDirStatus {
    Ok,       // `dir` is the folder in the CLI's namespace
    Unusable, // empty, relative, another scheme, or the root folder "/"
    InIncome, // at or under an income folder
};

struct ReleaseDirResult {
    ReleaseDirStatus status = ReleaseDirStatus::Unusable;
    std::string dir;  // Ok: absolute, lexically clean, NFC
    std::string why;  // otherwise: one line for the log
};

// Steps 1-4 above. `incomeFolders` as incomeGuardFolders returns them.
ReleaseDirResult releaseDirForCli(std::string_view localDir, const CliPathMapping &mapping,
                                  const std::vector<std::string> &incomeFolders,
                                  path::Style style = path::kNative);

// The income folders (from `income --json`, and any the caller adds) in
// the forms CliRequest::incomeFolders takes: each lexically clean and NFC,
// then also put through steps 2 and 3, each form once; entries that are not
// absolute paths are dropped.
std::vector<std::string> incomeGuardFolders(const std::vector<std::string> &folders, const CliPathMapping &mapping,
                                            path::Style style = path::kNative);

// --- Find intake record for this folder… ---

// See the top of this file. `folder` is a native path (or file://);
// `incomeFolders` the income folders as the CLI or the preferences spell
// them; `aliases` (optional) rewrites both sides through the mount aliases
// before comparing, so a second mount of the share counts as the same
// place.
bool findRecordOffered(std::string_view folder, const std::vector<std::string> &incomeFolders,
                       const MountAliases *aliases = nullptr, path::Style style = path::kNative);

// The album folder of the selected files (native paths): their common
// folder when every file sits in it, or in a disc folder of it ("CD1",
// "CD 2", "Disc 1", "Disk02", either case, at most 2 digits); "" when they
// span two albums, or a path is not absolute.
std::string tagAlbumFolder(const std::vector<std::string> &files, path::Style style = path::kNative);

JL_COMPONENT_END
