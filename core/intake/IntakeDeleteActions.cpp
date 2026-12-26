//
//  IntakeDeleteActions.cpp
//  foo_jl_intake
//

#include "intake/IntakeDeleteActions.h"

#include <algorithm>
#include <utility>

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

namespace {

const char *const kNoCliPath = "intake is not running or has no CLI path";
constexpr Millis kReadLimit{10000};

} // anonymous namespace

DeleteActions::DeleteActions(LaneRuns &runs, IncomeSwap &swap, DeleteHost host)
    : runs_(runs), swap_(swap), host_(std::move(host)) {}

std::string DeleteActions::remove(const ActionEntry &entry) {
    ActionEntry eligible = entry;
    eligible.roots = gcEligibleRoots(entry.roots);
    if (eligible.roots.empty()) return notRun(entry.action, "no placed root with placed.verified");
    if (flow_) {
        logInfo("delete-local: the confirmation is already open or being prepared; this request is ignored");
        return "ignored: the delete confirmation is already open or being prepared";
    }
    const std::string why = runs_.whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    const std::shared_ptr<const IntakeView> view = lane().view();
    if (view && view->isInert()) return notRun(entry.action, "intake is inert: " + view->inertReason());
    const ServiceActionInfo info = lane().info();
    if (!info.confirmGc) return "no confirmation (confirm_gc 0); gc: " + runs_.run(eligible, std::string());

    std::vector<IntakeRecord> records;
    for (const ActionRoot &r : eligible.roots) {
        if (const IntakeRecord *record = view ? view->snapshot().recordForId(r.id) : nullptr) records.push_back(*record);
    }
    auto flow = std::make_shared<Flow>();
    flow->serial = ++serial_;
    flow->entry = eligible;
    flow->ask = host_.question();
    flow->playlist = swap_.activePlaylist();
    flow_ = flow;
    if (cliListsGcPaths(info.cli)) startDryRun(*flow);
    const bool dryRun = flow->dryRun != 0;
    lane().hub->begin(activityCensusKey(flow->serial), dryRun ? ActivityKind::DeleteCheck : ActivityKind::DeleteCensus,
                      eligible.roots.size(), albumLabel(eligible.roots.front(), style()));
    host_.readSidecars(std::move(records), [this, serial = flow->serial](std::vector<PlacedFilesReply> replies) {
        onSidecars(serial, replies);
    });
    // Else a share that stops answering would hold up every later click.
    flow->limit = lane().executor->after(kReadLimit, [this, weak = std::weak_ptr<Flow>(flow)] {
        if (const FlowPtr late = weak.lock()) onLimit(late);
    });
    return "reading the file lists of " + rootCountText(eligible.roots.size()) + (dryRun ? ", with a gc dry run" : "");
}

void DeleteActions::end(const FlowPtr &flow) {
    if (flow_ == flow) flow_.reset();
}

void DeleteActions::refuse(const FlowPtr &flow, const std::string &why) {
    notRun(IntakeAction::DeleteLocal, why);
    end(flow);
}

// --- gc's own list (CLI 0.5.0) ---

void DeleteActions::startDryRun(Flow &flow) {
    CliRequest request;
    CliConfig config;
    std::string why;
    const auto failed = [&flow](const std::string &error) {
        flow.list.list = GcList::Failed;
        flow.list.error = error;
    };
    if (!requestForEntry(flow.entry, std::string(), request, &why)) return failed(why);
    if (!lane().config(config)) return failed(kNoCliPath);
    request.dryRun = true;
    std::vector<std::string> running;
    if (dryRunToken_ != 0) {
        for (const MutationRoot &r : *dryRunRoots_) running.push_back(r.id);
    }
    const std::string name = kGcDryRunName;
    switch (gcDryRunUse(request.ids, running)) {
        case GcDryRunUse::Wait:
            logDebug(name + ": the one still running covers " + idList(request.ids) + "; waiting for it");
            flow.dryRun = dryRunToken_;
            return;
        case GcDryRunUse::Without:
            logDebug(name + ": one for " + idList(running) + " is still running; none started for " + idList(request.ids));
            flow.list.list = GcList::OtherAlbum;
            return;
        case GcDryRunUse::Start: break;
    }
    const std::uint64_t token = runs_.lane().acquire(laneHolderFor(request));
    if (token == 0) return failed("another intake command is still running");
    auto roots = std::make_shared<std::vector<MutationRoot>>();
    for (const ActionRoot &r : flow.entry.roots) {
        // gc's E_VERIFY names placed.target_path.
        roots->push_back({r.id, r.rootPath, r.status, r.placedTargetPath.empty() ? r.targetPath : r.placedTargetPath});
    }
    flow.dryRun = dryRunToken_ = token;
    dryRunRoots_ = roots;
    logInfo(name + ": starting for " + rootCountText(request.ids.size()) + ": " + idList(request.ids));
    lane().lane->post([this, token, config = std::make_shared<const CliConfig>(std::move(config)),
                       request = std::make_shared<const CliRequest>(std::move(request))] {
        startDryRunOnLane(token, *config, *request);
    });
}

