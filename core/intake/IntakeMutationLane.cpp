//
//  IntakeMutationLane.cpp
//  foo_jl_intake
//

#include "intake/IntakeMutationLane.h"

JL_COMPONENT_BEGIN(intake)

LaneHolder laneHolderFor(const CliRequest &request) {
    if (!isMutatingCommand(request.command)) return LaneHolder::None;
    // tag-apply --dry-run is read-only (doc 03 v1.3): the read runner, no lane.
    if (request.command == CliCommand::TagApply) return request.dryRun ? LaneHolder::None : LaneHolder::TagWrite;
    // The setup sheet runs its init dry runs one at a time, with no lane.
    if (request.command == CliCommand::Init && request.dryRun) return LaneHolder::None;
    if (request.command == CliCommand::Bootstrap) return LaneHolder::Bootstrap;
    if (request.dryRun) return LaneHolder::DryRun;
    if (request.command == CliCommand::Execute || request.command == CliCommand::Resume) return LaneHolder::Execute;
    if (request.command == CliCommand::Scan) return LaneHolder::Scan;
    return LaneHolder::Mutating;
}

uint64_t MutationLane::acquire(LaneHolder kind) {
    if (kind == LaneHolder::None || busy()) return 0;
    holder_ = kind;
    current_ = next_++;
    return current_;
}

bool MutationLane::reportBudget(uint64_t token) {
    if (token == 0 || token != current_ || holder_ != LaneHolder::DryRun) return false;
    released_.insert(token);
    holder_ = LaneHolder::None;
    current_ = 0;
    return true;
}

bool MutationLane::finish(uint64_t token) {
    if (token == 0) return false;
    if (released_.erase(token)) return false;  // released at its report: the late result is discarded
    if (token != current_) return false;
    holder_ = LaneHolder::None;
    current_ = 0;
    return true;
}

JL_COMPONENT_END
