//
//  IntakeLaneRuns.cpp
//  foo_jl_intake
//

#include "intake/IntakeLaneRuns.h"

#include <algorithm>
#include <iterator>
#include <unordered_map>
#include <utility>

#include "intake/IntakeAssignPropose.h"
#include "intake/IntakeCapabilities.h"
#include "intake/IntakeErrorMap.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSetupModel.h"

JL_COMPONENT_BEGIN(intake)

namespace {

const char *const kNoCliPath = "intake is not running or has no CLI path";
const char *const kRunScanRuns = "intake is still checking for an execute run left by an earlier session";
constexpr Millis kChainRetry{2000};

std::vector<std::string> rootPathsOf(const std::vector<MutationRoot> &roots) {
    std::vector<std::string> out;
    for (const MutationRoot &r : roots) out.push_back(r.rootPath);
    return out;
}

} // anonymous namespace

bool reloadTimedOut(const LoaderStatus &status) {
    return status.state == LoaderState::Stale && status.timedOut;
}

std::string rootCountText(std::size_t n) {
    return std::to_string(n) + (n == 1 ? " root" : " roots");
}

std::string idList(const std::vector<std::string> &ids) {
    std::string out;
    for (const std::string &id : ids) out += (out.empty() ? "" : " ") + id;
    return out;
}

std::string notRun(IntakeAction action, const std::string &why) {
    logError(std::string(actionName(action)) + ": not run: " + why);
    return "not run: " + why;
}

ActivityResult activityNotStarted(const std::string &why) {
    ActivityResult r;
    r.succeeded = false;
    r.reason = "not started";
    r.detail = why;
    return r;
}

LaneRuns::LaneRuns(LaneRunsHost host) : host_(std::move(host)) {}

// --- what may start ---

void LaneRuns::runScanDone() {
    runScanDone_ = true;
    for (const std::function<void()> &fn : std::exchange(afterRunScan_, {})) fn();
}

void LaneRuns::afterRunScan(std::function<void()> fn) {
    if (!fn || stopped_) return;
    if (runScanDone_) return fn();
    afterRunScan_.push_back(std::move(fn));
}

ActionContext LaneRuns::context(const IntakeView *view) const {
    const ServiceActionInfo info = host_.info();
    ActionContext c;
    c.cliConfigured = info.running && info.cliConfigured && !stopped_;
    c.inert = view != nullptr && view->isInert();
    c.cli = info.cli;
    c.laneBusy = lane_.busy() || !runScanDone_;
    c.executeRunning = lane_.executeRunning();
    c.scanRunning = lane_.scanRunning();
    c.tagWriteRunning = lane_.tagWriteRunning();
    c.bootstrapRunning = lane_.bootstrapRunning();
    c.stuckTagWritePid = host_.stuckTagWrite();
    c.liveRunIds = host_.liveRunIds();
    c.confirmReject = info.confirmReject;
    c.confirmGc = info.confirmGc;
    return c;
}

std::string LaneRuns::whyNotStartable() const {
    if (stopped_) return "intake is not running";
    const ServiceActionInfo info = host_.info();
    if (!info.running || !info.cliConfigured) return kNoCliPath;
    if (!runScanDone_) return kRunScanRuns;
    switch (lane_.holder()) {
        case LaneHolder::None: return std::string();
        case LaneHolder::Execute: return "another intake command is still running (execute)";
        case LaneHolder::Scan: return "a background scan is running";
        case LaneHolder::TagWrite: return "a tag write is running";
        case LaneHolder::Bootstrap: return "collection maps are being built";
        case LaneHolder::Mutating:
        case LaneHolder::DryRun: break;
    }
    return "another intake command is still running";
}

bool LaneRuns::laneFree() const {
    AutoScanLane lane;
    lane.ready = !stopped_ && runScanDone_;
    lane.busy = lane_.busy();
    lane.followUps = host_.followUps();
    lane.proposeChain = chain_.serial != 0;
    lane.confirmation = host_.asking();
    lane.defersScans = cliDefersScans(host_.info().cli);
    lane.setupHold = setupHold_;
    return autoScanLaneFree(lane);
}

std::uint64_t LaneRuns::acquireTagWriteLane() {
    return stopped_ ? 0 : lane_.acquire(LaneHolder::TagWrite);
}

std::uint64_t LaneRuns::acquireSetupLane(LaneHolder holder, std::string &why) {
    if (stopped_ || !runScanDone_) {
        why = stopped_ ? "Intake is quitting" : "Intake is still starting";
        return 0;
    }
    const std::uint64_t token = lane_.acquire(holder);
    if (token == 0) why = chainLaneHolderText();
    return token;
}

