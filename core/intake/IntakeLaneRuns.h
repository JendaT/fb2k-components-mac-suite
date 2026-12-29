//
//  IntakeLaneRuns.h
//  foo_jl_intake
//
//  The mutation lane's calls, from a click, an income scan or the end of an
//  execute run to their result:
//   - run: one mutating call for a menu entry. Its result becomes the roots'
//     tooltips, one console line, the status bar's result and one reload. A
//     call still running after 10 s is reported (E_CLI_TIMEOUT) and goes on.
//   - An assign is followed by `propose` for the roots that were resolved
//     (IntakeAssignPropose), on the assign's lane token.
//   - A propose of more than kProposeChunkSize roots runs in chunks
//     (IntakeProposeChain): the lane is free between them, and a chunk killed
//     at the hard cap costs only that chunk. One chain at a time; another
//     such propose joins it, a smaller one runs in a gap. Every chunk starts
//     after a reload that succeeded, so it goes by what the calls before it
//     wrote; one that timed out is asked for again (kReloadRetryWaits). A busy lane, or an execute follow-up still to come, is waited
//     for: tried again every 2 s, with one Info line per wait.
//   - startAutoScan: `scan <income>`, then `propose` for the resolved roots it
//     wrote (IntakeAutoScanResult) on the same token, one reload at the end.
//     Everything it says is Info, without a tooltip for its own report.
//   - Who else may take the lane: a tag write, the setup's init and bootstrap,
//     and execute and gc's dry run through lane().
//  After stop() nothing starts and nothing is said any more; calls that run
//  go on.
//
//  Main thread only; calls are built and started on `host.lane`. For good: a
//  call may end after on_quit, so whoever makes it never destroys it.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeActionTable.h"
#include "intake/IntakeActivityHub.h"
#include "intake/IntakeAutoScanDriver.h"
#include "intake/IntakeAutoScanResult.h"
#include "intake/IntakeCliRunner.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeMutationLane.h"
#include "intake/IntakeMutationResult.h"
#include "intake/IntakeProposeChain.h"
#include "intake/IntakeRootErrors.h"
#include "intake/IntakeService.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

// All of it is required. Called on the main thread, but what `cli` holds.
struct LaneRunsHost {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Lane> lane;
    // Of mutating calls, never cancelled: they outlive foobar2000.
    std::shared_ptr<ProcessService> processes;
    CliHost cli;                  // its style is the paths'
    std::string outputDirectory;  // of the calls' output files
    ActivityHub *hub = nullptr;       // for good, both
    RootErrorStore *errors = nullptr;
    // The service: what it is now, a mutating call's configuration (false:
    // none), the view, and the reload after a command, which calls `finished`
    // (may be empty) when it has ended.
    std::function<ServiceActionInfo()> info;
    std::function<bool(CliConfig &config)> config;
    std::function<std::shared_ptr<const IntakeView>()> view;
    std::function<void(std::function<void(const LoaderStatus &status)> finished)> refresh;
    // The auto-scan (AutoScanDriver wanted, muteGc, unmuteGc).
    std::function<bool(std::uint64_t job)> scanWanted;
    std::function<std::uint64_t(const std::vector<std::string> &rootPaths)> muteGc;
    std::function<void(std::uint64_t mute)> unmuteGc;
    std::function<int()> stuckTagWrite;  // IntakeTagFlow tagFlowStuckPid
    // The rest of the actions: the roots of live execute runs, an execute
    // run's swap and delete still to come or under way, and a question open.
    std::function<std::vector<std::string>()> liveRunIds;
    std::function<bool()> followUps;
    std::function<bool()> asking;
    // A call on `token` has ended, or was refused. Not for a chunk or a part
    // of an auto-scan, and not after stop(). Not for an assign that ended
    // either, whatever its result: only a propose that follows it is told of.
    std::function<void(std::uint64_t token)> ended;
};

