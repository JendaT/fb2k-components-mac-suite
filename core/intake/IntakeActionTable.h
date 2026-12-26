//
//  IntakeActionTable.h
//  foo_jl_intake
//
//  The context menu as data (doc 04 v1.2 "Context actions"; PLAN.md B6,
//  risks 3a and 6). SDK-free: Integration maps the selected rows to records
//  (the same per-row pipeline as decorate), builds the table here, turns it
//  into a flat jl_context_action list and keeps it until the host invokes
//  an item: `action_id` indexes this table (encodeActionId), so a state
//  change between the menu and the click can never retarget an item.
//
//  Selection -> roots: the rows' records, deduplicated by id, in selection
//  order (selectionRoots). B9: rows that map to no root by their path but
//  are a placed root's library copy (the library index, IntakeView
//  libraryRecordFor: rows already swapped; tag plan step 7: a gc_done
//  root's too) add that root as a library root (libraryRoots of
//  buildActionTable) unless it is already selected by an income row. m
//  counts both kinds; library roots qualify for Delete local copy… and Edit
//  library tags… only.
//
//  Enable rule (doc 03 v1.2 "Legal source statuses", narrowed by doc 04):
//
//    Action                        enabled on roots in
//    Propose                       resolved
//    Assign to X (<= 4)            one root selected: new, resolved, proposed,
//                                  approved, with a `ranked` entry other than
//                                  the target (alternates from `ranked` only)
//    Assign to other collection…   new, resolved, proposed, approved
//    Approve                       proposed, target_path not null
//    Reject…                       new, resolved, proposed, approved; only
//                                  listed when the CLI has `reject`
//    Execute placement…            approved, target_path not null
//    Resume placement              placing, no live run on it; only listed
//                                  when the CLI resumes by id
//                                  (cliSupportsCommand: 0.2.1 or later)
//    Swap to library paths         placed with placed.verified (income
//                                  rows only: a playlist operation)
//    Delete local copy…            placed with placed.verified, by income
//                                  path or through the library index (never
//                                  rejected, never a root that is not placed)
//
//  With CLI 0.5.0 (cliReportsBlockers) Propose and both Assigns leave out a
//  root whose placement_blocker is `tier_reject`: no collection can take an
//  album of that quality. Reject stays.
//  An unknown target_path (CLI before 0.3.0) does not block Approve or
//  Execute: the CLI's own refusal is shown instead (doc 04 v1.2).
//
//  Table rules:
//   - No CLI path: no items at all.
//   - Otherwise "Refresh intake status" is always the last item, enabled.
//   - An inert view, or a selection that maps to no root: Refresh only.
//   - Every exposed action is listed (Assign to X only for one selected
//     root with alternates); it is enabled when at least one selected root
//     qualifies, runs on those roots only, and its title carries "(n of m)"
//     when 0 < n < m. Roots go by id: no entry ever runs with zero ids, and
//     no all-roots form exists here (IntakeCommandArgs refuses both too).
//   - Mutating items are disabled while the mutation lane is busy, with
//     " (execute running)" while an execute holds it, " (scan running)"
//     while B12's background scan does and " (tag write running)" while a
//     real tag-apply does (" (tag write running 30+ min, pid N)" once its
//     status bar entry has passed its 30 min deadline). Swap runs no CLI
//     command (it edits the playlist; files untouched), so it stays enabled
//     and unlabelled while the lane is busy, an execute or a scan included.
//     The three tag review items (amendment 004) open a window, which only
//     reads: they are not mutating either, and a busy lane neither disables
//     nor labels them (the window's Apply checks the lane).
//   - Title: base, " (n of m)", " (execute running)" or " (scan running)",
//     then "…" when the action asks first (actionAsksFirst):
//     "Reject (4 of 5)…".
//   - Order: the fixed doc 04 order (kOrder), Refresh last, except that
//     "Assign to other collection…" is the first item when the review rule
//     (IntakeReviewRule, amber) fires on a selected root it runs on (doc 04
//     v1.2: "first when amber"; PLAN.md B7, REQ-31).
//  Quick assign ("Assign to X", B7): one entry per alternate (at most 4),
//  only for exactly one selected root; the entry carries its collection,
//  so the click runs `assign <id> --collection X --by user` with the name
//  the menu showed. None when the selection is incomplete (rows the menu
//  could not map may be other roots, so m is only a lower bound).
//  The menu shows menuActions(): Propose, Assign to X, Assign to other
//  collection…, Approve, Reject…, Execute placement…, Resume placement
//  (B8), Swap to library paths and Delete local copy… (B9), the tag review
//  items (amendment 004) and Refresh. b6Actions() is the B6 subset, kept
//  for tests.
//  Tag review items (tag plan "Where it is offered"), only while the CLI
//  lists both `tags` and `tag-apply`, after Delete local copy…:
//   - Review tags… and Edit library tags… are listed only when a selected
//     root qualifies (rootQualifies), enabled for a selection of one root
//     (m == 1); a selection of more roots shows them disabled with
//     " (one album at a time)". Never "(n of m)", never a lane suffix.
//   - Find intake record for this folder… is listed, enabled, when no row
//     maps to a root and the caller passes the rows' album folder
//     (`recordFolder`: IntakeTagAddress tagAlbumFolder, then
//     findRecordOffered); the entry carries the folder.
//
//  The gc guard (PERMANENT, PLAN.md 3.8: stays after CR-004.14): a gc
//  request only ever names roots whose captured status is placed with
//  placed.verified (doc 04 v1.2's enable rule for Delete), each once
//  (gcEligibleRoots, applied by requestForEntry whatever the entry holds),
//  and none at all is refused (as IntakeCommandArgs refuses a mutating call
//  with no ids); there is no all-roots form (`gc --all`, a bare `gc`).
//
//  Thread-safety: pure functions.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeCliRequest.h"
#include "intake/IntakeStatusModel.h"

