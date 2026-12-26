//
//  IntakeGcPlan.h
//  foo_jl_intake
//
//  "Delete local copy…" as data (doc 04 v1.2 "Context actions"; doc 03 v1.3
//  `gc` semantics; PLAN.md B9, 3.8): the confirmation's text and the recheck
//  of the captured roots when it is confirmed. Pure: Integration
//  (IntakeActions.mm) reads the sidecars, runs the dry run, counts the
//  playlist rows and shows the alert.
//
//  What the confirmation lists, per root:
//   - gc's own list, with CLI 0.5.0 (IntakeCapabilities cliListsGcPaths):
//     the `paths` of `gc <ids> --dry-run`, as given (absolute, in the CLI's
//     namespace): every file gc would dispose of now. A shadow reads
//     "(lower-quality copy)", an artifact (cover, cue, log) "(other file)",
//     one with a destination "(moved to …)" (the component never passes
//     --relocate-dj, so none has);
//   - else the album's record: the sidecar files[], as root_path + "/" +
//     files[].path, shadows included (gc removes every local copy:
//     "shadows included: all local copies go", commands-p3.ts cmdGc). A
//     whole-folder root's other files are deleted too but are not in
//     files[]; the text says so in one line instead of listing them.
//  Up to 10 paths over all roots, then "and N more". A root with neither
//  list is named with the reason; Delete still runs gc on it (gc
//  re-verifies against the journal before it deletes anything).
//
//  Why a root is on its record although gc's list was asked for
//  (GcListState): the dry run did not answer within 10 s (the list may
//  still come while the sheet is open and then replaces this one), failed
//  as a whole, left this root out (an error of its own, or a row without
//  `paths`), or was not started because one for another album still runs
//  (gcDryRunUse). The text says which. The list is only what the user
//  reads: what is deleted is decided by recheckGcRoots, the guard below
//  and gc itself.
//
//  "Swap, then delete" is offered while playlist rows of these roots, in any
//  playlist, still point at their income paths and Swap can move every one
//  of them (GcIncomeRows::offerSwap). Rows Swap never moves (a quality
//  shadow, a file files[] does not list: no library copy) are named
//  instead, and rows whose mac-volume path could not be converted (a slow
//  volume) are named as not checked: "Swap, then delete" deletes nothing
//  while any is left. Rows under a share link off the share, or under a
//  link spelled in another letter case (B11), count as not checked too:
//  the text names both causes ("on a slow volume or under a share link").
//
//  Recheck on confirm (recheckGcRoots): the lane was free while the alert
//  was open, so every captured root must still be in the current snapshot,
//  placed, with placed.verified; the others are dropped with a reason each.
//  The permanent guard (IntakeActionTable gcEligibleRoots) applies after it
//  in requestForEntry, whatever this returns.
//
//  Thread-safety: pure functions.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <functional>
#include <string>
#include <utility>
#include <vector>

#include "intake/IntakeActionTable.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeMutationResult.h"
#include "common/Json.h"
#include "common/Path.h"
#include "intake/IntakeSwapPlanner.h"

JL_COMPONENT_BEGIN(intake)

// The playlist rows that still point at the income paths of the roots,
// across every playlist (IntakeActions counts them).
struct GcIncomeRows {
    size_t rows = 0;           // playlist entries on an income path of these roots
    size_t inFirst = 0;        // of them, in the playlist Delete was opened from
    size_t playlists = 0;      // playlists holding them
    size_t noLibraryCopy = 0;  // of them, entries Swap never moves (shadow, not in files[])
    size_t unchecked = 0;      // unknown: mac-volume entries whose path was not converted, and (B11) entries
                               // under a share link off the share (IntakeSwapPlanner censusEntry)
    // "Swap, then delete" can end in gc: income rows, and Swap moves each.
    bool offerSwap() const { return rows > 0 && noLibraryCopy == 0; }
    // No entry points at an income path, and none was left unchecked.
    bool clear() const { return rows == 0 && unchecked == 0; }
};

// What the dry run is called in errors and log lines ("gc dry run").
extern const char *const kGcDryRunName;

// One file of gc's own list (a `paths` entry of `gc --dry-run`).
struct GcListedFile {
    std::string path;  // as given
    std::string kind;  // "audio", "shadow", "artifact"; the vocabulary is open
    std::string to;    // where it goes instead of being deleted; empty: deleted
};