void LaneRuns::releaseLane(std::uint64_t token) {
    if (token != 0) lane_.finish(token);
}

std::string LaneRuns::whyNoBootstrap() const {
    BootstrapLaneInput in;
    in.ready = !stopped_ && runScanDone_;
    in.holder = lane_.holder();
    in.followUps = host_.followUps();
    in.proposeChain = chain_.serial != 0;
    in.confirmation = host_.asking();
    return bootstrapBlocker(in);
}

void LaneRuns::setSetupHold(bool on) {
    if (setupHold_ == on) return;
    setupHold_ = on;
    logDebug(on ? "setup: automatic scans wait for the Maps page" : "setup: automatic scans may run again");
}

// --- one call ---

std::string LaneRuns::run(const ActionEntry &entry, const std::string &reason, std::uint64_t heldToken) {
    const auto refuse = [&](const std::string &why) {
        releaseLane(heldToken);
        return notRun(entry.action, why);
    };
    if (stopped_) {
        releaseLane(heldToken);
        return "not run: intake is not running";
    }
    CliRequest request;
    std::string why;
    if (!requestForEntry(entry, reason, request, &why)) return refuse(why);
    CliConfig config;
    if (!host_.config(config)) return refuse(kNoCliPath);
    if (!runScanDone_) return refuse(kRunScanRuns);
    if (request.command == CliCommand::Propose && heldToken == 0 && request.ids.size() > kProposeChunkSize) {
        if (chain_.serial == 0 && lane_.busy()) return notRun(entry.action, whyNotStartable());
        std::vector<MutationRoot> chained;
        for (const std::string &id : request.ids) {
            const auto r = std::find_if(entry.roots.begin(), entry.roots.end(),
                                        [&id](const ActionRoot &a) { return a.id == id; });
            if (r != entry.roots.end()) chained.push_back({r->id, r->rootPath, r->status, r->targetPath});
        }
        return joinChain(chained, std::string());
    }
    const std::uint64_t token = heldToken != 0 ? heldToken : lane_.acquire(laneHolderFor(request));
    if (token == 0) return notRun(entry.action, whyNotStartable());

    const bool gc = request.command == CliCommand::Gc;
    std::vector<MutationRoot> roots;
    std::string firstLabel;
    for (const ActionRoot &r : entry.roots) {
        // Only the roots the request names, each once: gc's guard may have
        // left some out.
        if (std::find(request.ids.begin(), request.ids.end(), r.id) == request.ids.end()) continue;
        if (std::any_of(roots.begin(), roots.end(), [&r](const MutationRoot &m) { return m.id == r.id; })) continue;
        // gc's E_VERIFY names placed.target_path.
        const std::string &target = gc && !r.placedTargetPath.empty() ? r.placedTargetPath : r.targetPath;
        roots.push_back({r.id, r.rootPath, r.status, target});
        if (firstLabel.empty()) firstLabel = albumLabel(r, host_.cli.style);
    }
    logInfo(std::string(cliCommandName(request.command)) + ": starting for " + rootCountText(request.ids.size()) +
            ": " + idList(request.ids) +
            (request.collection.empty() ? std::string() : " to \"" + request.collection + "\"") +
            (request.reason.empty() ? std::string() : " (with a reason)"));
    ActivityKind kind = ActivityKind::Propose;
    if (activityKindFor(request.command, request.dryRun, kind)) {
        host_.hub->begin(activityLaneKey(token), kind, request.ids.size(), firstLabel);
    }
    if (gc) {
        // Its renames in income folders are no arrivals for the auto-scan.
        if (const std::uint64_t mute = host_.muteGc(rootPathsOf(roots)); mute != 0) {
            gcMuteToken_ = token;
            gcMute_ = mute;
        }
    }
    const std::string started = "started for " + rootCountText(request.ids.size());
    const Part part = request.command == CliCommand::Assign ? Part::AssignThenPropose : Part::Single;
    post(token, std::move(config), std::move(request), std::move(roots), part);
    return started;
}

void LaneRuns::post(std::uint64_t token, CliConfig config, CliRequest request, std::vector<MutationRoot> roots,
                    Part part) {
    host_.lane->post([this, token, config = std::make_shared<const CliConfig>(std::move(config)),
                      request = std::make_shared<const CliRequest>(std::move(request)),
                      roots = std::make_shared<const std::vector<MutationRoot>>(std::move(roots)), part] {
        startOnLane(token, *config, *request, roots, part);
    });
}

