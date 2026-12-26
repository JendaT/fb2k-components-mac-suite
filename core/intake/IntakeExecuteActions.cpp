//
//  IntakeExecuteActions.cpp
//  foo_jl_intake
//

#include "intake/IntakeExecuteActions.h"

#include <algorithm>
#include <utility>

#include "intake/IntakeErrorMap.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

namespace {

const char *const kNoCliPath = "intake is not running or has no CLI path";
const char *const kLaneTaken = "another intake command is still running";

} // anonymous namespace

struct ExecuteActions::Start {
    std::string stem;
    CliConfig config;
    CliRequest request;
    std::vector<std::string> rootPaths;
    RunFollowUps choice;
};

struct ExecuteActions::Scan {
    LeftoverScan found;
    std::vector<EnvelopeResult> replies;  // aligned with found.finish
};

ExecuteActions::ExecuteActions(LaneRuns &runs, ExecuteHost host) : runs_(runs), host_(std::move(host)) {}

void ExecuteActions::stop() {
    for (const auto &[stem, watch] : watches_) watch->cancel();
    watches_.clear();
}

const IntakeRecord *ExecuteActions::record(const IntakeView *view, const std::string &id) const {
    return view != nullptr ? view->snapshot().recordForId(id) : nullptr;
}

// --- Execute placement…: the dry run and the question ---

std::string ExecuteActions::place(const ActionEntry &entry) {
    if (flow_) {
        logInfo("execute: the execute sheet is already open or its dry run is running; this request is ignored");
        return "ignored: the execute sheet is already open or its dry run is running";
    }
    std::string why = runs_.whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    CliRequest request;
    if (!requestForEntry(entry, std::string(), request, &why)) return notRun(entry.action, why);
    request.dryRun = true;
    CliConfig config;
    if (!lane().config(config)) return notRun(entry.action, kNoCliPath);
    const std::uint64_t token = runs_.lane().acquire(laneHolderFor(request));
    if (token == 0) return notRun(entry.action, kLaneTaken);

    auto flow = std::make_shared<Flow>();
    flow->entry = entry;
    flow->ask = host_.question();
    flow_ = flow;
    const std::string count = rootCountText(request.ids.size());
    logInfo(std::string(kExecuteDryRunName) + ": starting for " + count + ": " + idList(request.ids));
    ActivityHub &hub = *lane().hub;
    hub.begin(activityLaneKey(token), ActivityKind::ExecuteDryRun, request.ids.size(),
              albumLabel(entry.roots.front(), style()));
    // A share that hangs would keep the entry for good.
    const double cap = ProcessLimits().hardCapSeconds;
    const std::string minutes = std::to_string(static_cast<std::int64_t>(cap / 60.0));
    ActivityResult noAnswer;
    noAnswer.succeeded = false;
    noAnswer.reason = "no answer within " + minutes + " min";
    noAnswer.detail = std::string(kExecuteDryRunName) + ": no answer after " + minutes +
                      " minutes (it may still be running); a later answer is ignored";
    hub.deadline(activityLaneKey(token), static_cast<std::int64_t>(cap * 1000.0), noAnswer);

    auto roots = std::make_shared<std::vector<MutationRoot>>();
    for (const ActionRoot &r : entry.roots) roots->push_back({r.id, r.rootPath, r.status, r.targetPath});
    lane().lane->post([this, flow, token, roots, config = std::make_shared<const CliConfig>(std::move(config)),
                       request = std::make_shared<const CliRequest>(std::move(request))] {
        startDryRun(flow, token, *config, *request, roots);
    });
    return "checking " + count + " with a dry run";
}

// On the lane.
void ExecuteActions::startDryRun(const std::shared_ptr<Flow> &flow, std::uint64_t token, const CliConfig &config,
                                 const CliRequest &request, Roots roots) {
    CliRunOptions options;
    options.outputDirectory = lane().outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        *lane().processes, lane().cli, config, request, options, lane().lane,
        [this, flow, token, roots](CliBudgetEvent event) {
            lane().executor->postMain([=, this] { onDryRunBudget(flow, token, roots, event); });
        },
        [this, flow, token, roots](CliResult &&result) {
            lane().executor->postMain([=, this, result = std::make_shared<const CliResult>(std::move(result))] {
                onDryRun(flow, token, roots, *result);
            });
        },
        &refusal);
    if (started) return;
    lane().executor->postMain([this, flow, token, refusal] {
        runs_.refused(token, CliCommand::Execute, refusal);
        if (!runs_.stopped()) endFlow(flow);
    });
}