class LaneRuns {
public:
    explicit LaneRuns(LaneRunsHost host);
    LaneRuns(const LaneRuns &) = delete;
    LaneRuns &operator=(const LaneRuns &) = delete;

    // For the actions that call the CLI on the lane themselves.
    const LaneRunsHost &host() const { return host_; }

    MutationLane &lane() { return lane_; }
    const MutationLane &lane() const { return lane_; }

    // The check for runs an earlier session left is done: until then nothing
    // starts, since one still running takes the lane. `fn` runs then, at once
    // when it is; never after stop().
    void runScanDone();
    void afterRunScan(std::function<void()> fn);

    // on_quit, first of all.
    void stop() { stopped_ = true; }
    bool stopped() const { return stopped_; }
    // on_quit, later: the roots the chain had left get their line.
    void dropChain();

    // What the menu's table goes by, for `view` (may be null).
    ActionContext context(const IntakeView *view) const;

    // Why no mutating call can start now, "" when one can.
    std::string whyNotStartable() const;

    // `entry` as its menu item says, with `reason` (Reject). `heldToken`: a
    // token the caller already has, used instead of taking one and let go of
    // when nothing starts. Returns what happened, for a log line; a refusal
    // has its own Error line.
    std::string run(const ActionEntry &entry, const std::string &reason, std::uint64_t heldToken = 0);

    // The 10 s report, and the refusal, of a call started elsewhere.
    void reportBudget(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots,
                      CliBudgetEvent event);
    void refused(std::uint64_t token, CliCommand command, const std::string &refusal);

    // A failed root's tooltip, with its Debug line. `timedOut`: the call was
    // killed at the hard cap, which says nothing about the root, so Refresh
    // clears it too.
    void setRootTooltip(const std::string &id, const std::string &text, IntakeStatus baseline, bool timedOut);

    // AutoScanDriver::Host laneFree and startScan.
    bool laneFree() const;
    AutoScanStart startAutoScan(const AutoScanJob &job, AutoScanDone done);

    // 0 when the lane is busy or after stop().
    std::uint64_t acquireTagWriteLane();
    // The setup's init (Mutating) or bootstrap: 0 with `why`, for the sheet.
    std::uint64_t acquireSetupLane(LaneHolder holder, std::string &why);
    void releaseLane(std::uint64_t token);
    // What keeps the setup from building its maps now, "" for nothing.
    std::string whyNoBootstrap() const;
    // No automatic scan while the setup's Maps page is open or builds.
    void setSetupHold(bool on);

private:
    // Where a call stands in its run on the lane.
    enum class Part {
        Single,              // one call
        AssignThenPropose,   // an assign: a propose may follow on its token
        ProposeAfterAssign,  // that propose
        ProposeAfterScan,    // the propose after an auto-scan
        ProposeChunk,        // one chunk of the chain
    };
    using Roots = std::shared_ptr<const std::vector<MutationRoot>>;

