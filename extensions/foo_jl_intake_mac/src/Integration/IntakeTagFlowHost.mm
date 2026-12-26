//
//  IntakeTagFlowHost.mm
//  foo_jl_intake
//
//  What core's tag review flow (fb2k/IntakeTagFlow.h) needs from the Mac and
//  from the actions.
//

#import "../fb2k_sdk.h"

#include "IntakeActions.h"
#include "IntakeService.h"
#include "intake/fb2k/IntakeActionFlow.h"
#include "intake/fb2k/IntakeTagFlow.h"

#include "../Core/IntakeCliMac.h"
#include "../Core/IntakeRunFiles.h"
#include "../Core/IntakeRunProcesses.h"
#include "../Core/IntakeTagChoicesFiles.h"
#import "../UI/IntakeTagReviewWindow.h"
#include "Services.h"
#include "intake/fb2k/IntakePlatform.h"

#include <unistd.h>

JL_COMPONENT_BEGIN(intake)

TagFlowHost tagFlowHost() {
    TagFlowHost host;
    host.whyNotStartable = [] { return actionMenu().runs().whyNotStartable(); };
    host.acquireLane = [] { return actionMenu().runs().acquireTagWriteLane(); };
    host.releaseLane = [](std::uint64_t token) { actionMenu().runs().releaseLane(token); };
    host.clearRootError = [](const std::string &id) { actionErrors().clear(id); };
    host.setRootTooltip = [](const std::string &id, const std::string &said, IntakeStatus baseline) {
        actionMenu().runs().setRootTooltip(id, said, baseline, false);
    };
    host.config = ::intake::serviceMutationConfig;
    host.incomeFolders = [] { return ::intake::serviceActionInfo().incomeFolders; };
    host.refresh = [] { ::intake::serviceRefreshAfterCommand(); };
    host.outputDirectory = actionMenu().runs().host().outputDirectory;
    // The actions' own, and leaked with them.
    host.writes = {std::shared_ptr<ProcessService>(), &::intake::actionsRunner()};
    host.runFiles = &::intake::posixRunFileAccess();
    host.calendar = jl::makeCalendar();
    host.cli = ::intake::cliHostOnMac();
    host.watchExit = ::intake::watchExitOnMac();
    host.sweepChoices = ::intake::sweepTagChoicesFiles;
    host.session = [] {
        TagSessionServices s;
        s.reads = std::make_shared<::intake::ProcessRunner>();
        s.lookups = std::make_shared<::intake::ProcessRunner>();
        s.choices.write = ::intake::writeTagChoicesFile;
        s.choices.remove = [](const std::string &path) { ::unlink(path.c_str()); };
        s.choices.processId = static_cast<std::uint64_t>(getpid());
        s.makeWindow = [] {
            return ::intake::makeTagReviewWindow(intakeExecutor(), [clock = intakeClock()] {
                return std::chrono::duration<double>(clock->awake()).count();
            });
        };
        return s;
    };
    return host;
}

JL_COMPONENT_END