void ExecuteActions::endFlow(const std::shared_ptr<Flow> &flow) {
    if (flow_ == flow) flow_.reset();
}

// The question comes anyway: execute checks every album again.
void ExecuteActions::onDryRunBudget(const std::shared_ptr<Flow> &flow, std::uint64_t token, const Roots &roots,
                                    CliBudgetEvent event) {
    if (runs_.stopped()) return;
    runs_.reportBudget(token, CliCommand::Execute, *roots, event);
    if (flow_ != flow) return;
    flow->plan = planUnchecked(flow->entry.roots);
    ask(flow);
}

void ExecuteActions::onDryRun(const std::shared_ptr<Flow> &flow, std::uint64_t token, const Roots &roots,
                              const CliResult &result) {
    if (runs_.stopped()) return;
    logCliResult(result);
    const MutationOutcome checked =
        summarizeMutation(CliCommand::Execute, *roots, result.envelope, kExecuteDryRunName, style());
    lane().hub->end(activityLaneKey(token), activityResultFor(checked, roots->size(), kExecuteDryRunName));
    if (!runs_.lane().finish(token)) return logInfo("execute: a late dry-run result was ignored");
    if (flow_ != flow) return;
    flow->plan = planExecute(flow->entry.roots, result.envelope, style());
    const MutationOutcome &outcome = flow->plan.outcome;
    for (const auto &[id, text] : outcome.rootErrors) {
        const auto root = std::ranges::find(flow->entry.roots, id, &ActionRoot::id);
        runs_.setRootTooltip(id, text, root == flow->entry.roots.end() ? IntakeStatus::Unknown : root->status, false);
    }
    if (!outcome.rootErrors.empty()) lane().refresh(nullptr);
    const bool reported = !outcome.rootErrors.empty() || outcome.isError;
    if (reported) logError(outcome.consoleLine);
    if (!flow->plan.placeable.empty()) return ask(flow);
    if (!reported) logError(std::string(kExecuteDryRunName) + ": no root can be placed (the dry run listed none of them)");
    endFlow(flow);
}

void ExecuteActions::ask(const std::shared_ptr<Flow> &flow) {
    logDebug(std::string(kExecuteDryRunName) + ": " + executeSheetSummary(flow->plan, 10, style()));
    auto form = std::make_shared<ExecuteForm>(flow->plan, followUpSetting(host_.swapAfter()), style());
    flow->ask(form, [this, flow, form](bool execute) {
        endFlow(flow);
        if (runs_.stopped()) return;
        if (!execute) return logDebug("execute: cancelled in the sheet");
        const RunFollowUps choice = form->choice();
        host_.setSwapAfter(choice.swap ? 1 : 0);  // the delete is never saved
        confirmed(*flow, choice);
    });
}

// The lane was free while the question was open: albums may have changed.
void ExecuteActions::confirmed(const Flow &flow, const RunFollowUps &choice) {
    const std::shared_ptr<const IntakeView> view = lane().view();
    const ExecuteRecheck recheck = recheckPlaceable(
        flow.plan, [&](const std::string &id) { return record(view.get(), id); }, style());
    for (const auto &[id, why] : recheck.dropped) logError("execute: " + id + " left out: " + why);
    if (recheck.keep.empty()) {
        logDebug("execute: " + notRun(IntakeAction::Execute, "every root changed while the sheet was open"));
        return;
    }
    startRun(CliCommand::Execute, recheck.keep, choice);
}

// --- a run ---

std::string ExecuteActions::resume(const ActionEntry &entry) {
    return startRun(CliCommand::Resume, entry.roots, RunFollowUps());
}

bool ExecuteActions::holdLane() {
    if (laneToken_ == 0) laneToken_ = runs_.lane().acquire(LaneHolder::Execute);
    return laneToken_ != 0;
}

void ExecuteActions::releaseLaneIfIdle() {
    if (tracker_.empty() && laneToken_ != 0) runs_.lane().finish(std::exchange(laneToken_, 0));
}