JL_COMPONENT_BEGIN(intake)

enum class IntakeAction : uint8_t {
    Propose,
    AssignTo,
    AssignOther,
    Approve,
    Reject,
    Execute,
    Resume,
    Swap,
    DeleteLocal,
    // Tag review (amendment 004): each opens the tag review window.
    ReviewTags,       // income roots before placement
    EditLibraryTags,  // placed roots (their library copies)
    FindIntakeRecord, // a library folder that maps to no root
    Refresh,
};

// "propose", "assign", "assign-other", "approve", "reject", "execute",
// "resume", "swap", "delete-local", "review-tags", "edit-library-tags",
// "find-intake-record", "refresh".
const char *actionName(IntakeAction action);

// True for the actions that run a mutating CLI call through the lane:
// every action but Swap (a playlist operation), the three tag review items
// (opening the window only reads) and Refresh.
bool actionIsMutating(IntakeAction action);

// The CLI command a mutating action runs; false for Swap, the tag review
// items (the window runs its own calls) and Refresh.
bool actionCommand(IntakeAction action, CliCommand &out);

// "Propose", "Assign to <collection>", "Reject", ...: the title without
// "(n of m)" or an ellipsis.
std::string actionBaseTitle(IntakeAction action, const std::string &collection = std::string());

// The actions the context menu shows (Propose, Assign to X, Assign to
// other collection…, Approve, Reject…, Execute placement…, Resume
// placement, Swap to library paths, Delete local copy…, Refresh).
const std::vector<IntakeAction> &menuActions();

// The B6 subset (Propose, Approve, Reject…, Refresh).
const std::vector<IntakeAction> &b6Actions();

struct ActionContext {
    bool cliConfigured = false; // there is a CLI to run (IntakeCliChoice)
    bool inert = false;         // the view is inert (doc 03 "Inert state")
    CliVersionInfo cli;         // the last passing `version` (feature detection)
    bool laneBusy = false;
    bool executeRunning = false;           // the lane holder is an execute or resume
    bool scanRunning = false;              // the lane holder is B12's background scan
    bool tagWriteRunning = false;          // the lane holder is a real tag-apply
    bool bootstrapRunning = false;         // the lane holder is the setup sheet's bootstrap
    // A tag write past its status bar deadline (30 min): its pid, for the
    // suffix " (tag write running 30+ min, pid N)"; 0 otherwise.
    int stuckTagWritePid = 0;
    std::vector<std::string> liveRunIds;   // roots of a live execute or resume run (B8)
    bool confirmReject = true;             // confirm_reject: Reject asks first
    bool confirmGc = true;                 // confirm_gc (B9): Delete local copy asks first
    // Some selected rows were left unmapped (NativePathMenuBudget): they
    // may be roots, so m is only a lower bound.
    bool selectionIncomplete = false;
};

// Choosing the action opens a dialog first, so its title ends in an
// ellipsis (U+2026, the last character, after any "(n of m)"): Assign to
// other collection (the picker), Execute placement (always asks), Reject
// while confirm_reject is on, Delete local copy while confirm_gc is on, and
// the three tag review items (the window).
bool actionAsksFirst(IntakeAction action, const ActionContext &context);

// The per-root half of the enable rule (selection size and lane aside).
// The tag review items need a CLI that lists both `tags` and `tag-apply`:
// Review tags on resolved, proposed and approved roots, Edit library tags
// on placed roots with placed.verified and on gc_done roots with a placed
// block (tag plan step 7); Find intake record never qualifies a root (it
// is for folders that map to none).
bool rootQualifies(IntakeAction action, const IntakeRecord &record, const ActionContext &context);

// Both tag commands are listed by the CLI (amendment 004: the items show
// only then).
bool cliHasTagCommands(const CliVersionInfo &cli);

