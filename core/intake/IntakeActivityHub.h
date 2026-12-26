//
//  IntakeActivityHub.h
//  foo_jl_intake
//
//  The session's activity model (IntakeActivity) for the status bar of
//  ongoing operations (PLAN-B14 section 2): the one place the hooks in
//  IntakeActions and IntakeSwap write to, and the one the status provider
//  reads from. The session has one (fb2k/IntakeStatusProvider activityHub).
//
//  Hooks (main thread). begin() when an operation has taken what it
//  needs (the lane token, the run stem, the swap); end() wherever it
//  lets go of it, on every path: result, refusal, timeout. The pairs, by key
//  (IntakeActivity.h):
//   - lane token: LaneRuns run begins (propose, assign, approve, reject, gc;
//     the Execute follow-up's gc too); onFinished, onRefused and
//     proposeAfterAssignOrEnd's end of the run end it; the propose after an
//     assign renames it (AssignThenPropose), and its end folds in the
//     assign's result (activityAfterAssign: an assign that failed for some
//     roots ends the entry failed). The execute dry run begins in
//     actionsExecutePlacement and ends in onExecuteDryRun (its answer, a late
//     one included: the 10 s report frees the lane but the entry stays, Q2)
//     or onRefused. The runner never kills a dry run, so its answer may
//     never come (a hung share): the entry also has a deadline at the
//     mutating calls' 15-minute cap (ProcessLimits::hardCapSeconds), where
//     it ends failed "no answer within 15 min"; an answer after that finds
//     it ended. reportBudget never ends an entry.
//   - lane token, B12's auto-scan: startAutoScan begins it ("Scanning
//     income <name>…") once it holds the lane; endScanRun ends it on
//     every path that releases the lane (its finish, with the roots it
//     wrote as the count; a refused request; E_NO_CLI; the cap kill). The
//     propose after it (proposeAfterScanOrEnd) renames it (ScanThenPropose,
//     "Proposing N albums…"), and that propose's finish or refusal ends it
//     through endScanRun with the scan's result folded in
//     (activityAfterScan: a scan with errors ends the entry failed). The
//     10 s reports do not end it.
//   - chain serial, B12's chunked propose (IntakeProposeChain): the chain's
//     start begins it ("Proposing 49 albums…"); roots that join rename it
//     with the new total; each chunk's end reports progress() (done of
//     total) and the next chunk's start the album it begins with
//     ("Proposing 10/49: Artist – Album"); the chain's end (its aggregate
//     result, counting the roots proposed or failed, renamed first to the
//     first of them as its label) or stop (failed with the stop's reason)
//     ends it. The chunks' own lane tokens have no entries.
//   - run stem: startDetachedRun and onRunScan's adopted runs begin
//     (beginRun); finishRun (at tracker.remove) and onRunRefused end.
//   - swap serial: swapStart begins, its finish ends.
//   - census serial: actionsDeleteLocal's sidecar reads begin (kind
//     DeleteCheck when a gc dry run goes with them, CLI 0.5.0);
//     openDeleteSheet (activityReadsResult: failed when an album has no
//     list, neither gc's nor its record's) or the 10 s timeout of the
//     reads end. A dry run that outlives its sheet has no entry.
//   - quit: ActionMenu::shutdown calls clear(), which drops everything
//     and fires the change handler once; later hooks do nothing.
//  Loads and Refresh are not entries.
//
//  Execute n/m (IntakeRunProgress): beginRun seeds the run's root
//  statuses from the current view; every published view (IntakeService's
//  publish handler, loader queue) is handed to viewPublished, which
//  does nothing unless a run is tracked, and otherwise steps each run's
//  progress on the main thread and reports done/total and the album placing
//  now.
//
//  The provider's side (main thread): model() to read the line and
//  the items at nowMs(); setChangeHandler() for one handler
//  that is called after every change that may alter the line or the list,
//  and again when a result's 10 s run out or a deadline falls (the hub
//  keeps one timer at the model's nextExpiry, on the wall clock
//  like nowMs, so it also fires on time after the computer slept). The
//  handler runs on the main thread. The status provider
//  (fb2k/IntakeStatusProvider) installs it from on_init.
//
//  Hooks may run after on_quit, and the loader's lane may still hold a view
//  for it: whoever makes the session's hub never destroys it.
//

#pragma once

#include "common/Base.h"
#include "common/Executor.h"
#include "common/Path.h"

#include <atomic>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

#include "intake/IntakeActivity.h"
#include "intake/IntakeRunProgress.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

class ActivityHub {
public:
    struct Services {
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        // The view the rows show now (null before the first).
        std::function<std::shared_ptr<const IntakeView>()> currentView;
        path::Style style = path::kNative;  // of the roots' paths
    };
    explicit ActivityHub(Services services);
    ActivityHub(const ActivityHub &) = delete;
    ActivityHub &operator=(const ActivityHub &) = delete;

    // --- the provider's side (main thread) ---

    const ActivityModel &model() const { return model_; }
    // Unix epoch milliseconds: the `now` of every hook and query.
    int64_t nowMs() const;
    // Replaces the change handler (empty: none).
    void setChangeHandler(std::function<void()> handler);

    // --- hooks (main thread) ---

    void begin(const std::string &key, ActivityKind kind, size_t count, const std::string &firstLabel);

    // An execute or resume run under activityRunKey(stem), with its progress
    // seeded from the current view.
    void beginRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids,
                  const std::string &firstLabel);

    // The running entry under `key` ends with `result` `afterMs` from now
    // unless something ends it before (the execute dry run's 15 minutes).
    void deadline(const std::string &key, int64_t afterMs, const ActivityResult &result);

    void rename(const std::string &key, ActivityKind kind, size_t count, const std::string &firstLabel);

    // The running entry's progress (ActivityModel::progress): `done` of
    // `total`, `currentLabel` the album worked on now (may be empty). Fires the
    // change handler when it changed. B12's chunked propose.
    void progress(const std::string &key, uint32_t done, uint32_t total, const std::string &currentLabel);

    // The one end helper: every path that lets go of what a begin took calls
    // it. An unknown or already ended key does nothing.
    void end(const std::string &key, const ActivityResult &result, std::optional<size_t> count = std::nullopt);

    // Quit: drops every entry, fires the change handler once; hooks do nothing
    // afterwards.
    void clear();

    // Any thread: a view was published (IntakeService). Cheap when no run is
    // tracked.
    void viewPublished(const std::shared_ptr<const IntakeView> &view);

    // "Artist – Album" of root `id` in the current view, else the folder of
    // `rootPath`, else the id.
    std::string labelFor(const std::string &id, const std::string &rootPath = std::string()) const;

private:
    void scheduleExpiry();
    void notifyChanged();
    void stepRuns(const std::shared_ptr<const IntakeView> &view);
    std::string labelIn(const IntakeView *view, const std::string &id) const;

    const Services services_;
    ActivityModel model_;
    std::function<void()> onChange_;
    bool stopped_ = false;  // after clear() (quit)
    TimerToken expiry_;
    std::unordered_map<std::string, RunProgress> runs_;  // by activity key
    std::atomic<bool> runsTracked_{false};               // main writes, the loader's lane reads
};

JL_COMPONENT_END
