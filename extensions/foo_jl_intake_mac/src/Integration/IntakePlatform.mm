//
//  IntakePlatform.mm
//  foo_jl_intake
//
//  What core/intake/fb2k needs from the Mac (fb2k/IntakePlatform.h).
//

#import "../fb2k_sdk.h"

#include "IntakeActions.h"
#include "IntakeMounts.h"
#include "intake/fb2k/IntakePlatform.h"
#include "Services.h"

JL_COMPONENT_BEGIN(intake)

std::chrono::steady_clock::time_point steadyNow() {
    return std::chrono::steady_clock::now();
}

// Leaked on purpose, both: rows and fields are still asked for at exit.
std::shared_ptr<Executor> intakeExecutor() {
    static const auto *executor = new std::shared_ptr<Executor>(jl::makeExecutor());
    return *executor;
}

std::shared_ptr<Clock> intakeClock() {
    static const auto *clock = new std::shared_ptr<Clock>(jl::makeClock());
    return *clock;
}

std::vector<MountEntry> mountTable() {
    return ::intake::readMountTable();
}

void buildContextActions(metadb_handle_list_cref sel, pfc::list_t<jl_context_action> &out) {
    ::intake::actionsBuildMenu(sel, out);
}

void executeContextAction(uint32_t id, metadb_handle_list_cref sel) {
    ::intake::actionsExecute(id, sel);
}

JL_COMPONENT_END