std::string ExecuteActions::startRun(CliCommand command, const std::vector<ActionRoot> &roots,
                                     const RunFollowUps &choice) {
    const std::string name = cliCommandName(command);
    const auto refuse = [&](const std::string &why) {
        const std::string what = notRun(command == CliCommand::Resume ? IntakeAction::Resume : IntakeAction::Execute, why);
        logDebug(name + ": " + what);
        return what;
    };
    const std::string why = runs_.whyNotStartable();
    if (!why.empty()) return refuse(why);
    auto start = std::make_shared<Start>();
    start->request.command = command;
    start->choice = choice;
    std::vector<std::string> &ids = start->request.ids;
    for (const ActionRoot &r : roots) {
        if (std::ranges::find(ids, r.id) != ids.end()) continue;
        ids.push_back(r.id);
        start->rootPaths.push_back(r.rootPath);
    }
    if (ids.empty()) return refuse("no qualifying root");
    if (!lane().config(start->config)) return refuse(kNoCliPath);
    if (!holdLane()) return refuse(kLaneTaken);
    start->stem = uniqueRunStem(*host_.runFiles, lane().outputDirectory, host_.clock->wall(), *host_.calendar,
                                kRunFilePrefix, style());
    tracker_.begin(start->stem, command, ids, start->rootPaths, choice);
    lane().hub->beginRun(start->stem, command, ids, albumLabel(roots.front(), style()));
    logInfo(name + ": starting for " + rootCountText(ids.size()) + ": " + idList(ids) +
            (!hasFollowUps(choice) ? "" : choice.deleteLocal ? " (then swap and delete)" : " (then swap)"));
    const std::string what = "starting for " + rootCountText(ids.size());
    lane().lane->post([this, start = std::shared_ptr<const Start>(start)] { startRunOnLane(*start); });
    return what;
}

// On the lane: the run file, the process, the run file with its pid.
void ExecuteActions::startRunOnLane(const Start &start) {
    const std::string &dir = lane().outputDirectory;
    const std::string &stem = start.stem;
    RunFile file;
    file.command = start.request.command;
    file.provisional = true;
    file.ids = start.request.ids;
    file.rootPaths = start.rootPaths;
    file.output = runOutputName(stem);
    file.followUps = start.choice;
    std::string error;
    if (!writeRunFile(*host_.runFiles, dir, stem, file, error, style())) {
        lane().executor->postMain([this, stem, refusal = "the run file could not be written: " + error] {
            onRefused(stem, refusal);
        });
        return;
    }
    CliRunOptions options;
    options.outputDirectory = dir;
    options.stdoutFileName = file.output;
    options.stderrToDevNull = true;  // nothing reads it, and it could grow without end
    options.onSpawn = [this, stem, dir, file](const ProcessSpawnInfo &info) {
        std::string error;
        bool written = false;
        if (info.startTimeKnown) {
            RunFile known = file;
            known.provisional = false;
            known.pid = info.pid;
            known.start = info.startTime;
            written = writeRunFile(*host_.runFiles, dir, stem, known, error, style());
        }
        lane().executor->postMain([=, this] { onSpawned(stem, info, written, error); });
    };
    std::string refusal;
    const bool started = startCliCommand(
        *lane().processes, lane().cli, start.config, start.request, options, lane().lane, nullptr,
        [this, stem](CliResult &&result) {
            lane().executor->postMain([this, stem, result = std::make_shared<const CliResult>(std::move(result))] {
                if (runs_.stopped()) return;
                logCliResult(*result);
                onEnded(stem, result->envelope, false);
            });
        },
        &refusal);
    if (started) return;
    deleteRunFiles(*host_.runFiles, dir, stem, style());
    lane().executor->postMain([this, stem, refusal] { onRefused(stem, refusal); });
}

