//
//  IntakeTagFlowRules.h
//  foo_jl_intake
//
//  The tag review flow's decisions, without the window, the runner or the
//  SDK (tag plan Part 1 step 5: "CLI calls", "After Apply", "Errors",
//  "Status bar", "Status changes while the window is open"). The session
//  (UI/IntakeTagSession) and the adoption of a write left by an earlier
//  session (Integration/IntakeTagFlow) both act on what these return.
//
//  Calls (tagRequest): every call names one release. By its sidecar id as
//  every command does; by `--release-dir` only when the reply had `id:
//  null`, or in a window opened by Look up by audio until its first write,
//  undo or Finish exits 0 (TagAddress::byAudio: the journal still names the
//  folder's old path, so neither the id nor an offline folder read would
//  find it). Such a window leaves `--offline` out of every call. Offline:
//  the open and every re-read, Preview, Pick all better. The lookup
//  (`tags` without `--offline`) and Look up by audio never are. `--mb` and
//  `--discogs` go with every `tags` call and Pick all better, only for a
//  release the user switched to: without one the CLI takes its own
//  (the identification's, or its search with the weak-match guard, and the
//  search's alternatives). A real `tag-apply` is always one of `--choices`,
//  `--clear`, `--undo`, `--recover`.
//
//  Errors (tagErrorPlan), by call and code; the window shows `line`, the
//  CLI's msg under Details (shown, never parsed):
//   - a write (store, write, clear, undo, recover) exit 2: the lines of
//     "After Apply"; a re-read of `tags --offline` after every one but
//     E_LOCKED; foobar2000 re-reads every file of the release after one
//     from a library form (write, undo, recover) but E_BAD_ARGS and
//     E_LOCKED; the root's tooltip for every one but E_NO_CHANGES and
//     E_BAD_STATUS (E_BAD_STATUS waits for the re-read: tagBadStatusPlan);
//   - Preview and Pick all better: the same lines (E_NO_CHANGES from Pick
//     all better is the note "No better values to pick"); E_BAD_STATUS
//     waits for a re-read too; nothing else re-reads; no tooltip;
//   - a read: the same lines where they apply, a folder lookup's own
//     E_NOT_FOUND and E_NOT_FOUND_OFFLINE (Look up by audio offered), the
//     broken spelling list (E_BAD_RULES), E_BAD_STATUS (the album is being
//     placed: Apply off, Reopen offered); no re-read, no tooltip;
//   - a write that left no usable envelope (E_NO_CLI: a signal from
//     outside, empty or cut-off output, an adopted run found dead), or one
//     whose data is no tag-apply reply (tagWriteEnvelope): "the CLI ended
//     without a reply"; a library form re-reads every file, then
//     `tags --offline`; a store or clear re-reads `tags --offline`.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeActivity.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeEnvelope.h"
#include "IntakeExecuteTracker.h"  // TagWriteForm, tagWriteFormWord
#include "IntakeNames.h"
#include "IntakeTagReview.h"