// On the lane.
void LaneRuns::startOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request, Roots roots,
                           Part part) {
    CliRunOptions options;
    options.outputDirectory = host_.outputDirectory;
    const CliCommand command = request.command;
    std::string refusal;
    const bool started = startCliCommand(
        *host_.processes, host_.cli, config, request, options, host_.lane,
        [this, token, command, roots, part](CliBudgetEvent event) {
            host_.executor->postMain([=, this] { onBudget(token, command, *roots, event, part); });
        },
        [this, token, command, roots, part](CliResult &&result) {
            host_.executor->postMain([=, this, result = std::make_shared<const CliResult>(std::move(result))] {
                onFinished(token, command, *roots, *result, part);
            });
        },
        &refusal);
    if (!started) host_.executor->postMain([=, this] { onRefused(token, command, refusal, part); });
}

void LaneRuns::reportBudget(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots,
                            CliBudgetEvent event) {
    onBudget(token, command, roots, event, Part::Single);
}

void LaneRuns::refused(std::uint64_t token, CliCommand command, const std::string &refusal) {
    onRefused(token, command, refusal, Part::Single);
}

void LaneRuns::onBudget(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots,
                        CliBudgetEvent event, Part part) {
    if (stopped_) return;
    if (part == Part::ProposeChunk) {
        if (token != chain_.token) return;
        logInfo("propose: " + chunkText(chain_.roots.chunksStarted()) +
                " still running (E_CLI_TIMEOUT: no reply after 10 s; the chunk continues)");
        return;
    }
    if (part == Part::ProposeAfterScan) {
        if (token == scan_.token) logInfo(autoScanProposeBudgetLine(scan_.income));
        return;
    }
    const std::string name = cliCommandName(command);
    if (lane_.reportBudget(token)) {
        // Its status bar entry stays until the answer comes.
        logInfo(name + " dry run: no answer within 10 s; the lane is free again and its late result will be ignored");
        return;
    }
    if (event != CliBudgetEvent::Timeout) return;
    CliError timeout;
    timeout.code = kErrorCliTimeout;
    timeout.msg = "still running after 10 s; it is not stopped, and intake refreshes when it exits";
    const std::string text = name + ": " + renderError(timeout);
    for (const MutationRoot &r : roots) host_.errors->setTimeout(r.id, text, r.status);
    timeoutReported_ = token;
    logError(text + " (" + rootCountText(roots.size()) + ")");
    host_.refresh(nullptr);
}

void LaneRuns::setRootTooltip(const std::string &id, const std::string &text, IntakeStatus baseline, bool timedOut) {
    if (timedOut) {
        host_.errors->setTimeout(id, text, baseline);
    } else {
        host_.errors->set(id, text, baseline);
    }
    logDebug("tooltip " + id + (timedOut ? " until its status changes or Refresh: " : " until its status changes: ") + text);
}

// Each tooltip's baseline is the status its root had when the call was asked
// for, `unknown` for one the call did not name: a root the CLI changed anyway
// drops it at the next load.
void LaneRuns::applyRootErrors(const std::vector<MutationRoot> &roots, const MutationOutcome &outcome, bool timedOut,
                               IntakeStatus unknown) {
    std::unordered_map<std::string, IntakeStatus> before;
    for (const MutationRoot &r : roots) before.emplace(r.id, r.status);
    for (const std::string &id : outcome.succeeded) host_.errors->clear(id);
    for (const auto &[id, text] : outcome.rootErrors) {
        const auto status = before.find(id);
        setRootTooltip(id, text, status == before.end() ? unknown : status->second, timedOut);
    }
}

