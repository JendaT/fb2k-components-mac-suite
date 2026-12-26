//
//  IntakeTagSession.h
//  foo_jl_intake
//
//  One tag review window's flow (tag plan Part 1 step 5): it opens the
//  window (IntakeTagWindow), runs the reads, feeds the replies into the
//  model, shows the lines, and asks its host for every write. No SDK: the
//  host (fb2k/IntakeTagFlow) does what needs foobar2000 (the mutation lane,
//  the run file, the status bar, the root tooltips, the refresh, the
//  re-read of the written files, playback), so the tests drive a session
//  with a host of their own.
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
//  reply, a read's E_BAD_STATUS or the flow's statusChanged). When the
//  flow says the status left it, the session reads again by itself; the
//  reply lifts it. While Apply waits for a read, every line under the
//  table carries Reopen the comparison, so the way out is never hidden.
//
//  Main thread only.
//

#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeCliRunner.h"
#include "intake/IntakeTagAddress.h"
#include "intake/IntakeTagFlowRules.h"
#include "intake/IntakeTagReview.h"
#include "intake/IntakeTagWindow.h"

JL_COMPONENT_BEGIN(intake)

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

// Of a write that ended with `envelope`.
TagWriteOutcome tagWriteOutcome(TagWriteForm form, const EnvelopeResult &envelope, const std::string &label);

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

// The choices files (Preview, Apply) on the disk.
struct TagChoicesStore {
    // <directory>/<name> with `json`, for the user alone. False with `error`.
    std::function<bool(const std::string &directory, const std::string &name, const std::string &json,
                       std::string &error)>
        write;
    std::function<void(const std::string &path)> remove;
    // Of this process: the names of two instances must differ.
    std::uint64_t processId = 0;
};

// What a session asks of the system it runs on.
struct TagSessionServices {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Lane> lane;  // the calls start and their replies are parsed here
    std::shared_ptr<ProcessService> reads;    // offline reads and dry runs; the session's own, it closes it
    std::shared_ptr<ProcessService> lookups;  // Stop cancels this one only
    CliHost cli;
    std::function<double()> now;  // seconds, for the progress line
    TagChoicesStore choices;
    std::function<std::shared_ptr<TagWindow>()> makeWindow;  // with its view, nothing shown yet
};

class TagSession : public std::enable_shared_from_this<TagSession> {
public:
    static std::shared_ptr<TagSession> create(TagSessionServices services, TagSessionHost host);

    // Runs once when the window has closed (after any prompt). It may drop
    // the last reference to the session.
    std::function<void(TagSession &session)> onClosed;

    TagWindow &window() { return *window_; }
    const TagWindow &window() const { return *window_; }

    // Opens the window for `target` and starts the first read.
    void open(const TagSessionTarget &target);
    const TagSessionTarget &target() const { return target_; }
    // The address the next call uses.
    const TagAddress &address() const { return addr_; }

    // Unapplied picks, or a call running (another album asked for waits).
    bool busy() const;
    bool readRunning() const { return !running_.empty(); }
    bool writeRunning() const { return writeRunning_; }
    bool closed() const { return closed_; }
    // `id` or `releaseDir` names this session's release.
    bool shows(const TagSessionTarget &target) const;

    // The flow: the root's status after a reload (the header says so when it
    // changed; Apply off on placing, new, rejected; a re-read when it leaves
    // those).
    void statusChanged(const std::string &status);
    // The flow: another album was asked for while this one is busy.
    void anotherAlbumAsked();
    // Quit: closes without asking, the read lanes closed for good.
    void closeForQuit();

    // --- tests ---