// The alternates for "Assign to X": `ranked` minus the target, in order,
// each once, at most `limit`. None when `ranked` is absent or empty (no
// sidecar fallback, doc 04 v1.2).
inline constexpr size_t kMaxAssignAlternates = 4;
std::vector<std::string> assignAlternates(const IntakeRecord &record, size_t limit = kMaxAssignAlternates);

// "Assign to other collection…" goes first: the review rule fires on one of
// `roots` that the action runs on.
bool assignOtherFirst(const std::vector<const IntakeRecord *> &roots, const ActionContext &context);

// A root as the table captured it: enough to run, label and report.
struct ActionRoot {
    std::string id;
    std::string rootPath;
    std::string albumartist;
    std::string album;
    IntakeStatus status = IntakeStatus::Unknown;
    std::string targetCollection;  // proposal.target_collection; empty without one
    std::string targetPath;        // proposal.target_path when set (CLI 0.3.0+); empty otherwise
    bool placedVerified = false;   // placed.verified (B9)
    std::string placedTargetPath;  // placed.target_path; empty without one (B9)
    std::string topRanked;         // proposal.ranked[0].collection; empty without one (the picker's Suggested)
};

ActionRoot actionRootFor(const IntakeRecord &record);

struct ActionEntry {
    IntakeAction action = IntakeAction::Refresh;
    std::string title;
    bool enabled = false;
    std::vector<ActionRoot> roots;  // the qualifying roots, selection order
    std::string collection;         // Assign to X; Assign to other collection…
                                    // gets the picker's choice in a copy
    std::string folder;             // Find intake record for this folder…: the Mac folder
};

struct ActionTable {
    std::vector<ActionEntry> entries;
    size_t selectedRoots = 0;  // m
};

// The selection's roots: nullptr entries (rows that map to no root) are
// skipped, repeats (by id) dropped, selection order kept.
std::vector<const IntakeRecord *> selectionRoots(const std::vector<const IntakeRecord *> &rows);

// The library roots of a selection (B9): the roots of `libraryRows` (rows
// matched only through the library index), deduplicated by id, selection
// order, minus those already in `incomeRoots`.
std::vector<const IntakeRecord *> libraryOnlyRoots(const std::vector<const IntakeRecord *> &incomeRoots,
                                                   const std::vector<const IntakeRecord *> &libraryRows);

// The table for `roots` (see the top of this file). `exposed` lists the
// actions to show (order does not matter; the table order is fixed).
// `libraryRoots` (B9, libraryOnlyRoots): selected only through their
// library copies; they count toward m and qualify for Delete local copy…
// and Edit library tags… only.
// `recordFolder`: the selection's album folder when no row maps to a root
// and Find intake record for this folder… is offered there; "" otherwise.
ActionTable buildActionTable(const std::vector<const IntakeRecord *> &roots, const ActionContext &context,
                             const std::vector<IntakeAction> &exposed = menuActions(),
                             const std::vector<const IntakeRecord *> &libraryRoots = {},
                             const std::string &recordFolder = std::string());

// " (one album at a time)": a tag review item on a selection of more roots.
extern const char *const kOneAlbumSuffix;

// The first entry for `action`, or nullptr. Only the unit tests use it;
// the menu goes by entry index.
const ActionEntry *findEntry(const ActionTable &table, IntakeAction action);

// The permanent gc guard (see the top of this file): the roots whose
// captured status is placed with placed.verified, each once, in order.
std::vector<ActionRoot> gcEligibleRoots(const std::vector<ActionRoot> &roots);

// The CLI request an entry runs (ids in table order, the reason for Reject,
// the collection for Assign to X and for a picked Assign to other
// collection…; for Delete local copy only gcEligibleRoots). False, with
// `why` set, when nothing may run: a disabled entry, an empty root set, a
// gc left with no placed root, an assign without a collection, or an
// action that is not a CLI call.
bool requestForEntry(const ActionEntry &entry, const std::string &reason, CliRequest &out, std::string *why = nullptr);

// "Artist – Album" (U+2013), or whichever of the two is known, or the
// root's folder name.
std::string albumLabel(const ActionRoot &root, path::Style style);

// The albums a confirmation lists: one label per line, at most `maxListed`,
// then "and N more".
std::string affectedAlbumsText(const std::vector<ActionRoot> &roots, path::Style style, size_t maxListed = 10);

// action_id: a menu serial (24 bits, never 0 after masking) and the entry
// index (8 bits), so an id from an older menu is recognised and ignored.
inline constexpr size_t kMaxActionEntries = 255;
uint32_t encodeActionId(uint32_t menuSerial, size_t index);
bool decodeActionId(uint32_t actionId, uint32_t &menuSerial, size_t &index);
// The next serial after `serial`, skipping values that mask to 0.
uint32_t nextMenuSerial(uint32_t serial);

JL_COMPONENT_END
