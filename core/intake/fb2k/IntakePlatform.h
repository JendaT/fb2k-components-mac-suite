//
//  IntakePlatform.h
//  foo_jl_intake
//
//  What the component's code for each system supplies to the files here.
//

#pragma once

#include <SDK/foobar2000.h>

#include <chrono>
#include <memory>
#include <string>
#include <vector>

#include "../../../shared/jl_decorator_api.h"
#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeSwapWork.h"

JL_COMPONENT_BEGIN(intake)

// Any thread, and on every row of a share: cheap.
std::chrono::steady_clock::time_point steadyNow();

// The session's, the same ones on every call. The executor on the main thread
// the first time, never while the component loads: where it is made may be
// what it takes for the main thread. The fields are asked for on any thread
// before on_init, so what answers them must not make it.
std::shared_ptr<Executor> intakeExecutor();
std::shared_ptr<Clock> intakeClock();

// Any thread, the main one at a click too: every mounted filesystem, in mount
// order; empty when the table cannot be read. Must not wait for a share.
std::vector<MountEntry> mountTable();

// Any thread but the main one, both: the sidecars, and what is at a path.
// They may wait for a share, and say when it doesn't answer.
SidecarFileAccess &sidecarFiles();
FileProbe probeFile(const std::string &path);

// Main thread: the menu a host shows for `sel`, and the action it chose. The
// table built with the menu holds everything the action needs; one that works
// on rows copies them at once: the host releases `sel` when this returns.
void buildContextActions(metadb_handle_list_cref sel, pfc::list_t<jl_context_action> &out);
void executeContextAction(uint32_t id, metadb_handle_list_cref sel);

JL_COMPONENT_END