void LaneRuns::onFinished(std::uint64_t token, CliCommand command, const std::vector<MutationRoot> &roots,
                          const CliResult &result, Part part) {
    if (part == Part::ProposeChunk) return onChunkFinished(token, roots, result);
    endGcMute(token);
    if (stopped_) {
        if (part == Part::ProposeAfterScan) {
            endScanRun(token, ActivityResult(), std::nullopt, AutoScanExit::Finished, false);
        } else if (part != Part::Single) {
            lane_.finish(token);
        }
        return;
    }
    const std::string name = cliCommandName(command);
    logCliResult(result);
    // The assign keeps the lane for its propose.
    const bool proposeNext = part == Part::AssignThenPropose && command == CliCommand::Assign;
    const MutationOutcome outcome =
        summarizeMutation(command, roots, result.envelope, std::string(), host_.cli.style);
    const ActivityResult own = activityResultFor(outcome, roots.size(), name);
    const ActivityResult activity = part == Part::ProposeAfterAssign ? afterAssignResult(token, own)
                                    : part == Part::ProposeAfterScan ? afterScanResult(token, own)
                                                                     : own;
    if (!proposeNext && !lane_.finish(token)) {
        host_.hub->end(activityLaneKey(token), activity);
        logInfo(name + ": a late dry-run result was ignored");
        return;
    }
    if (timeoutReported_ == token) {
        timeoutReported_ = 0;
        for (const MutationRoot &r : roots) host_.errors->clear(r.id);
    }
    applyRootErrors(roots, outcome, result.envelope.outcome == CliOutcome::Timeout, IntakeStatus::Unknown);
    if (outcome.isError && part != Part::ProposeAfterScan) {
        logError(outcome.consoleLine);
    } else {
        logInfo(outcome.consoleLine);
    }
    if (proposeNext) return proposeAfterAssignOrEnd(token, roots, result, outcome, activity);
    if (part == Part::ProposeAfterScan) {
        return endScanRun(token, activity, std::nullopt, AutoScanExit::Finished, true);
    }
    host_.hub->end(activityLaneKey(token), activity);
    host_.refresh(nullptr);
    host_.ended(token);
}

void LaneRuns::onRefused(std::uint64_t token, CliCommand command, const std::string &refusal, Part part) {
    if (part == Part::ProposeChunk) return onChunkRefused(token, refusal);
    const ActivityResult notStarted = activityNotStarted(refusal);
    if (part == Part::ProposeAfterScan) {
        if (!stopped_ && token == scan_.token) {
            logInfo("propose: not started after auto-scan of " + scan_.income + " (" + refusal + ")");
        }
        // The scan before it did run, so this still reloads.
        return endScanRun(token, afterScanResult(token, notStarted), std::nullopt, AutoScanExit::Finished, true);
    }
    endGcMute(token);
    lane_.finish(token);
    host_.hub->end(activityLaneKey(token),
                   part == Part::ProposeAfterAssign ? afterAssignResult(token, notStarted) : notStarted);
    if (stopped_) return;
    // A caller's bug, not a root's error: no tooltip.
    logError(std::string(cliCommandName(command)) + ": not started (" + refusal + ")");
    // The assign before it did run.
    if (part == Part::ProposeAfterAssign) host_.refresh(nullptr);
    host_.ended(token);
}

void LaneRuns::endGcMute(std::uint64_t token) {
    if (token == 0 || token != gcMuteToken_) return;
    gcMuteToken_ = 0;
    host_.unmuteGc(std::exchange(gcMute_, 0));
}

// --- the propose after an assign ---

ActivityResult LaneRuns::afterAssignResult(std::uint64_t token, const ActivityResult &propose) {
    if (assignToken_ != token) return propose;
    assignToken_ = 0;
    return activityAfterAssign(std::exchange(assignResult_, {}), propose);
}

void LaneRuns::proposeAfterAssignOrEnd(std::uint64_t token, const std::vector<MutationRoot> &assigned,
                                       const CliResult &result, const MutationOutcome &outcome,
                                       const ActivityResult &assignResult) {
    const AssignFollowUp next = proposeAfterAssign(assigned, result.envelope.outcome, outcome, result.envelope.errors);
    if (!next.skippedLine.empty()) logDebug(next.skippedLine);
    const auto endRun = [this, token](const ActivityResult &activity) {
        lane_.finish(token);
        host_.hub->end(activityLaneKey(token), activity);
    };
    if (next.propose.empty()) {
        endRun(assignResult);
        host_.refresh(nullptr);
        return;
    }
    if (next.propose.size() > kProposeChunkSize) {
        // The chain's own reload shows what the assign changed.
        endRun(assignResult);
        joinChain(next.roots, " after assign");
        return;
    }
    CliConfig config;
    if (!host_.config(config)) {
        ActivityResult notStarted;
        notStarted.succeeded = false;
        notStarted.reason = "propose not started";
        notStarted.detail = std::string("propose: not run after assign: ") + kNoCliPath;
        logError(notStarted.detail);
        endRun(activityAfterAssign(assignResult, notStarted));
        host_.refresh(nullptr);
        return;
    }
    assignToken_ = token;
    assignResult_ = assignResult;
    CliRequest request;
    request.command = CliCommand::Propose;
    request.ids = next.propose;
    logInfo("propose: starting after assign for " + rootCountText(request.ids.size()) + ": " + idList(request.ids));
    host_.hub->rename(activityLaneKey(token), ActivityKind::AssignThenPropose, request.ids.size(),
                      host_.hub->labelFor(next.roots.front().id, next.roots.front().rootPath));
    post(token, std::move(config), std::move(request), next.roots, Part::ProposeAfterAssign);
}

