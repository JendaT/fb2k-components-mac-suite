//
//  IntakeAskingActions.h
//  foo_jl_intake
//
//  The two actions that ask before they call the CLI on the lane:
//   - Reject…: at once without confirm_reject, else after a RejectForm. The
//     last confirmed reason comes first the next time, for this session only.
//   - Assign to other collection…: `collections` runs first, on its own
//     processes (read-only: killed at 10 s and at quit), then a
//     CollectionPicker. One at a time: another request meanwhile is ignored.
//     A list that fails or is empty gets one Error line and no question. The
//     collection confirmed goes to the front of recent_collections.
//  Nothing is asked for a call that could not start anyway, and whether it can
//  is checked again after the answer: a question holds up auto-scans
//  (asking()), not other clicks.
//
//  Main thread only; `collections` is started and parsed on `host.lane`. For
//  good, as LaneRuns.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeCollectionPicker.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeRejectForm.h"

JL_COMPONENT_BEGIN(intake)

// The user's answer to a question; once, or never after LaneRuns stop().
using Answered = std::function<void(bool confirmed)>;
using AskReject = std::function<void(std::shared_ptr<RejectForm> form, Answered answered)>;
using AskCollection = std::function<void(std::shared_ptr<CollectionPicker> picker, Answered answered)>;

// All of it is required.
struct AskingHost {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Lane> lane;
    std::shared_ptr<ProcessService> processes;
    CliHost cli;  // its style is the paths'
    std::function<bool()> confirmReject;
    std::function<bool(CliConfig &config)> config;  // false: none
    std::function<std::string()> recentCollections;  // the setting, and its new value
    std::function<void(const std::string &)> setRecentCollections;
    // The views. They may answer before they return.
    AskReject askReject;
    // Called at the click: the question comes up to 10 s later, and belongs
    // where the menu was.
    std::function<AskCollection()> collectionQuestion;
};

class AskingActions {
public:
    // `runs`: for good.
    AskingActions(LaneRuns &runs, AskingHost host);
    AskingActions(const AskingActions &) = delete;
    AskingActions &operator=(const AskingActions &) = delete;

    // `entry` is enabled and has roots. Both return what happened so far, for
    // a log line.
    std::string reject(const ActionEntry &entry);
    std::string assignToOther(const ActionEntry &entry);

    // From the click to the answer.
    bool asking() const { return assign_ != nullptr || rejectsOpen_ > 0; }

    // on_quit, after LaneRuns stop(): a `collections` running is killed.
    void stop() { host_.processes->closeReadLane(); }

private:
    struct Assign {
        ActionEntry entry;  // as the menu had it
        AskCollection ask;
    };
    struct Reply;

    void startCollections(const std::shared_ptr<Assign> &assign, const CliConfig &config);
    void onCollections(const std::shared_ptr<Assign> &assign, const Reply &reply);
    void noQuestion(const std::shared_ptr<Assign> &assign, const std::string &cause);
    void answered(const std::shared_ptr<Assign> &assign, const CollectionPicker &picker, bool confirmed);
    bool current(const std::shared_ptr<Assign> &assign) const { return !runs_.stopped() && assign_ == assign; }

    LaneRuns &runs_;
    AskingHost host_;
    std::shared_ptr<Assign> assign_;
    std::size_t rejectsOpen_ = 0;
    std::size_t lastReason_ = SIZE_MAX;  // none confirmed yet
};

JL_COMPONENT_END
