//
//  IntakeAutoScanResult.h
//  foo_jl_intake
//
//  B12: what one automatic `scan <income>` call ended with, as the mutation
//  lane needs it (IntakeActions runs the scan; IntakeAutoScanDriver feeds
//  the exit to the scheduler), and which roots the propose after it names.
//  Pure: no I/O.
//
//  The reply (readScanReply). Doc 03 does not pin scan's `data`, so it is
//  read leniently: an array of blocks, one per income scanned, each an
//  object whose `written` array holds the roots the scan wrote (objects with
//  `id`, `root_path`, `status`, `tier_eligible`) and whose `kept` array the roots it left as
//  they were (CLI 0.3.0 commands.ts ScanBlock). Anything else (no array, a
//  block that is no object, a missing or mistyped member) adds nothing; the
//  counts are known once some block has a `written` or `kept` array. A row
//  of `written` counts even without a string id; only rows with one are
//  listed (the auto-propose after the scan names roots by id). CLI 0.5.0
//  adds `deferred`, the paths of the archives it left for the next scan
//  (doc 03 v1.3 "Scan budget"), read the same way: the strings of every
//  block; a missing or mistyped member is none.
//
//  The outcome (autoScanOutcome), from the CliResult:
//   - exit: E_NO_CLI is Refused (nothing usable ran); E_CLI_TIMEOUT is
//     CapKilled (a scan is class Mutating: the runner kills it only at the
//     15-minute cap); every other outcome is Finished.
//   - line, one Info line (never an Error line, never a dialog):
//       ok        "auto-scan: local done in 12.3 s: 2 new roots, 1 kept"
//                 ("auto-scan: local done in 12.3 s" when the counts are
//                 not known)
//       partial   "auto-scan: local done in 12.3 s with errors: 2 new
//                 roots, 1 kept; <errors>"
//       failed,   "auto-scan: local failed: <errors>"
//       E_NO_CLI,
//       timeout
//       cancelled "auto-scan: local cancelled"
//     <errors>: up to three of "CODE: msg (path)" joined with "; ", then
//     "(+N more)".
//   - activity, the status bar's result: succeeded only for exit 0 (the
//     count is the roots written: "Scanned local: 2 new albums"); failed
//     otherwise, so a scan with errors never shows the check icon. Its
//     reason is the first error as "CODE: msg" ("hit the 15-min limit"
//     for the timeout, short for the narrow pill: "Scan failed: hit the
//     15-min limit"; "cancelled"), its detail the line.
//  CLI 0.5.0 adds two things, each only with its flag of AutoScanContext:
//   - A written root the view already had when the scan started is one the
//     CLI rebuilt (004.18). It counts as updated, not as new: "1 new root,
//     1 updated, 4 kept", "Scanned local: 1 new album, 1 updated". An older
//     CLI never rewrites a kept root.
//   - Archives left (004.15) are the outcome's `deferred`, which makes the
//     scheduler scan the income again (IntakeAutoScan, "Rescan"): "3 new
//     roots, 1 kept, 2 deferred; scanning again", "Scanned local: 3 new
//     albums, 2 archives left". The same list as the scan before is no
//     progress: no "; scanning again", and the status bar's result failed,
//     "2 archives left, no progress" (a scan with errors keeps its error).
//
//  The auto-propose (proposeAfterScan; PLAN-B12 scope addition 1): after a
//  scan that exited 0 or 1, Integration runs `propose <ids>` in the same
//  lane run for the roots this function picks, then reloads once.
//  Picked: the rows of `written` with a string id whose `status` is exactly
//  "resolved". `written` holds only the roots this scan wrote: without
//  --force the CLI never rewrites a folder that already has a sidecar, it
//  lists it in `kept` (resolver.ts resolveTree keepDir), so a root the scan
//  kept is never proposed. Its `status` is the one the resolver just gave
//  (resolver.ts buildSidecar: "resolved" at or above the review threshold,
//  else "new"), so no `status` call is needed. Skipped, with one Debug
//  line: a new root (doc 03: propose only from resolved; doc 01: new is
//  never auto-proposed), a row with any other or no status, and a root that
//  is the income folder itself (loose files at its top: the loader ignores
//  such a root, IntakeLoadPolicy dropIncomeFolderRoots, so nothing acts on
//  it; compared as IntakePath keys, as both paths are the CLI's spelling of
//  one income). With CLI 0.5.0 (`skipLowQuality`) also a resolved row whose
//  `tier_eligible` is "reject" (doc 01: never auto-proposed): it can get no
//  target, and the menu does not propose it either. Any other outcome (exit 2, E_NO_CLI, E_CLI_TIMEOUT,
//  cancelled) proposes nothing. The scan's errors do not filter: they name
//  an archive that failed to unpack or an income path that is missing,
//  never a root it wrote. Ids keep the scan's order; a repeated id counts
//  once. A resolved root that needs review is proposed too (`propose <id>`
//  by id proposes it; the flag stays).
//  No user choice is at stake: a root the scan just wrote has no assignment
//  and no proposal yet, so propose runs identify and the assign engine for
//  it (tools/intake commands-p3.ts cmdPropose). A root left with no target
//  (E_NO_TARGET) stays resolved.
//
//  Thread-safety: pure functions; readScanReply reads Foundation objects
//  (call it inside an autorelease pool, as GCD and the main thread give).
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstddef>
#include <functional>
#include <string>
#include <vector>

