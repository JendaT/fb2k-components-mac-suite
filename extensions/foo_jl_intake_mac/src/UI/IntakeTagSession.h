//
//  IntakeTagSession.h
//  foo_jl_intake
//
//  One tag review window's flow (tag plan Part 1 step 5): it opens the
//  window, runs the reads, feeds the replies into the model, shows the
//  lines, and asks its host for every write. No SDK: the host
//  (Integration/IntakeTagFlow) does what needs foobar2000 (the mutation
//  lane, the run file, the status bar, the root tooltips, the refresh, the
//  re-read of the written files, playback), so the unit tests drive a
//  session against the mock CLI with a host of their own.
//
//  Reads (IntakeTagFlowRules tagRequest; IntakeTagAddress budgets):
//   - open: `tags --offline` (a folder: `tags --release-dir --offline`),
//     then, when it ended with a reply or its 5 min kill, the lookup
//     (`tags`). Not after Stop or Close, and not after an exit 2. A window
//     opened by Look up by audio reads without --offline (each read is a
//     full one), so no second lookup follows. Every later offline read
//     (Read again, a re-read after a write or an error, Reopen) is followed
//     by the lookup the same way, so the source columns come back;
//   - an offline read replaces every read of the files that runs: the CLI
//     reads the sidecar and the tags first and looks up after, so a lookup
//     begun before a write or a placement answers with what was there
//     before it, and that must not land on top of the newer reply. A write
//     drops the lookup when it starts; it runs again when no re-read
//     follows (E_LOCKED, a write that never started);
//   - a release switch re-runs the lookup with the new --mb or --discogs.
//     The id is kept while the window lives and goes with every later
//     `tags` call and Pick all better. A release a reply merely shows is
//     never sent back: an id turns off the CLI's search, its weak-match
//     guard and its alternatives;
//   - Preview and Pick all better: the dry runs (--offline), on the read
//     runner; Pick all better once the lookup has replied or ended;
//   - the lookup runner holds only the lookups (the lookup and Look up by
//     audio): Stop cancels that runner, so the offline read and a dry run
//     go on. Stop shows "Stopped" at once and the late result is dropped
//     (the kill takes up to 12 s, SIGTERM first). Close cancels both
//     runners; quit closes them (closeForQuit);
//   - every read is killed at 5 min; an offline read by a listed id still
//     running at 60 s shows the line under the progress;
//   - replies are parsed on the session's queue, then merged on the main
//     thread: the first opens the model, every later one merges by (path,
//     field) (MergeKind::Reopen for the read after Reopen);
//   - the address: by id once a reply named one; by --release-dir while
//     the reply's id is null, and in a window opened by Look up by audio
//     until a write, undo or Finish exits 0 (then by id).
//  Writes (Apply, Clear, Undo, Finish): the host starts them (TagWriteJob)
//  and calls back with the outcome even if the window closed meanwhile;
//  the session then shows the result (IntakeTagFlowRules: tagAppliedPlan,
//  tagErrorPlan), marks the applied picks and re-reads `tags --offline`
//  (not after E_LOCKED). E_BAD_STATUS from Apply, Preview or Pick all
//  better waits for that re-read (tagBadStatusPlan): stale, those three
//  are off until Reopen the comparison has read it again; placing, Apply
//  off. Before a library write, an undo or a Finish the host says whether
//  the playing track is in the write set: then "Stop playback and write
//  tags?". Apply while the album's status moved since the last reply
//  re-reads first and stops: you click again. A reply from the library
//  files after one from the download files marks every unapplied pick.
//  Apply is off while the status is placing, new or rejected (from a
//  reply, a read's E_BAD_STATUS or the flow's statusChanged:). When the
//  flow says the status left it, the session reads again by itself; the
//  reply lifts it. While Apply waits for a read, every line under the
//  table carries Reopen the comparison, so the way out is never hidden.
//
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <functional>
#include <string>
#include <vector>

#include "../Core/IntakeCliRunner.h"
#include "../Core/IntakeNames.h"
#include "../Core/IntakeTagFlowRules.h"
#include "../Core/IntakeTagReview.h"
#include "IntakeTagReviewWindow.h"

NS_ASSUME_NONNULL_BEGIN