// One root of the confirmation.
struct GcConfirmRoot {
    ActionRoot root;
    bool filesKnown = false;     // its sidecar was read
    std::string filesError;      // why not, when !filesKnown
    bool wholeFolder = false;    // `.intake.json`: artifacts are deleted too
    std::vector<std::string> localPaths;  // root_path + "/" + files[].path, shadows included
    bool listed = false;                // gc's own list came: gcFiles is what is shown
    std::vector<GcListedFile> gcFiles;
    std::string listError;  // the dry run answered, but not for this root: why
};

// Where gc's own list stands for the confirmation as a whole.
enum class GcList {
    NotAsked,    // CLI 0.4.0 and older: the records, as always
    Replied,     // it answered: GcConfirmRoot::listed, or its listError
    Late,        // not yet, after the 10 s
    Failed,      // it answered for no root, with one reason (GcListState::error)
    OtherAlbum,  // not started: one for other roots is still running
};
struct GcListState {
    GcList list = GcList::NotAsked;
    std::string error;
};

// root_path + "/" + files[].path for every entry, shadows included.
std::vector<std::string> gcLocalPaths(const PlacedRootFiles &files, path::Style style = path::kNative);

// The confirmation for `roots` once their sidecars were read.
GcConfirmRoot gcConfirmRoot(const ActionRoot &root, const PlacedRootFiles *files, const std::string &error,
                            path::Style style = path::kNative);

// Puts the reply of `gc <ids> --dry-run` into `roots` (listed, gcFiles,
// listError, whatever they held before) and says how the whole went.
// `named`: the roots the call named, which may be more than these (a dry
// run still running from an earlier click); its errors are placed over
// them (IntakeMutationResult).
GcListState applyGcDryRun(std::vector<GcConfirmRoot> &roots, const std::vector<MutationRoot> &named,
                          const EnvelopeResult &reply, path::Style style = path::kNative);

// What a Delete of `ids` does about the dry run, given the ids of the one
// still running (empty: none): starts one, waits for that one (it covers
// every id), or goes without (GcList::OtherAlbum).
enum class GcDryRunUse { Start, Wait, Without };
GcDryRunUse gcDryRunUse(const std::vector<std::string> &ids, const std::vector<std::string> &running);

// The error of each root that has neither list, in order.
std::vector<std::string> gcUnreadErrors(const std::vector<GcConfirmRoot> &roots);

// Every file the confirmation lists for `roots`, in order, as it is shown
// (gc's own list with its marks, else the record's paths).
std::vector<std::string> gcAllPaths(const std::vector<GcConfirmRoot> &roots);

// "Delete the local copy of this album?" / "Delete the local copies of N
// albums?"
std::string gcConfirmTitle(size_t roots);

// The alert's text: up to `maxListed` paths, one per line, then "and N
// more"; why gc's own list is not the one shown, where it was asked for;
// the whole-folder note (roots shown from their record); the unreadable
// roots; the rows that still play these files ("in the active playlist" when all are in the playlist
// Delete was opened from, else "in N playlists"), those without a library
// copy, the unchecked ones; then that the library copies stay.
std::string gcConfirmText(const std::vector<GcConfirmRoot> &roots, const GcIncomeRows &income,
                          const GcListState &list = GcListState(), size_t maxListed = 10,
                          path::Style style = path::kNative);

// One line for logs: "N path(s): a | b | c (+K more); Swap, then
// delete offered (R income row(s)[ in P playlist(s)])", "...; Swap, then
// delete not offered (R income row(s), K without a library copy)" or
// "...; Swap, then delete not offered (no income row)", then
// "; U row(s) not checked (slow volume or share link)" when U > 0. Up to
// `maxListed` paths. Where gc's own list was asked for, the paths are
// followed by "; gc's list for K of N root(s)", or "; from the records:
// gc's list <is late, failed: <error>, was not asked for (a dry run of
// another album is running)>".
std::string gcConfirmSummary(const std::vector<GcConfirmRoot> &roots, const GcIncomeRows &income,
                             const GcListState &list = GcListState(), size_t maxListed = 3);

struct GcRecheck {
    std::vector<ActionRoot> keep;                             // still placed and verified
    std::vector<std::pair<std::string, std::string>> dropped; // id -> why
};

// See the top of this file. `lookup` gives the current record for an id
// (nullptr: no longer listed).
GcRecheck recheckGcRoots(const std::vector<ActionRoot> &roots,
                         const std::function<const IntakeRecord *(const std::string &id)> &lookup);

JL_COMPONENT_END
