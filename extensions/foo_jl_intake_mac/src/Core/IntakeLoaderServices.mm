//
//  IntakeLoaderServices.mm
//  foo_jl_intake
//

#include "IntakeLoaderServices.h"

#include "IntakeCliMac.h"
#include "IntakeLinkReader.h"
#include "IntakeProcess.h"
#include "IntakeSidecarFiles.h"
#include "Services.h"

#include <chrono>

namespace intake JL_HIDDEN {

LoaderSettings loaderSettingsOnMac() {
    LoaderSettings s;
    s.executor = jl::makeExecutor();
    s.processes = std::make_shared<ProcessRunner>();
    s.host = cliHostOnMac();
    s.now = [] { return std::chrono::steady_clock::now(); };
    s.files = &posixSidecarFileAccess();
    s.readLink = &posixLinkReader;
    return s;
}

} // namespace intake