// On the lane.
void DeleteActions::startDryRunOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request) {
    CliRunOptions options;
    options.outputDirectory = lane().outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        *lane().processes, lane().cli, config, request, options, lane().lane,
        [this, token](CliBudgetEvent) {
            // No tooltip on the albums: nothing waits but a question.
            lane().executor->postMain([this, token] {
                if (!runs_.stopped()) releaseDryRun(token);
            });
        },
        [this, token](CliResult &&result) {
            lane().executor->postMain([this, token, result = std::make_shared<const CliResult>(std::move(result))] {
                const Roots roots = endDryRun(token);
                if (runs_.stopped()) return;
                logCliResult(*result);
                onList(token, roots, result->envelope);
            });
        },
        &refusal);
    if (started) return;
    lane().executor->postMain([this, token, refusal] {
        const Roots roots = endDryRun(token);
        if (runs_.stopped()) return;
        // A caller's bug; the question opens on the records.
        logError(std::string(kGcDryRunName) + ": not started (" + refusal + ")");
        EnvelopeResult failed;
        failed.outcome = CliOutcome::Failed;
        failed.errors.push_back({"E_NOT_STARTED", "not started (" + refusal + ")", std::string(), false});
        onList(token, roots, failed);
    });
}

// The roots it named; null when it is not the one that ran.
DeleteActions::Roots DeleteActions::endDryRun(std::uint64_t token) {
    runs_.lane().finish(token);
    if (dryRunToken_ != token) return nullptr;
    dryRunToken_ = 0;
    return std::exchange(dryRunRoots_, nullptr);
}

void DeleteActions::releaseDryRun(std::uint64_t token) {
    if (token == 0 || !runs_.lane().reportBudget(token)) return;
    logInfo(std::string(kGcDryRunName) +
            ": no answer within 10 s; the lane is free again, and its list is shown if it comes while the "
            "confirmation is open");
}

void DeleteActions::onList(std::uint64_t token, const Roots &roots, const EnvelopeResult &reply) {
    const FlowPtr flow = flow_;
    if (!flow || flow->dryRun != token || !roots) {
        return logDebug(std::string(kGcDryRunName) + ": ended; no confirmation waits for its list");
    }
    flow->dryRun = 0;
    if (!flow->filesRead) {
        flow->dryRunReply = reply;
        flow->dryRunRoots = roots;
        return;
    }
    flow->list = applyGcDryRun(flow->confirm, *roots, reply, style());
    if (!flow->form) return ask(flow);
    if (flow->answered) return;
    flow->form->setMessage(gcConfirmText(flow->confirm, flow->income, flow->list, 10, style()));
    logDebug("delete-local: the confirmation's list is replaced: " +
             gcConfirmSummary(flow->confirm, flow->income, flow->list));
}

// --- the question ---

void DeleteActions::onSidecars(std::uint64_t serial, const std::vector<PlacedFilesReply> &replies) {
    const FlowPtr flow = flow_;
    if (runs_.stopped() || !flow || flow->serial != serial) {
        std::vector<std::string> unread;
        for (const PlacedFilesReply &r : replies) {
            if (!r.ok) unread.push_back(r.error);
        }
        lane().hub->end(activityCensusKey(serial), activityReadsResult(replies.size(), unread));
        return;
    }
    flow->filesRead = true;
    for (const ActionRoot &root : flow->entry.roots) {
        const auto reply = std::ranges::find(replies, root.id, &PlacedFilesReply::id);
        if (reply != replies.end() && reply->ok) {
            flow->confirm.push_back(gcConfirmRoot(root, &reply->files, std::string(), style()));
            flow->files[root.id] = reply->files;
        } else {
            const std::string error = reply != replies.end() ? reply->error : "no longer listed by intake status";
            logDebug("delete-local: no file list for " + root.id + ": " + error);
            flow->confirm.push_back(gcConfirmRoot(root, nullptr, error, style()));
        }
    }
    if (flow->dryRun != 0) return;  // gc's list, or the 10 s, go on
    if (flow->dryRunReply) flow->list = applyGcDryRun(flow->confirm, *flow->dryRunRoots, *flow->dryRunReply, style());
    ask(flow);
}