void ExecuteActions::onSpawned(const std::string &stem, const ProcessSpawnInfo &info, bool written,
                               const std::string &error) {
    if (runs_.stopped() || !tracker_.spawned(stem, info.pid, info.startTime)) return;
    const TrackedRun &run = *tracker_.find(stem);
    const std::string name = cliCommandName(run.command);
    std::string where = "run file " + runFileName(stem);
    if (!written && !info.startTimeKnown) {
        where += " without its pid: it had already exited";
    } else if (!written) {
        where += " without its pid";
        logError(name + ": the pid could not be added to the run file " + runFileName(stem) + " (" + error +
                 "); if foobar2000 quits before the run ends, the next start finds it by its output file");
    }
    logInfo(name + ": started for " + rootCountText(run.ids.size()) + ": " + idList(run.ids) + " (pid " +
            std::to_string(info.pid) + ", " + where + ")");
}

void ExecuteActions::onRefused(const std::string &stem, const std::string &refusal) {
    const TrackedRun *run = tracker_.find(stem);
    const std::string name = cliCommandName(run != nullptr ? run->command : CliCommand::Execute);
    tracker_.remove(stem);
    lane().hub->end(activityRunKey(stem), activityNotStarted(refusal));
    releaseLaneIfIdle();
    // A caller's bug, not a root's error: no tooltip.
    if (!runs_.stopped()) logError(name + ": not started (" + refusal + ")");
}

// Not after stop(): the files stay, and the next session finishes the run.
void ExecuteActions::onEnded(const std::string &stem, const EnvelopeResult &reply, bool adopted) {
    const TrackedRun *found = tracker_.find(stem);
    if (found == nullptr) return;
    const TrackedRun run = *found;
    if (adopted) {
        logInfo(std::string(cliCommandName(run.command)) + ": the run adopted from an earlier session (pid " +
                std::to_string(run.pid) + ") has ended");
    }
    watches_.erase(stem);
    const std::vector<MutationRoot> roots = rootsOf(run.ids, run.rootPaths);
    const MutationOutcome outcome =
        applyResult(run.command, roots, reply, afterRun(stem, run.command, run.ids, run.followUps, adopted));
    tracker_.remove(stem);
    lane().hub->end(activityRunKey(stem), activityResultFor(outcome, roots.size(), cliCommandName(run.command)));
    releaseLaneIfIdle();
    deleteFiles(stem);
}

Reloaded ExecuteActions::afterRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids,
                                  const RunFollowUps &choice, bool earlierSession) {
    if (command != CliCommand::Execute || !hasFollowUps(choice)) return nullptr;
    return host_.afterRun(stem, ids, choice, earlierSession);
}

// The paths the run was started with, else those known now. No status: the run
// took minutes, so the first load after it decides the tooltip's baseline.
std::vector<MutationRoot> ExecuteActions::rootsOf(const std::vector<std::string> &ids,
                                                  const std::vector<std::string> &rootPaths) const {
    const std::shared_ptr<const IntakeView> view = lane().view();
    std::vector<MutationRoot> out;
    for (std::size_t i = 0; i < ids.size(); i++) {
        MutationRoot root;
        root.id = ids[i];
        if (i < rootPaths.size()) root.rootPath = rootPaths[i];
        if (const IntakeRecord *r = record(view.get(), root.id)) {
            if (root.rootPath.empty()) root.rootPath = r->rootPath;
            if (r->hasProposal && r->proposal.targetPathState == TargetPathState::Set) root.targetPath = r->proposal.targetPath;
        }
        out.push_back(std::move(root));
    }
    return out;
}

MutationOutcome ExecuteActions::applyResult(CliCommand command, const std::vector<MutationRoot> &roots,
                                            const EnvelopeResult &reply, Reloaded reloaded) {
    const RunSummary summary = summarizeRun(command, roots, reply, style());
    const MutationOutcome &outcome = summary.outcome;
    for (const std::string &id : outcome.succeeded) lane().errors->clear(id);
    for (const auto &[id, text] : outcome.rootErrors) {
        const bool reverted = std::ranges::find(summary.reverted, id) != summary.reverted.end();
        runs_.setRootTooltip(id, text, reverted ? IntakeStatus::Approved : IntakeStatus::Unknown,
                             reply.outcome == CliOutcome::Timeout);
    }
    if (outcome.isError) {
        logError(outcome.consoleLine);
    } else {
        logInfo(outcome.consoleLine);
    }
    lane().refresh(std::move(reloaded));
    return outcome;
}