// --- the chunked propose ---

// Between an execute run's end and its follow-up's gc the lane is free, and a
// chunk taking it then would make the delete refuse and keep the local copies.
bool LaneRuns::chainLaneFree() const {
    return runScanDone_ && !lane_.busy() && !host_.followUps();
}

std::string LaneRuns::chainLaneHolderText() const {
    if (!runScanDone_) return "the check for an execute run left by an earlier session";
    if (!lane_.busy() && host_.followUps()) return "the swap and delete after an execute run";
    const std::string holder = laneHolderText(lane_.holder());
    return holder.empty() ? std::string("busy") : holder;
}

std::string LaneRuns::chunkText(std::size_t number) const {
    return "chunk " + std::to_string(number) + " of " + std::to_string(chain_.roots.chunkCount());
}

void LaneRuns::showChainProgress() {
    const ProposeChainProgress p = chain_.roots.progress();
    const std::string label =
        p.current.id.empty() ? std::string() : host_.hub->labelFor(p.current.id, p.current.rootPath);
    host_.hub->progress(activityChainKey(chain_.serial), p.done, p.total, label);
}

// A reload still on its way then finds another chain, or none.
void LaneRuns::clearChain() {
    reloadRetry_.reset();
    const std::function<void()> done = std::exchange(chain_, {}).done;
    if (done && !stopped_) done();
}

void LaneRuns::stopChain(const std::string &reason, const std::string &shortReason) {
    if (chain_.serial == 0) return;
    ActivityResult stopped;
    stopped.succeeded = false;
    stopped.reason = shortReason.empty() ? reason : shortReason;
    stopped.detail = chain_.roots.stopLine(reason);
    logInfo(stopped.detail);
    host_.hub->end(activityChainKey(chain_.serial), stopped);
    clearChain();
}

void LaneRuns::finishChain() {
    logInfo(chain_.roots.summaryLine());
    const std::string key = activityChainKey(chain_.serial);
    if (const MutationRoot *named = chain_.roots.firstNamed()) {
        host_.hub->rename(key, ActivityKind::Propose, chain_.roots.named(),
                          host_.hub->labelFor(named->id, named->rootPath));
    }
    host_.hub->end(key, chain_.roots.result(), chain_.roots.named());
    clearChain();
}

void LaneRuns::dropChain() {
    if (chain_.serial == 0) return;
    const std::vector<std::string> left = chain_.roots.pendingIds();
    if (!left.empty()) logInfo("propose: " + rootCountText(left.size()) + " not proposed (quit): " + idList(left));
    clearChain();
}

void LaneRuns::retryChainLater() {
    if (!chain_.waitLogged) {
        logInfo("propose: waiting for the lane (" + chainLaneHolderText() + ") before the next chunk");
        chain_.waitLogged = true;
    }
    if (retryArmed_) return;
    retryArmed_ = true;
    retry_ = host_.executor->after(kChainRetry, [this] {
        retryArmed_ = false;
        // A reload on its way runs the next chunk itself, and a chunk running
        // needs no retry. Nor does a reload that waits for its next try.
        if (stopped_ || chain_.serial == 0 || chain_.refresh != 0 || chain_.token != 0 || reloadRetry_) return;
        if (!chainLaneFree()) return retryChainLater();
        refreshThenNextChunk();
    });
}

// The next chunk goes by what the reload reads. A call that held the lane when
// the reload was asked for, or took it before the reload ended, may have
// written after its roots were read: then one more reload comes first.
void LaneRuns::refreshThenNextChunk() {
    reloadRetry_.reset();
    const std::uint64_t serial = chain_.serial;
    const std::uint64_t refresh = ++lastRefresh_;
    chain_.refresh = refresh;
    // The holder now may still write, so it counts as a use after this mark.
    chain_.laneMark = lane_.acquisitions() - (lane_.busy() ? 1 : 0);
    host_.refresh([this, serial, refresh](const LoaderStatus &status) {
        if (stopped_ || chain_.serial != serial || chain_.refresh != refresh) return;
        chain_.refresh = 0;
        if (!chain_.roots.finished() && reloadTimedOut(status) && chain_.reloadsTimedOut < std::size(kReloadRetryWaits)) {
            const Millis wait = kReloadRetryWaits[chain_.reloadsTimedOut++];
            logInfo("propose: the status reload timed out; trying again in " + std::to_string(wait.count() / 1000) + " s");
            reloadRetry_ = host_.executor->after(wait, [this] {
                if (!stopped_) refreshThenNextChunk();
            });
            return;
        }
        chain_.reloadsTimedOut = 0;
        if (!chain_.roots.finished() && status.state != LoaderState::Ready) {
            // The view kept is the old one, without what was just written.
            return stopChain(std::string("the status reload failed (") + loaderStateName(status.state) +
                             (status.error.empty() ? std::string() : ": " + status.error) + ")");
        }
        if (!chain_.roots.finished() && lane_.acquisitions() != chain_.laneMark && chainLaneFree()) {
            return refreshThenNextChunk();
        }
        runNextChunk();
    });
}

