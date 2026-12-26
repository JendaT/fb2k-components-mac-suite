//
//  IntakeAskingActions.cpp
//  foo_jl_intake
//

#include "intake/IntakeAskingActions.h"

#include <utility>
#include <vector>

#include "intake/IntakeCollections.h"
#include "intake/IntakeErrorMap.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

struct AskingActions::Reply {
    CliResult result;
    CollectionsParseResult parsed;  // of an Ok result
    std::vector<std::string> names;
};

AskingActions::AskingActions(LaneRuns &runs, AskingHost host) : runs_(runs), host_(std::move(host)) {}

// --- Reject… ---

std::string AskingActions::reject(const ActionEntry &entry) {
    if (!host_.confirmReject()) return runs_.run(entry, std::string());
    const std::string why = runs_.whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    auto form = std::make_shared<RejectForm>(entry.roots, lastReason_, host_.cli.style);
    rejectsOpen_++;
    host_.askReject(form, [this, entry, form](bool confirmed) {
        rejectsOpen_--;
        if (!confirmed) return logDebug("reject: cancelled in the confirmation");
        lastReason_ = form->choice();
        logDebug("reject: " + runs_.run(entry, form->reason()));
    });
    return "asking for confirmation";
}

// --- Assign to other collection… ---

std::string AskingActions::assignToOther(const ActionEntry &entry) {
    if (assign_) {
        logInfo("assign-other: the collection picker is already open or loading; this request is ignored");
        return "ignored: the collection picker is already open or loading";
    }
    const std::string why = runs_.whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    CliConfig config;
    if (!host_.config(config)) return notRun(entry.action, "intake is not running or has no CLI path");
    auto assign = std::make_shared<Assign>();
    assign->entry = entry;
    assign->ask = host_.collectionQuestion();
    assign_ = assign;
    logDebug("assign-other: loading the collections for " + rootCountText(entry.roots.size()));
    host_.lane->post([this, assign, config = std::make_shared<const CliConfig>(std::move(config))] {
        startCollections(assign, *config);
    });
    return "loading the collections";
}

// On the lane.
void AskingActions::startCollections(const std::shared_ptr<Assign> &assign, const CliConfig &config) {
    CliRequest request;
    request.command = CliCommand::Collections;
    std::string refusal;
    const bool started = startCliCommand(
        *host_.processes, host_.cli, config, request, CliRunOptions(), host_.lane,
        [this, assign](CliBudgetEvent) {
            host_.executor->postMain([this, assign] {
                if (!current(assign)) return;
                // Killed with this report; its end is a late one.
                CliError timeout;
                timeout.code = kErrorCliTimeout;
                timeout.msg = "no answer within 10 s; stopped";
                noQuestion(assign, "collections: " + renderError(timeout));
            });
        },
        [this, assign](CliResult &&result) {
            auto reply = std::make_shared<Reply>();
            reply->result = std::move(result);
            if (reply->result.envelope.outcome == CliOutcome::Ok) {
                reply->parsed = parseCollections(reply->result.envelope.data);
                reply->names = collectionNames(reply->parsed.collections);
            }
            host_.executor->postMain([this, assign, reply] { onCollections(assign, *reply); });
        },
        &refusal);
    if (started) return;
    host_.executor->postMain([this, assign, refusal] {
        if (current(assign)) noQuestion(assign, "collections: not started (" + refusal + ")");
    });
}

void AskingActions::noQuestion(const std::shared_ptr<Assign> &assign, const std::string &cause) {
    logError("assign-other: no picker shown: " + cause);
    if (assign_ == assign) assign_.reset();
}

void AskingActions::onCollections(const std::shared_ptr<Assign> &assign, const Reply &reply) {
    if (runs_.stopped()) return;
    logCliResult(reply.result);
    if (assign_ != assign) return logDebug("assign-other: a late collections result was ignored");
    if (reply.result.envelope.outcome != CliOutcome::Ok) {
        return noQuestion(assign, "collections: " + collectionsFailureText(reply.result.envelope));
    }
    const CollectionsParseResult &parsed = reply.parsed;
    if (!parsed.ok) return noQuestion(assign, "collections: unusable reply (" + parsed.error + ")");
    if (parsed.skipped > 0 || parsed.duplicates > 0) {
        logDebug("collections: " + std::to_string(parsed.skipped) + " entr" + (parsed.skipped == 1 ? "y" : "ies") +
                 " without a usable name skipped, " + std::to_string(parsed.duplicates) + " repeated name(s) dropped");
    }
    if (reply.names.empty()) {
        return noQuestion(assign, parsed.skipped > 0 ? "the CLI lists no usable collection"
                                                     : "the CLI lists no collections");
    }
    auto picker = std::make_shared<CollectionPicker>(assign->entry.roots, reply.names, host_.recentCollections(),
                                                     host_.cli.style);
    assign->ask(picker, [this, assign, picker](bool confirmed) { answered(assign, *picker, confirmed); });
}

void AskingActions::answered(const std::shared_ptr<Assign> &assign, const CollectionPicker &picker, bool confirmed) {
    if (assign_ == assign) assign_.reset();
    if (runs_.stopped()) return;
    if (!confirmed) return logDebug("assign-other: cancelled in the picker");
    const std::string chosen = picker.choice();
    if (chosen.empty()) {
        // An unlisted name never goes to the CLI. The button is disabled then.
        notRun(assign->entry.action, "\"\" is not a listed collection");
        return;
    }
    host_.setRecentCollections(formatRecentCollections(
        updateRecentCollections(parseRecentCollections(host_.recentCollections()), chosen, picker.names())));
    // Checked before the call is made up, for its words.
    const std::string why = runs_.whyNotStartable();
    ActionEntry entry = assign->entry;
    entry.collection = chosen;
    logDebug("assign-other: " + (why.empty() ? runs_.run(entry, std::string()) : notRun(entry.action, why)));
}

JL_COMPONENT_END