void ExecuteActions::deleteFiles(const std::string &stem) {
    lane().lane->post([this, stem] {
        const std::size_t n = deleteRunFiles(*host_.runFiles, lane().outputDirectory, stem, style());
        logDebug("execute: deleted " + std::to_string(n) + " file(s) of " + stem);
    });
}

// --- the runs an earlier session left ---

void ExecuteActions::scanLeftovers() {
    if (lane().outputDirectory.empty()) return runs_.runScanDone();
    lane().lane->post([this] {
        auto scan = std::make_shared<Scan>();
        scan->found = scanLeftoverRuns(*host_.runFiles, lane().outputDirectory, host_.live, host_.writer, style());
        for (const LeftoverRun &run : scan->found.finish) {
            scan->replies.push_back(parseDetachedOutput(run.output, run.outputError));
        }
        lane().executor->postMain([this, scan] { onScan(*scan); });
    });
}

void ExecuteActions::onScan(const Scan &scan) {
    if (runs_.stopped()) return;
    const LeftoverScan &found = scan.found;
    if (!found.error.empty()) logError("execute: cannot check for leftover runs: " + found.error);
    for (const std::string &note : found.notes) logDebug("execute: removed " + note);
    if (!found.swept.empty()) {
        logInfo("execute: removed " + std::to_string(found.swept.size()) + " leftover file(s) from " +
                lane().outputDirectory + " that belonged to no run");
    }
    for (const LeftoverRun &run : found.adopt) {
        if (isTagWriteStem(run.stem)) {
            host_.adoptTagWrite(run);
        } else {
            adopt(run);
        }
    }
    for (std::size_t i = 0; i < found.finish.size(); i++) {
        if (isTagWriteStem(found.finish[i].stem)) {
            host_.finishTagWrite(found.finish[i], scan.replies[i]);
        } else {
            finish(found.finish[i], scan.replies[i]);
        }
    }
    runs_.runScanDone();
}

void ExecuteActions::adopt(const LeftoverRun &run) {
    if (!tracker_.adopt(run.stem, run.file)) return;
    if (!holdLane()) logDebug("execute: the lane was busy while adopting " + run.stem);
    const std::string name = cliCommandName(run.file.command);
    const std::string pid = "pid " + std::to_string(run.file.pid);
    const std::vector<std::string> &ids = run.file.ids;
    if (run.byOutput) {
        logDebug(name + ": the run file " + runFileName(run.stem) + " has no pid (written before its start); " + pid +
                 " still has its output open");
    }
    logInfo(name + ": adopted a run from an earlier session: " + pid + ", " + rootCountText(ids.size()) + ": " +
            idList(ids) + " (run file " + runFileName(run.stem) + "); intake commands wait until it ends");
    if (!ids.empty()) {
        const std::string rootPath = run.file.rootPaths.empty() ? std::string() : run.file.rootPaths.front();
        lane().hub->beginRun(run.stem, run.file.command, ids, lane().hub->labelFor(ids.front(), rootPath));
    }
    const TrackedRun &tracked = *tracker_.find(run.stem);
    watches_[run.stem] = host_.watchExit(tracked.pid, tracked.start, lane().lane, [this, stem = run.stem] {
        // On the lane; the output is complete now.
        std::string text, error;
        if (!readRunOutput(*host_.runFiles, lane().outputDirectory, runOutputName(stem), text, error, style())) text.clear();
        auto reply = std::make_shared<const EnvelopeResult>(parseDetachedOutput(text, error));
        lane().executor->postMain([this, stem, reply] {
            if (!runs_.stopped()) onEnded(stem, *reply, true);
        });
    });
}

void ExecuteActions::finish(const LeftoverRun &run, const EnvelopeResult &reply) {
    const std::vector<std::string> &ids = run.file.ids;
    logInfo(std::string(cliCommandName(run.file.command)) + ": a run from an earlier session has ended (" +
            (run.file.provisional ? "no pid recorded" : "pid " + std::to_string(run.file.pid)) + ", " +
            rootCountText(ids.size()) + ": " + idList(ids) + ", run file " + runFileName(run.stem) +
            "); applying its result");
    applyResult(run.file.command, rootsOf(ids, run.file.rootPaths), reply,
                afterRun(run.stem, run.file.command, ids, run.file.followUps, true));
    deleteFiles(run.stem);
}

JL_COMPONENT_END