void LaneRuns::runNextChunk() {
    if (stopped_ || chain_.serial == 0 || chain_.token != 0 || chain_.refresh != 0) return;
    if (chain_.roots.finished()) return finishChain();
    const std::shared_ptr<const IntakeView> view = host_.view();
    if (!view) return stopChain("no intake data");
    if (view->isInert()) return stopChain("intake is inert: " + view->inertReason());
    CliConfig config;
    if (!host_.config(config)) return stopChain(kNoCliPath);
    const std::uint64_t token = chainLaneFree() ? lane_.acquire(LaneHolder::Mutating) : 0;
    if (token == 0) return retryChainLater();
    ProposeChunk chunk = chain_.roots.nextChunk([&view](const std::string &id) -> std::optional<IntakeStatus> {
        const IntakeRecord *record = view->snapshot().recordForId(id);
        if (record == nullptr) return std::nullopt;
        return record->status;
    });
    if (!chunk.skippedLine.empty()) logDebug(chunk.skippedLine);
    if (chunk.roots.empty()) {
        lane_.finish(token);
        return finishChain();
    }
    chain_.token = token;
    chain_.waitLogged = false;
    CliRequest request;
    request.command = CliCommand::Propose;
    request.ids = chunk.ids();
    logInfo("propose: " + chunkText(chunk.number) + " starting for " + rootCountText(request.ids.size()) + ": " +
            idList(request.ids));
    showChainProgress();
    post(token, std::move(config), std::move(request), std::move(chunk.roots), Part::ProposeChunk);
}

// `origin`: "" (the user's Propose), " after assign", " after auto-scan of
// <income>".
std::string LaneRuns::joinChain(const std::vector<MutationRoot> &roots, const std::string &origin) {
    if (stopped_) return "not run: intake is not running";
    const auto label = [this] {
        const MutationRoot *first = chain_.roots.firstRoot();
        return host_.hub->labelFor(first->id, first->rootPath);
    };
    if (chain_.serial == 0) {
        chain_ = {};
        const std::size_t added = chain_.roots.add(roots);
        if (added == 0) return "nothing to propose";
        chain_.serial = ++lastChain_;
        const std::string what = rootCountText(added) + ", in chunks of " + std::to_string(kProposeChunkSize);
        logInfo("propose: starting" + origin + " for " + what + ": " + idList(chain_.roots.pendingIds()));
        host_.hub->begin(activityChainKey(chain_.serial), ActivityKind::Propose, chain_.roots.total(), label());
        refreshThenNextChunk();
        return "propose: " + what;
    }
    // Roots this chain already failed wait for its end.
    const std::vector<std::string> failedBefore = chain_.roots.failedAmong(roots);
    const std::size_t added = chain_.roots.add(roots);
    std::string what;
    if (added == 0) {
        what = "propose: " + rootCountText(roots.size()) + origin + ": already in the running propose";
        if (!failedBefore.empty()) {
            what += "; " + std::to_string(failedBefore.size()) +
                    " of them failed in it, propose them again after it ends: " + idList(failedBefore);
        }
        logInfo(what);
    } else {
        // The roots added are the last pending ones.
        const std::vector<std::string> pending = chain_.roots.pendingIds();
        const std::vector<std::string> joined(pending.end() - static_cast<std::ptrdiff_t>(added), pending.end());
        what = "propose: " + rootCountText(added) + origin + " join the running propose (" +
               std::to_string(chain_.roots.total()) + " in all)";
        const std::string again =
            failedBefore.empty() ? std::string()
                                 : "; " + rootCountText(failedBefore.size()) +
                                       " failed in it already, propose them again after it ends: " + idList(failedBefore);
        logInfo(what + ": " + idList(joined) + again);
        what += again;
        host_.hub->rename(activityChainKey(chain_.serial), ActivityKind::Propose, chain_.roots.total(), label());
        showChainProgress();
    }
    // A chunk running reloads when it ends.
    if (chain_.token == 0) refreshThenNextChunk();
    return what;
}