#include "intake/IntakeActivity.h"         // ActivityResult
#include "intake/IntakeAutoScan.h"         // AutoScanExit
#include "IntakeCliRunner.h"        // CliResult
#include "intake/IntakeEnvelope.h"         // CliError, CliOutcome
#include "intake/IntakeMutationResult.h"   // MutationRoot
#include "IntakeNames.h"
#include "common/Json.h"

namespace intake JL_HIDDEN {

// One root a scan wrote (data[].written[]).
struct ScanWrittenRoot {
    std::string id;
    std::string rootPath;  // root_path; "" when absent
    std::string status;    // the status written ("new", "resolved", ...); "" when absent
    std::string tierEligible;  // tier_eligible; "" when absent
};

struct ScanReply {
    bool counted = false;     // some block has a `written` or `kept` array
    size_t writtenCount = 0;  // the rows of every block's `written`
    size_t keptCount = 0;     // the rows of every block's `kept`
    std::vector<ScanWrittenRoot> written;  // the `written` rows with a string id, in order
    std::vector<std::string> deferred;     // every block's `deferred` paths, as given
};

// See the top of this file. nil, or any other shape, is a reply with no
// counts.
ScanReply readScanReply(const Json &data);

struct AutoScanOutcome {
    AutoScanExit exit = AutoScanExit::Finished;
    std::string line;          // the Info line
    ActivityResult activity;   // the status bar's result
    size_t newRoots = 0;       // its count: the roots written but not updated, 0 for none or not known
    // The archives left for the next scan, for the scheduler's exit (as a
    // set, autoScanDeferredKeys); empty without AutoScanContext::defersScans.
    std::vector<std::string> deferred;
    ScanReply reply;
};

// What CLI 0.5.0's replies are read against (see the top of this file).
// The default reads a reply as an older CLI's.
struct AutoScanContext {
    bool defersScans = false;                 // IntakeCapabilities cliDefersScans
    std::vector<std::string> deferredBefore;  // AutoScanJob::deferredBefore
    // A deferred list brings a rescan: auto-scan is still on for this
    // income (the driver's autoScanWanted). Only for the line.
    bool rescans = true;
    // The roots the view had when the scan started, by id; empty: none
    // counts as updated (IntakeCapabilities cliRebuildsGrownRoots).
    std::function<bool(const std::string &id)> knownRoot;
};

// `income`: the income's name, for the texts.
AutoScanOutcome autoScanOutcome(const std::string &income, const CliResult &result,
                                const AutoScanContext &context = {});

// "auto-scan: scanning income local (new files)", "(startup)" or, for the
// archives the scan before left, "(archives left)".
std::string autoScanStartLine(const std::string &income, bool startup, bool rescan = false);

// "auto-scan: local: 2 archives left after a scan that made no progress;
// scan it by hand".
std::string autoScanNoProgressLine(const std::string &income, size_t archives);

// The 10 s report (doc 03 "Timeouts": E_CLI_TIMEOUT, the call goes on):
// "auto-scan: local still running (E_CLI_TIMEOUT: no reply after 10 s; the
// scan continues)".
std::string autoScanBudgetLine(const std::string &income);

// "CODE: msg (path)" for up to three errors, joined with "; ", then
// "(+N more)"; "" for none.
std::string autoScanErrorsText(const std::vector<CliError> &errors);

// What the auto-propose after a scan names (see the top of this file).
struct ScanFollowUp {
    std::vector<std::string> propose;  // ids for `propose`, the scan's order
    std::vector<MutationRoot> roots;   // the same roots: root_path, status Resolved, no target
    // Written but not proposed, in order: "itk_... (new)", "itk_... (no
    // status)", "itk_... (the income folder itself)", "itk_... (quality too
    // low)".
    std::vector<std::string> skipped;
    // "auto-scan: local: no propose for 2 roots: itk_a (new), itk_b (new)";
    // empty when nothing was skipped.
    std::string skippedLine;
};

// `income`: its name, for the line; `incomePath`: its path from `income
// --json`; `scanOutcome`: the scan's envelope outcome; `reply`: its reply
// (AutoScanOutcome::reply); `skipLowQuality`: the CLI is 0.5.0 or later
// (IntakeCapabilities cliReportsBlockers).
ScanFollowUp proposeAfterScan(const std::string &income, const std::string &incomePath, CliOutcome scanOutcome,
                              const ScanReply &reply, bool skipLowQuality = false);

// "propose: starting after auto-scan of local for 2 roots: itk_a itk_b".
std::string autoScanProposeStartLine(const std::string &income, const std::vector<std::string> &ids);

// The propose's 10 s report, like the scan's (one Info line, no tooltip,
// no refresh: the run reloads once, at its end): "propose: still running
// after auto-scan of local (E_CLI_TIMEOUT: no reply after 10 s; the
// propose continues)".
std::string autoScanProposeBudgetLine(const std::string &income);

} // namespace intake