    // The window is never put on screen (open, another album asked for).
    bool keepsWindowHidden = false;
    // The read budget and the 60 s report (defaults: IntakeTagAddress).
    double readBudgetSeconds = kTagReadBudgetSeconds;
    double reportSeconds = kTagReportSeconds;
    // For every read (the budget is replaced by readBudgetSeconds).
    ProcessLimits readLimits;
    // Every request the session started, in order.
    const std::vector<CliRequest> &requests() const { return requests_; }

private:
    struct RunningRead {
        std::uint64_t serial = 0;
        TagCall call = TagCall::OfflineRead;
        double start = 0;
        bool slow = false;                          // past its 60 s report
        TagFilesFrom sent = TagFilesFrom::Unknown;  // the files_from the call stated (dry runs)
        std::string file;                           // Preview: its choices file, deleted when it ends
        // Set by Stop and Close: a call still waiting on the lane never
        // starts (cancelReadLane reaches only the ones already running).
        std::shared_ptr<std::atomic<bool>> dropped = std::make_shared<std::atomic<bool>>(false);
        TimerToken report;
    };
    // A finished read, parsed on the lane.
    struct ReadReply {
        CliResult result;
        TagsParseResult tags;  // tags calls with an Ok envelope
        TagApplyReply apply;   // dry runs with an Ok envelope
    };
    struct PendingBadStatus {
        bool active = false;
        TagCall call = TagCall::Apply;
        TagFilesFrom sent = TagFilesFrom::Unknown;
        EnvelopeResult original;
    };

    TagSession(TagSessionServices services, TagSessionHost host);

    TagFilesFrom filesFrom() const;  // Unknown before a release
    TagCallParams callParams() const;
    std::string choicesName();
    void startRead(TagCall call, const std::string &choices = {});
    std::vector<RunningRead>::iterator findRunning(std::uint64_t serial);
    void readPassedReport(std::uint64_t serial);
    void readRefused(std::uint64_t serial, const std::string &why);
    void readEnded(std::uint64_t serial, const ReadReply &reply);
    void readFailed(const RunningRead &run, const EnvelopeResult &envelope);
    void startLookup();
    void takeRelease(TagRelease release, TagCall call);
    void tookAllBetter(const TagApplyReply &reply);

    bool waitsForARead() const;
    void present(TagNotice notice, bool placing);
    void clearNotice();
    void showLine(const std::string &line, bool error);
    void showPlan(const TagErrorPlan &plan);
    void showBadStatus(const TagBadStatusPlan &plan, TagCall call);
    void updateProgress();
    void updateBlocks();

    std::vector<std::string> trackPaths() const;
    std::vector<std::string> pickedPaths() const;
    void startWrite(TagCall call, const std::string &undoId = {});
    void runWrite(TagWriteJob job, TagCallParams params, const std::string &json);
    void writeEnded(const TagWriteOutcome &outcome, TagCall call, TagWriteForm form, TagFilesFrom sent);
    void readAfterWrite();

    void rereadIfOwed();
    TagCall rereadCall() const;
    void stopLookups();
    void dropFileReads();

    void request(TagRequest request);
    void preview();
    void switchSource(TagSource source, const std::string &releaseId);
    void windowClosed();

    TagSessionServices services_;
    TagSessionHost host_;
    std::shared_ptr<TagWindow> window_;
    TagSessionTarget target_;
    TagAddress addr_;
    std::vector<RunningRead> running_;
    std::uint64_t serial_ = 0;
    std::vector<CliRequest> requests_;
    // The releases the user switched to under Other release (--mb and
    // --discogs of every tags call and of Pick all better), "" for none.
    // Never filled from a reply.
    std::string mbChosen_, discogsChosen_;
    bool lookupDone_ = true;  // the lookup replied or ended since the last one started
    bool closed_ = false;
    bool writeRunning_ = false;
    TagCall writeCall_ = TagCall::Apply;
    TagWriteForm writeForm_ = TagWriteForm::Store;
    double writeStart_ = 0;
    std::string flowStatus_;    // the root's status from the flow's last reload ("" unknown)
    std::string statusBlock_;   // Apply off: the status is one tag-apply refuses
    bool placing_ = false;      // Apply off: a read was refused, the album is being placed
    bool rereadOwed_ = false;   // read again once no read or write is in the way: the status left those
    bool lookupOwed_ = false;   // a write dropped the lookup: run it again when no re-read follows the write
    bool reopenOwed_ = false;   // Apply, Preview, Pick all better off: placed since, Reopen has not read it yet
    bool reopening_ = false;    // Reopen or Read again asked: the next offline reply settles reopenOwed_
    PendingBadStatus pendingBadStatus_;
    bool placingShown_ = false; // the notice shown is a placing line
};

JL_COMPONENT_END