void DeleteActions::onLimit(const FlowPtr &flow) {
    if (runs_.stopped() || flow_ != flow || flow->form) return;
    releaseDryRun(flow->dryRun);
    if (flow->filesRead) {
        flow->list.list = GcList::Late;
        return ask(flow);
    }
    const std::string why = "the sidecars could not be read within 10 s (the share is not answering)";
    notRun(IntakeAction::DeleteLocal, why + "; no confirmation, nothing deleted");
    ActivityResult timedOut;
    timedOut.succeeded = false;
    timedOut.reason = "no answer within 10 s";
    timedOut.detail = why;
    lane().hub->end(activityCensusKey(flow->serial), timedOut);
    end(flow);
}

void DeleteActions::ask(const FlowPtr &flow) {
    lane().hub->end(activityCensusKey(flow->serial),
                    activityReadsResult(flow->entry.roots.size(), gcUnreadErrors(flow->confirm)));
    if (const std::shared_ptr<const IntakeView> view = lane().view()) {
        flow->income = swap_.count(swap_.census(*view, rootIdSet(flow->entry.roots), flow->playlist), *view, flow->files);
    }
    logDebug("delete-local: confirmation: " + gcConfirmSummary(flow->confirm, flow->income, flow->list));
    flow->form = std::make_shared<DeleteForm>(gcConfirmTitle(flow->entry.roots.size()),
                                              gcConfirmText(flow->confirm, flow->income, flow->list, 10, style()),
                                              flow->income.offerSwap());
    flow->ask(flow->form, [this, flow](DeleteAnswer answer) { answered(flow, answer); });
}

void DeleteActions::answered(const FlowPtr &flow, DeleteAnswer answer) {
    flow->answered = true;
    if (runs_.stopped()) return end(flow);
    switch (answer) {
        case DeleteAnswer::Delete: return deleteNow(flow);
        case DeleteAnswer::SwapThenDelete: return swapFirst(flow);
        case DeleteAnswer::Cancel: break;
    }
    logDebug("delete-local: cancelled in the confirmation");
    end(flow);
}

// --- the delete ---

void DeleteActions::swapFirst(const FlowPtr &flow) {
    if (!flow->income.offerSwap()) return refuse(flow, "\"Swap, then delete\" was not offered; nothing deleted");
    IncomeSwap::All all;
    all.ids = rootIdSet(flow->entry.roots);
    if (const std::shared_ptr<const IntakeView> view = lane().view()) {
        all.playlists = swap_.census(*view, all.ids, flow->playlist).playlists;
    }
    all.done = [this, flow] { deleteIfNoRowIsLeft(flow); };
    all.refused = [this, flow](const std::string &why) {
        refuse(flow, "the swap did not start: " + why);
        return false;
    };
    swap_.swapAll(std::move(all));
}

void DeleteActions::deleteIfNoRowIsLeft(const FlowPtr &flow) {
    const std::shared_ptr<const IntakeView> view = lane().view();
    if (!view) return refuse(flow, "no intake data to check the playlists; nothing deleted");
    const GcIncomeRows left = swap_.count(swap_.census(*view, rootIdSet(flow->entry.roots), flow->playlist), *view);
    if (left.clear()) return deleteNow(flow);
    std::string why;
    if (left.rows > 0) {
        why = std::to_string(left.rows) + " row(s) in " + std::to_string(left.playlists) +
              " playlist(s) still point at the income paths of these roots";
    }
    if (left.unchecked > 0) {
        why += (why.empty() ? "" : "; ") + std::to_string(left.unchecked) +
               " playlist row(s) on a slow volume or under a share link could not be checked";
    }
    refuse(flow, why + "; nothing deleted");
}

// The albums as they are now, then the lane and the configuration, then gc.
void DeleteActions::deleteNow(const FlowPtr &flow) {
    const std::shared_ptr<const IntakeView> view = lane().view();
    // An inert view keeps the last snapshot, which nothing may go by.
    if (view && view->isInert()) return refuse(flow, "intake is inert: " + view->inertReason());
    const GcRecheck recheck = recheckGcRoots(flow->entry.roots, [&view](const std::string &id) {
        return view ? view->snapshot().recordForId(id) : nullptr;
    });
    for (const auto &[id, why] : recheck.dropped) logError("delete-local: " + id + " left out: " + why);
    if (recheck.keep.empty()) return refuse(flow, "every root changed while the confirmation was open");
    const std::string why = runs_.whyNotStartable();
    if (!why.empty()) return refuse(flow, why);
    ActionEntry kept = flow->entry;
    kept.roots = recheck.keep;
    logDebug("delete-local: " + runs_.run(kept, std::string()));
    end(flow);
}

JL_COMPONENT_END