namespace intake JL_HIDDEN {

// --- calls ---

enum class TagCall {
    OfflineRead,  // tags --offline: the open, every re-read, Read again
    Lookup,       // tags with the lookups
    FolderRead,   // tags --release-dir --offline: Find intake record for this folder…
    AudioLookup,  // tags --release-dir: Look up by audio
    Preview,      // tag-apply --choices --dry-run --offline
    AllBetter,    // tag-apply --all-better --files-from --dry-run --offline
    Apply,        // tag-apply --choices: store before placement, write after
    Clear,        // tag-apply --clear
    Undo,         // tag-apply --undo
    Recover,      // tag-apply --recover (Finish)
};

// Reads (killable, the read runner or the lookup runner) and writes
// (TagWrite: the lane, never killed).
bool tagCallIsWrite(TagCall call);
// The lookup runner's calls (Stop ends them): Lookup and AudioLookup.
bool tagCallOnLookupRunner(TagCall call);

// The release a window shows.
struct TagAddress {
    std::string id;          // the sidecar id (empty: the reply had id null)
    std::string releaseDir;  // in the CLI's namespace (Find intake record…, the last reply)
    bool byAudio = false;    // opened by Look up by audio, no write exited 0 since
};

struct TagCallParams {
    std::string mbRelease;       // tags, AllBetter: the MusicBrainz release the user switched to, "" for none
    std::string discogsRelease;  // tags, AllBetter: the Discogs release the user switched to, "" for none
    std::string filesFrom;       // AllBetter: income or library
    std::string choicesFile;     // Preview, Apply
    bool rememberArtist = false; // Apply
    std::string undoId;          // Undo
    std::vector<std::string> incomeFolders;  // with --release-dir (IntakeTagAddress incomeGuardFolders)
};

// The request for `call` (see the top of this file). `addr` without an id
// and without a release dir gives a request IntakeCommandArgs refuses.
CliRequest tagRequest(TagCall call, const TagAddress &addr, const TagCallParams &params);

// The write form of a real tag-apply: Apply is Store while the album's
// files come from the download (files_from income), Write after placement.
TagWriteForm tagWriteFormFor(TagCall call, TagFilesFrom filesFrom);
// write, undo, recover: they change library files.
bool tagFormIsLibrary(TagWriteForm form);
ActivityKind tagActivityKind(TagWriteForm form);

// The progress line's activity and detail.
std::string tagProgressActivity(TagCall call, TagFilesFrom filesFrom);
std::string tagProgressDetail(TagCall call, TagFilesFrom filesFrom);  // "(a library write takes a few minutes)" or ""

// The window's line under the header for an offline call by a listed id
// still running at its report (IntakeTagAddress tagReportSeconds).
extern const char *const kTagSlowReadNote;
// A window opened by Look up by audio (TagAddress::byAudio).
extern const char *const kTagByAudioNote;
// Find intake record for this folder… on E_NOT_FOUND_OFFLINE.
extern const char *const kTagAudioOfferText;
// After the offline read was killed at 5 min.
extern const char *const kTagOfflineTimeoutNote;
// A read stopped (Stop, Close): shown at once, the late result dropped.
extern const char *const kTagStoppedNote;
// Apply while the lane is busy: "Another intake command is running (<why>):
// try again when it ends".
std::string tagLaneBusyLine(const std::string &why);
// Apply while the album's status moved since the last reply: the re-read
// comes first.
extern const char *const kTagStatusMovedNote;
// Another album asked for while this window has unapplied picks or a call
// running.
extern const char *const kTagAnotherAlbumNote;

// --- errors ---

enum class TagNoticeButton { None, Reopen, LookUpByAudio };

struct TagErrorPlan {
    std::string line;
    bool error = true;          // red; a note otherwise
    std::string detail;         // under Details: the CLI's msg, plus a hint
    std::vector<std::string> lines;  // listed rows (none so far: the reply is data null)
    bool reread = false;        // tags --offline after it
    bool rereadAllFiles = false;// foobar2000 re-reads every file of the release
    bool rootTooltip = false;   // into RootErrorStore (writes only)
    bool decideByReread = false;// E_BAD_STATUS: the line waits for tagBadStatusPlan
    bool startLookup = false;   // the offline read timed out: the lookup starts anyway
    bool placing = false;       // the album is being placed: Apply off until a read shows another status
    TagNoticeButton button = TagNoticeButton::None;
};

// `envelope` is not Ok (an Ok envelope gives an empty plan). `form` only
// for writes. `libraryById`: the release is a library album addressed by
// id (its E_NOT_FOUND line). Cancelled gives an empty line: dropped.
TagErrorPlan tagErrorPlan(TagCall call, TagWriteForm form, const EnvelopeResult &envelope, bool libraryById);

// E_BAD_STATUS from Apply, Preview or Pick all better, once the re-read
// came back: `sentFilesFrom` the files_from that call stated; the re-read's
// envelope and, when it was Ok, its release. Stale (files_from moved: the
// album was placed after the comparison was opened) and placing (the
// re-read failed with E_BAD_STATUS) offer Reopen; the stale one sets no
// tooltip, and Apply, Preview and Pick all better wait for the Reopen.
// `original` is the call's own envelope (its msg goes to Details).
struct TagBadStatusPlan {
    std::string line;
    std::string detail;
    TagNoticeButton button = TagNoticeButton::None;
    bool rootTooltip = false;  // writes only: not the stale case
    bool applyBlocked = false; // the album is being placed: Apply off until a re-read shows another status
    bool reopenFirst = false;  // stale: Apply, Preview and Pick all better off until the Reopen
};
TagBadStatusPlan tagBadStatusPlan(TagCall call, TagFilesFrom sentFilesFrom, const EnvelopeResult &original,
                                  const EnvelopeResult &reread, const TagRelease *rereadRelease);

// --- the end of a write ---

enum class TagReread { None, Applied, AllFiles };

struct TagWriteEnd {
    ActivityResult activity;   // the status bar's result
    size_t count = 0;          // its count: the applied rows
    std::string consoleLine;
    bool consoleError = false;
    std::string rootTooltip;   // "" for none (E_NO_CHANGES, E_BAD_STATUS: see tagBadStatusPlan)
    // E_BAD_STATUS: the tooltip when no open window's re-read decides it (an
    // adopted run, a window closed meanwhile).
    std::string unseenTooltip;
    bool clearsRootError = false; // exit 0, any form: the root's earlier error goes (IntakeRootErrors.h)
    TagReread reread = TagReread::None;
    std::vector<std::string> rereadPaths;  // Applied: the applied rows' paths, relative to releaseDir
    // AllFiles after exit 0 too when the reply says a recovery ran first
    // (`recovered` set: it may have renamed files of the release).
    std::string releaseDir;    // from the reply when it has one
    bool refreshStatus = true; // serviceRefreshAfterCommand
    bool rereadTags = true;    // tags --offline, when a window shows the album
    bool noReply = false;      // no usable envelope, or no usable reply in it (tagWriteEnvelope)
    bool firstWriteDone = false; // exit 0 of a write, undo or recover (a by-audio window goes by id after)
};

// The envelope a write's end is judged by: `envelope`, or no envelope
// (E_NO_CLI) when it is Ok but its data is no tag-apply reply. Files may
// have been written, so it never reads as a success that changed nothing.
EnvelopeResult tagWriteEnvelope(const EnvelopeResult &envelope);

// `label`: "Artist – Album" for the lines. The reply is parsed from the
// envelope when it is Ok (parseTagApplyReply), after tagWriteEnvelope.
TagWriteEnd tagWriteEnd(TagWriteForm form, const EnvelopeResult &envelope, const std::string &label);

// The window's note after a write that exited 0 ("After Apply"): what it
// did, then listed rows: the rows it skipped with their reasons in words,
// "Replaced in your spelling list: …", and for a store the target folder
// change. A note, never an error.
TagErrorPlan tagAppliedPlan(TagWriteForm form, const TagApplyReply &reply);

// The 10 s report's Info line (one, no tooltip, nothing stopped).
std::string tagWriteReportLine(TagWriteForm form);
// The status bar's deadline result (30 min; the call holds the lane on).
ActivityResult tagWriteDeadlineResult();
// The Info line once a write passed 30 min (question 3 as recommended).
std::string tagWriteStuckLine(const std::string &label, int pid);
// An adopted run found dead with no usable output.
std::string tagWriteNoReplyLine(const std::string &label);
// At quit while a write runs.
std::string tagWriteQuitLine(const std::string &label);

// --- status ---

// Apply is off while the status is one tag-apply refuses: placing, new,
// rejected. "" when it may run; else the reason for its tooltip.
std::string tagApplyBlockedByStatus(std::string_view status);

// `tagchoices-<serial>.json`, outside every other pattern in the cache
// folder (execute-*, tagwrite-*, intake-<pid>-*).
std::string tagChoicesFileName(uint64_t serial);
bool isTagChoicesFileName(std::string_view name);
// Writes `json` to <dir>/<name> with mode 0600 (dir created 0700 when
// missing). False with `error`.
bool writeTagChoicesFile(const std::string &dir, const std::string &name, const std::string &json, std::string &error);
// Deletes every tagchoices-*.json in `dir` (regular files only); the count.
size_t sweepTagChoicesFiles(const std::string &dir);

} // namespace intake
