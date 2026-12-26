//
//  IntakeActionFlow.h
//  foo_jl_intake
//
//  The intake context menu in foobar2000: the ActionMenu of the session, with
//  the service, the views, the tag flow, the playlists and the settings. The
//  questions, the processes and the setup sheet are each system's.
//
//  Main thread, but actionErrors().
//

#pragma once

#include <SDK/foobar2000.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "../../../shared/jl_decorator_api.h"
#include "common/Base.h"
#include "common/DateTime.h"
#include "common/Executor.h"
#include "intake/IntakeActionMenu.h"
#include "intake/IntakeAutoScanDriver.h"
#include "intake/IntakeRootErrors.h"

JL_COMPONENT_BEGIN(intake)

// All of it is required.
struct ActionFlowHost {
    // The calls that write and the runs: never cancelled, they outlive
    // foobar2000. The picker's reads: killed at 10 s and at quit.
    std::shared_ptr<ProcessService> calls;
    std::shared_ptr<ProcessService> reads;
    std::shared_ptr<Lane> lane;  // serial: builds and starts the calls
    CliHost cli;
    std::string outputDirectory;  // of the calls' output and the run files

    // The runs (ExecuteHost).
    std::shared_ptr<const LocalCalendar> calendar;
    RunFileAccess *runFiles = nullptr;  // for good
    LivenessCheck live;
    OutputWriterLookup writer;
    WatchExit watchExit;

    // The questions (AskingHost, ExecuteHost, DeleteHost).
    AskReject askReject;
    std::function<AskCollection()> collectionQuestion;
    std::function<AskExecute()> executeQuestion;
    std::function<AskDelete()> deleteQuestion;

    std::function<AutoScanDriver &()> autoScan;  // for good; asked for with the first gc or scan
    std::function<void(const std::string &directory)> startSetup;
    std::function<void()> stopSetup;
};
// From the component's code for each system; asked once, on the main thread.
ActionFlowHost actionFlowHost();

// The session's, for good.
ActionMenu &actionMenu();

// Any thread: the errors of failed commands, by root.
RootErrorStore &actionErrors();

// The menu a host shows for `sel`, and the item it chose. The host releases
// `sel` when this returns.
void buildContextActions(metadb_handle_list_cref sel, pfc::list_t<jl_context_action> &out);
void executeContextAction(uint32_t id, metadb_handle_list_cref sel);

JL_COMPONENT_END