namespace intake JL_HIDDEN {

// What the menu asked for.
struct TagSessionTarget {
    std::string id;          // the sidecar id; "" for a folder (Find intake record for this folder…)
    std::string releaseDir;  // a folder: in the CLI's namespace (IntakeTagAddress releaseDirForCli)
    std::string label;       // "Artist – Album", or the folder's name
    std::string status;      // the doc 03 status word the menu showed; "" for a folder
    bool library = false;    // Edit library tags…: an id-addressed library album (its E_NOT_FOUND line)
};

// A real tag-apply for the host to run.
struct TagWriteJob {
    TagCall call = TagCall::Apply;
    TagWriteForm form = TagWriteForm::Store;
    CliRequest request;                   // tagRequest(call, address, params)
    std::string choicesPath;              // Apply: the file to delete after the call; "" otherwise
    std::string id;                       // the address, for the run file and the tooltips
    std::string releaseDir;               // the last reply's release_dir (CLI namespace), "" when unknown
    std::string label;
    std::vector<std::string> trackPaths;  // every file of the release the window knows (relative)
    std::vector<std::string> writePaths;  // the files the picks change (Apply); every file for Finish
};

struct TagWriteOutcome {
    std::string notStarted;  // the call never started (a refusal after startWrite accepted it): why
    EnvelopeResult envelope;
    TagWriteEnd end;       // tagWriteEnd(form, envelope, label)
    TagApplyReply reply;   // Ok envelopes: parseTagApplyReply
};

struct TagSessionHost {
    // The configuration for a call now; false with `why` when none.
    std::function<bool(CliConfig &config, std::string &why)> config;
    // The income folders for --release-dir calls (IntakeTagAddress incomeGuardFolders).
    std::function<std::vector<std::string>()> incomeFolders;
    // `status` lists this id now (the 60 s report applies).
    std::function<bool(const std::string &id)> idListed;
    // Where choices files go (0600, deleted after the call).
    std::string outputDirectory;
    // Starts the write: "" when it started (then `done` runs once on the
    // main thread with its outcome and says whether an open window took it),
    // else the line why not.
    std::function<std::string(const TagWriteJob &job, std::function<bool(const TagWriteOutcome &outcome)> done)>
        startWrite;
    // The playing track is one of `job.writePaths` (optional: none plays).
    std::function<bool(const TagWriteJob &job)> playing;
    std::function<void()> stopPlayback;
    // A write's E_BAD_STATUS turned out not to be the stale case, or the
    // window closed before its re-read told: its tooltip on the root
    // (optional).
    std::function<void(const std::string &id, const std::string &text)> rootError;
};

} // namespace intake

@interface IntakeTagSession : NSObject <IntakeTagReviewWindowDelegate>

- (instancetype)initWithHost:(intake::TagSessionHost)host NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) IntakeTagReviewWindow *window;
// Runs once when the window has closed (after any prompt).
@property (nonatomic, copy, nullable) void (^onClosed)(IntakeTagSession *session);

// Opens the window for `target` and starts the first read.
- (void)open:(const intake::TagSessionTarget &)target;
@property (nonatomic, readonly) const intake::TagSessionTarget &target;
// The address the next call uses.
@property (nonatomic, readonly) const intake::TagAddress &address;

// Unapplied picks, or a call running (another album asked for waits).
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) BOOL readRunning;
@property (nonatomic, readonly) BOOL writeRunning;
@property (nonatomic, readonly) BOOL closed;
// `id` or `releaseDir` names this session's release.
- (BOOL)shows:(const intake::TagSessionTarget &)target;

// The flow: the root's status after a reload (the header says so when it
// changed; Apply off on placing, new, rejected; a re-read when it leaves
// those).
- (void)statusChanged:(const std::string &)status;
// The flow: another album was asked for while this one is busy.
- (void)anotherAlbumAsked;
// Quit: closes without asking, the read lanes closed for good.
- (void)closeForQuit;

#pragma mark Tests

// The window is never put on screen (open:, another album asked for).
@property (nonatomic) BOOL keepsWindowHidden;
// The read budget and the 60 s report (defaults: IntakeTagAddress).
@property (nonatomic) double readBudgetSeconds;
@property (nonatomic) double reportSeconds;
// Process limits for every read (the budget is replaced by readBudgetSeconds).
@property (nonatomic) intake::ProcessLimits readLimits;
// Every request the session started, in order (the tests read them).
@property (nonatomic, readonly) const std::vector<intake::CliRequest> &requests;

@end

NS_ASSUME_NONNULL_END
