//
//  IntakeDeleteActions.h
//  foo_jl_intake
//
//  Delete local copy…: gc for albums that are placed and verified, and only for
//  them, whatever the menu had.
//   - Without confirm_gc at once. Else the albums' sidecars are read, the
//     playlist rows that still play their files are counted (IntakeIncomeSwap),
//     and a DeleteForm asks. One at a time: another request is ignored. A share
//     that has not answered after 10 s ends it, with nothing deleted.
//   - CLI 0.5.0: gc's own list, from `gc <ids> --dry-run`, runs beside the
//     reads. It checks every library copy first, so it often misses its 10 s:
//     the lane is free again then, the question opens on the albums' records,
//     and the list replaces theirs if it comes while the question is open. It
//     changes what is said, never what is deleted. It goes on until its end or
//     the 15-minute cap, so there is one at a time: another Delete waits for it
//     when it covers the same albums, else goes without.
//   - "Swap, then delete" deletes only when no row is left on these files in
//     any playlist, and every row could be checked.
//   - Delete checks the albums, the lane and the configuration again: they may
//     have changed while the question was open.
//
//  Main thread only; the dry run is started on the lane. For good, as LaneRuns.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeDeleteForm.h"
#include "intake/IntakeGcPlan.h"
#include "intake/IntakeIncomeSwap.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeSwapWork.h"

JL_COMPONENT_BEGIN(intake)

// The answer comes once, or never after LaneRuns stop().
using AskDelete = std::function<void(std::shared_ptr<DeleteForm> form, std::function<void(DeleteAnswer answer)> answered)>;

// All of it is required.
struct DeleteHost {
    // Reads them afresh, away from the main thread; `done` on it, with a reply
    // for each, however late.
    std::function<void(std::vector<IntakeRecord> records, std::function<void(std::vector<PlacedFilesReply> replies)> done)>
        readSidecars;
    // Called at the click: the question comes up to 10 s later, and belongs
    // where the menu was. It may answer before it returns.
    std::function<AskDelete()> question;
};

class DeleteActions {
public:
    // `runs`, `swap`: for good.
    DeleteActions(LaneRuns &runs, IncomeSwap &swap, DeleteHost host);
    DeleteActions(const DeleteActions &) = delete;
    DeleteActions &operator=(const DeleteActions &) = delete;

    // `entry` is enabled and has roots. Returns what happened so far, for a
    // log line.
    std::string remove(const ActionEntry &entry);

    // From the click to the end of the swap, or to gc's start.
    bool asking() const { return flow_ != nullptr; }

    // on_quit, after LaneRuns stop().
    void stop() { flow_.reset(); }

private:
    using Roots = std::shared_ptr<const std::vector<MutationRoot>>;
    struct Flow {
        std::uint64_t serial = 0;
        ActionEntry entry;  // only the albums gc may have
        AskDelete ask;
        PlaylistRef playlist;  // the active one at the click: counted and swapped first
        TimerToken limit;
        bool filesRead = false;
        std::unordered_map<std::string, PlacedRootFiles> files;  // by root id, those that were read
        std::vector<GcConfirmRoot> confirm;
        GcIncomeRows income;
        std::uint64_t dryRun = 0;  // the token of the one waited for, 0: none
        std::optional<EnvelopeResult> dryRunReply;  // it came before the sidecars
        Roots dryRunRoots;
        GcListState list;
        std::shared_ptr<DeleteForm> form;  // once it was asked
        bool answered = false;
    };
    using FlowPtr = std::shared_ptr<Flow>;

    const LaneRunsHost &lane() const { return runs_.host(); }
    path::Style style() const { return lane().cli.style; }

    void startDryRun(Flow &flow);
    void startDryRunOnLane(std::uint64_t token, const CliConfig &config, const CliRequest &request);
    Roots endDryRun(std::uint64_t token);
    void releaseDryRun(std::uint64_t token);
    void onList(std::uint64_t token, const Roots &roots, const EnvelopeResult &reply);

    void onSidecars(std::uint64_t serial, const std::vector<PlacedFilesReply> &replies);
    void onLimit(const FlowPtr &flow);
    void ask(const FlowPtr &flow);
    void answered(const FlowPtr &flow, DeleteAnswer answer);
    void swapFirst(const FlowPtr &flow);
    void deleteIfNoRowIsLeft(const FlowPtr &flow);
    void deleteNow(const FlowPtr &flow);
    void refuse(const FlowPtr &flow, const std::string &why);
    void end(const FlowPtr &flow);

    LaneRuns &runs_;
    IncomeSwap &swap_;
    DeleteHost host_;
    FlowPtr flow_;
    std::uint64_t serial_ = 0;
    std::uint64_t dryRunToken_ = 0;  // the dry run that runs, 0: none; it may outlive its flow
    Roots dryRunRoots_;
};

JL_COMPONENT_END