void LaneRuns::onChunkFinished(std::uint64_t token, const std::vector<MutationRoot> &roots, const CliResult &result) {
    lane_.finish(token);
    if (stopped_ || token != chain_.token) return;
    chain_.token = 0;
    logCliResult(result);
    const MutationOutcome outcome =
        summarizeMutation(CliCommand::Propose, roots, result.envelope, std::string(), host_.cli.style);
    applyRootErrors(roots, outcome, result.envelope.outcome == CliOutcome::Timeout, IntakeStatus::Resolved);
    const std::string what = outcome.consoleLine.empty()
                                 ? "propose: " + std::string(cliOutcomeName(result.envelope.outcome))
                                 : outcome.consoleLine;
    const std::string line = what + " (" + chunkText(chain_.roots.chunksStarted()) + ")";
    if (outcome.isError && outcome.succeeded.empty()) {
        logError(line);
    } else {
        logInfo(line);
    }
    chain_.roots.record(roots, outcome);
    showChainProgress();
    const ProposeChainStop stop = proposeChainStopFor(result.envelope);
    if (!stop.stop && !chain_.roots.finished()) return refreshThenNextChunk();
    if (stop.stop) {
        stopChain(stop.reason, chain_.roots.stopShortReason(stop));
    } else {
        finishChain();
    }
    host_.refresh(nullptr);
}

void LaneRuns::onChunkRefused(std::uint64_t token, const std::string &refusal) {
    lane_.finish(token);
    if (stopped_ || token != chain_.token) return;
    chain_.token = 0;
    stopChain("not started: " + refusal);
}

// --- the auto-scan ---

AutoScanStart LaneRuns::startAutoScan(const AutoScanJob &job, AutoScanDone done) {
    if (!laneFree()) return AutoScanStart::LaneTaken;
    const std::string &name = job.income.name;
    // The driver asks for no scan while the view is inert; this covers a job
    // checked before that load's status reached it.
    std::shared_ptr<const IntakeView> view = host_.view();
    if (view && view->isInert()) {
        logInfo("auto-scan: " + name + " not started: intake is inert: " + view->inertReason());
        return AutoScanStart::Refused;
    }
    CliConfig config;
    if (!host_.config(config)) {
        logInfo("auto-scan: " + name + " not started: " + kNoCliPath);
        return AutoScanStart::Refused;
    }
    CliRequest request;
    request.command = CliCommand::Scan;
    request.income = name;
    request.incomePath = job.income.path;  // goes instead of a name that begins with '-'
    const std::uint64_t token = lane_.acquire(LaneHolder::Scan);
    if (token == 0) return AutoScanStart::LaneTaken;
    scan_ = {};
    scan_.token = token;
    scan_.job = job.token;
    scan_.income = name;
    scan_.incomePath = job.income.path;
    scan_.done = std::move(done);
    scan_.deferredBefore = job.deferredBefore;
    scan_.view = std::move(view);
    logInfo(autoScanStartLine(name, job.startup, job.rescan));
    host_.hub->begin(activityLaneKey(token), ActivityKind::Scan, 0, name);
    host_.lane->post([this, token, config = std::make_shared<const CliConfig>(std::move(config)),
                      request = std::make_shared<const CliRequest>(std::move(request))] {
        startScanOnLane(token, *config, *request);
    });
    return AutoScanStart::Started;
}

// On the lane.
void LaneRuns::startScanOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request) {
    CliRunOptions options;
    options.outputDirectory = host_.outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        *host_.processes, host_.cli, config, request, options, host_.lane,
        [this, token](CliBudgetEvent) {
            host_.executor->postMain([this, token] {
                if (!stopped_ && token == scan_.token) logInfo(autoScanBudgetLine(scan_.income));
            });
        },
        [this, token](CliResult &&result) {
            host_.executor->postMain([this, token, result = std::make_shared<const CliResult>(std::move(result))] {
                onScanFinished(token, *result);
            });
        },
        &refusal);
    if (!started) host_.executor->postMain([this, token, refusal] { onScanRefused(token, refusal); });
}