    void post(std::uint64_t token, CliConfig config, CliRequest request, std::vector<MutationRoot> roots, Part part);
    void startOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request, Roots roots, Part part);
    void onBudget(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots, CliBudgetEvent event,
                  Part part);
    void onFinished(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots,
                    const CliResult &result, Part part);
    void onRefused(std::uint64_t token, CliCommand command, const std::string &refusal, Part part);
    void applyRootErrors(const std::vector<MutationRoot> &roots, const MutationOutcome &outcome, bool timedOut,
                         IntakeStatus unknown);
    ActivityResult afterAssignResult(std::uint64_t token, const ActivityResult &propose);
    ActivityResult afterScanResult(std::uint64_t token, const ActivityResult &propose) const;
    void proposeAfterAssignOrEnd(std::uint64_t token, const std::vector<MutationRoot> &assigned, const CliResult &result,
                                 const MutationOutcome &outcome, const ActivityResult &assignResult);
    void endGcMute(std::uint64_t token);

    bool chainLaneFree() const;
    std::string chainLaneHolderText() const;
    std::string chunkText(std::size_t number) const;
    void showChainProgress();
    void clearChain();
    void stopChain(const std::string &reason, const std::string &shortReason = std::string());
    void finishChain();
    void retryChainLater();
    void refreshThenNextChunk();
    void runNextChunk();
    std::string joinChain(const std::vector<MutationRoot> &roots, const std::string &origin);
    void onChunkFinished(std::uint64_t token, const std::vector<MutationRoot> &roots, const CliResult &result);
    void onChunkRefused(std::uint64_t token, const std::string &refusal);

    void startScanOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request);
    void onScanFinished(std::uint64_t token, const CliResult &result);
    void onScanRefused(std::uint64_t token, const std::string &refusal);
    void proposeAfterScanOrEnd(std::uint64_t token, const AutoScanOutcome &outcome, CliOutcome scanOutcome);
    void endScanRun(std::uint64_t token, const ActivityResult &activity, std::optional<std::size_t> count,
                    AutoScanExit how, bool refresh);

    LaneRunsHost host_;
    MutationLane lane_;
    bool stopped_ = false;
    bool runScanDone_ = false;
    std::vector<std::function<void()>> afterRunScan_;
    bool setupHold_ = false;

    // The call whose 10 s report is on its roots (0: none): its end replaces it.
    std::uint64_t timeoutReported_ = 0;
    // The result of the assign whose propose runs on assignToken_ (0: none).
    std::uint64_t assignToken_ = 0;
    ActivityResult assignResult_;
    // The auto-scan's mute for the gc on gcMuteToken_ (0: none).
    std::uint64_t gcMuteToken_ = 0;
    std::uint64_t gcMute_ = 0;

    // The auto-scan on the lane; token 0: none.
    struct Scan {
        std::uint64_t token = 0;
        std::uint64_t job = 0;
        std::string income;
        std::string incomePath;
        AutoScanDone done;
        std::vector<std::string> deferredBefore;
        std::shared_ptr<const IntakeView> view;  // when it started: a written root it holds was rebuilt
        std::vector<std::string> deferred;
        ActivityResult result;  // while its propose runs
    };
    Scan scan_;

    // The chunked propose; serial 0: none.
    struct Chain {
        std::uint64_t serial = 0;
        ProposeChain roots;
        std::uint64_t token = 0;    // the chunk running, 0: none
        std::uint64_t refresh = 0;  // the reload whose end runs the next chunk, 0: none
        std::uint64_t laneMark = 0; // the lane's uses when it was asked for
        std::size_t reloadsTimedOut = 0;  // in a row
        bool waitLogged = false;
        std::function<void()> done;  // the auto-scan it proposes for, when that waits for it
    };
    Chain chain_;
    std::uint64_t lastChain_ = 0;
    std::uint64_t lastRefresh_ = 0;
    // One timer at most; it serves whichever chain is current when it fires.
    bool retryArmed_ = false;
    TimerToken retry_;
    TimerToken reloadRetry_;  // the chain's next try after a reload that timed out
};

// Before each further try at a reload that timed out; when the last one has
// failed too, what waited for it gives up.
inline constexpr Millis kReloadRetryWaits[] = {Millis(15000), Millis(45000)};
// Whether asking again may help: the CLI was too slow, and nothing else is wrong.
bool reloadTimedOut(const LoaderStatus &status);

// "1 root", "2 roots", and ids with blanks between, for log lines.
std::string rootCountText(std::size_t n);
std::string idList(const std::vector<std::string> &ids);

// A click that runs nothing gets one Error line: the user would see nothing
// happen otherwise. Returns "not run: <why>".
std::string notRun(IntakeAction action, const std::string &why);

// The status bar's result of an operation that did not start.
ActivityResult activityNotStarted(const std::string &why);

JL_COMPONENT_END
