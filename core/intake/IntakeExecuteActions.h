//
//  IntakeExecuteActions.h
//  foo_jl_intake
//
//  Execute placement… and Resume placement, and the runs an earlier session
//  left:
//   - place: `execute <ids> --dry-run` first, on the lane. Its answer, or its
//     10 s report, opens an ExecuteForm; what it refused becomes tooltips. One
//     at a time: another request meanwhile is ignored. The dry run is never
//     killed: its status bar entry ends with its answer, or after 15 min.
//     Execute drops the albums that changed while the question was open.
//   - resume: at once, without a question.
//   - A run outlives foobar2000 (IntakeExecuteTracker). Its run file is written
//     before the process starts and again with its pid; nothing starts when it
//     can't be written, since the next session could not find that run. All runs
//     hold the lane together, from the first to the last.
//   - A run's end becomes the albums' tooltips, one console line and one
//     reload, after which `afterRun` goes on. Its files are deleted then.
//   - scanLeftovers: a run of an earlier session that still runs is adopted
//     (the lane is held until it ends); one that has ended gets its result
//     applied. Tag writes go to the tag flow.
//  After LaneRuns stop() nothing starts and no result is applied: a run goes on
//  and keeps its files for the next session.
//
//  Main thread only; run files are written and read, and calls started, on the
//  lane. For good, as LaneRuns.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include "common/Base.h"
#include "common/DateTime.h"
#include "common/Executor.h"
#include "intake/IntakeAskingActions.h"  // Answered
#include "intake/IntakeExecuteForm.h"
#include "intake/IntakeExecutePlan.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeExitWatch.h"
#include "intake/IntakeLaneRuns.h"

JL_COMPONENT_BEGIN(intake)

using AskExecute = std::function<void(std::shared_ptr<ExecuteForm> form, Answered answered)>;
// A reload has ended, with this status.
using Reloaded = std::function<void(const LoaderStatus &status)>;

// All of it is required.
struct ExecuteHost {
    std::shared_ptr<Clock> clock;  // the run files' names, both
    std::shared_ptr<const LocalCalendar> calendar;
    RunFileAccess *runFiles = nullptr;  // for good; used on the lane too
    LivenessCheck live;                 // on the lane, both
    OutputWriterLookup writer;
    WatchExit watchExit;
    std::function<std::int64_t()> swapAfter;  // the setting, and its new value
    std::function<void(std::int64_t)> setSwapAfter;
    // Called at the click: the question comes up to 10 s later, and belongs
    // where the menu was. It may answer before it returns.
    std::function<AskExecute()> question;
    // An execute run has ended, and this was chosen when it started: what the
    // reload after it calls.
    std::function<Reloaded(const std::string &stem, const std::vector<std::string> &ids, const RunFollowUps &choice,
                           bool earlierSession)> afterRun;
    std::function<void(const LeftoverRun &run)> adoptTagWrite;
    std::function<void(const LeftoverRun &run, const EnvelopeResult &reply)> finishTagWrite;
};

class ExecuteActions {
public:
    // `runs`: for good.
    ExecuteActions(LaneRuns &runs, ExecuteHost host);
    ExecuteActions(const ExecuteActions &) = delete;
    ExecuteActions &operator=(const ExecuteActions &) = delete;

    // `entry` is enabled and has roots. Both return what happened so far, for
    // a log line.
    std::string place(const ActionEntry &entry);
    std::string resume(const ActionEntry &entry);

    // Once per session; calls LaneRuns runScanDone at its end.
    void scanLeftovers();

    // From the click to the answer.
    bool asking() const { return flow_ != nullptr; }
    // The roots of the runs that have not ended.
    std::vector<std::string> liveRunIds() const { return tracker_.liveRunIds(); }

    // on_quit, after LaneRuns stop(): no end is waited for any more.
    void stop();

private:
    struct Flow {
        ActionEntry entry;  // as the menu had it
        AskExecute ask;
        ExecutePlan plan;
    };
    using Roots = std::shared_ptr<const std::vector<MutationRoot>>;
    struct Start;
    struct Scan;

    const LaneRunsHost &lane() const { return runs_.host(); }
    path::Style style() const { return lane().cli.style; }
    const IntakeRecord *record(const IntakeView *view, const std::string &id) const;

    void startDryRun(const std::shared_ptr<Flow> &flow, std::uint64_t token, const CliConfig &config,
                     const CliRequest &request, Roots roots);
    void onDryRunBudget(const std::shared_ptr<Flow> &flow, std::uint64_t token, const Roots &roots, CliBudgetEvent event);
    void onDryRun(const std::shared_ptr<Flow> &flow, std::uint64_t token, const Roots &roots, const CliResult &result);
    void endFlow(const std::shared_ptr<Flow> &flow);
    void ask(const std::shared_ptr<Flow> &flow);
    void confirmed(const Flow &flow, const RunFollowUps &choice);

    std::string startRun(CliCommand command, const std::vector<ActionRoot> &roots, const RunFollowUps &choice);
    void startRunOnLane(const Start &start);
    void onSpawned(const std::string &stem, const ProcessSpawnInfo &info, bool written, const std::string &error);
    void onRefused(const std::string &stem, const std::string &refusal);
    void onEnded(const std::string &stem, const EnvelopeResult &reply, bool adopted);
    MutationOutcome applyResult(CliCommand command, const std::vector<MutationRoot> &roots, const EnvelopeResult &reply,
                                Reloaded reloaded);
    Reloaded afterRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids,
                      const RunFollowUps &choice, bool earlierSession);
    std::vector<MutationRoot> rootsOf(const std::vector<std::string> &ids, const std::vector<std::string> &rootPaths) const;
    bool holdLane();
    void releaseLaneIfIdle();
    void deleteFiles(const std::string &stem);

    void onScan(const Scan &scan);
    void adopt(const LeftoverRun &run);
    void finish(const LeftoverRun &run, const EnvelopeResult &reply);

    LaneRuns &runs_;
    ExecuteHost host_;
    std::shared_ptr<Flow> flow_;
    ExecuteTracker tracker_;
    std::uint64_t laneToken_ = 0;  // of all runs together; 0: none runs
    std::unordered_map<std::string, std::unique_ptr<ExitWatch>> watches_;  // adopted runs, by stem
};

JL_COMPONENT_END