void LaneRuns::onScanFinished(std::uint64_t token, const CliResult &result) {
    if (stopped_ || token != scan_.token) {
        return endScanRun(token, ActivityResult(), std::nullopt, AutoScanExit::Finished, false);
    }
    logCliResult(result);
    AutoScanContext context;
    const CliVersionInfo cli = host_.info().cli;
    context.style = host_.cli.style;
    context.defersScans = cliDefersScans(cli);
    context.deferredBefore = scan_.deferredBefore;
    context.rescans = host_.scanWanted(scan_.job);
    if (cliRebuildsGrownRoots(cli) && scan_.view) {
        context.knownRoot = [view = scan_.view](const std::string &id) {
            return view->snapshot().recordForId(id) != nullptr;
        };
    }
    const AutoScanOutcome outcome = autoScanOutcome(scan_.income, result, context);
    scan_.deferred = outcome.deferred;
    logInfo(outcome.line);
    if (outcome.exit != AutoScanExit::Finished) {
        return endScanRun(token, outcome.activity, outcome.newRoots, outcome.exit, true);
    }
    proposeAfterScanOrEnd(token, outcome, result.envelope.outcome);
}

void LaneRuns::onScanRefused(std::uint64_t token, const std::string &refusal) {
    if (!stopped_ && token == scan_.token) {
        logInfo("auto-scan: " + scan_.income + " not started (" + refusal + ")");
    }
    endScanRun(token, activityNotStarted(refusal), std::nullopt, AutoScanExit::Refused, false);
}

ActivityResult LaneRuns::afterScanResult(std::uint64_t token, const ActivityResult &propose) const {
    return scan_.token == token ? activityAfterScan(scan_.result, propose) : propose;
}

void LaneRuns::proposeAfterScanOrEnd(std::uint64_t token, const AutoScanOutcome &outcome, CliOutcome scanOutcome) {
    const ScanFollowUp next = proposeAfterScan(scan_.income, scan_.incomePath, scanOutcome, outcome.reply,
                                               cliReportsBlockers(host_.info().cli), host_.cli.style);
    if (!next.skippedLine.empty()) logDebug(next.skippedLine);
    if (next.propose.empty()) return endScanRun(token, outcome.activity, outcome.newRoots, outcome.exit, true);
    // The view may have turned inert while the scan ran.
    const std::shared_ptr<const IntakeView> view = host_.view();
    CliConfig config;
    std::string why;
    if (view && view->isInert()) {
        why = "intake is inert: " + view->inertReason();
    } else if (!host_.config(config)) {
        why = kNoCliPath;
    }
    if (!why.empty()) {
        ActivityResult notStarted =
            activityNotStarted("propose: not run after auto-scan of " + scan_.income + ": " + why);
        logInfo(notStarted.detail);
        notStarted.kind = ActivityKind::Propose;  // the entry is still the scan's
        return endScanRun(token, activityAfterScan(outcome.activity, notStarted), outcome.newRoots, outcome.exit, true);
    }
    if (next.propose.size() > kProposeChunkSize) {
        // The chain's reload is this run's. With archives left, the driver
        // hears of the end only when the chain has ended: the rescan waits for
        // the last chunk.
        const std::string origin = " after auto-scan of " + scan_.income;
        std::function<void()> afterChain;
        if (!scan_.deferred.empty() && scan_.done) {
            afterChain = [done = std::exchange(scan_.done, nullptr), how = outcome.exit,
                          deferred = std::exchange(scan_.deferred, {})] { done(how, deferred); };
        }
        endScanRun(token, outcome.activity, outcome.newRoots, outcome.exit, false);
        joinChain(next.roots, origin);
        if (chain_.serial != 0) {
            if (afterChain) chain_.done = std::move(afterChain);
        } else if (afterChain) {
            afterChain();
        }
        return;
    }
    scan_.result = outcome.activity;
    CliRequest request;
    request.command = CliCommand::Propose;
    request.ids = next.propose;
    logInfo(autoScanProposeStartLine(scan_.income, request.ids));
    host_.hub->rename(activityLaneKey(token), ActivityKind::ScanThenPropose, request.ids.size(), scan_.income);
    post(token, std::move(config), std::move(request), next.roots, Part::ProposeAfterScan);
}

// Every path that lets go of the scan's token. `count`: the roots it wrote.
void LaneRuns::endScanRun(std::uint64_t token, const ActivityResult &activity, std::optional<std::size_t> count,
                          AutoScanExit how, bool refresh) {
    lane_.finish(token);
    if (token != scan_.token) return;
    const Scan ended = std::exchange(scan_, {});
    host_.hub->end(activityLaneKey(token), activity, count);
    if (stopped_) return;
    if (refresh) host_.refresh(nullptr);
    if (ended.done) ended.done(how, ended.deferred);
}

JL_COMPONENT_END
