//
//  IntakeSetupServices.mm
//  foo_jl_intake
//

#include "IntakeSetupServices.h"

#include "IntakeCliMac.h"
#include "IntakeProcess.h"
#include "IntakeSetupFiles.h"
#include "Services.h"

#include <CoreFoundation/CoreFoundation.h>
#include <sys/stat.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

SetupServices setupServicesOnMac() {
    SetupServices s;
    s.executor = jl::makeExecutor();
    s.processes = std::make_shared<ProcessRunner>();
    s.cli = cliHostOnMac();
    s.cli.executor = s.executor;
    s.disk.kindOf = diskKindOf;
    s.disk.listTopLevelFolders = listTopLevelFolders;
    s.disk.entryExists = [](const std::string &path) {
        struct stat st;
        return lstat(path.c_str(), &st) == 0;
    };
    s.disk.writeSpecFile = writeSetupSpecFile;
    s.disk.removeSpecFile = [](const std::string &dir, const std::string &name) { removeSetupSpecFile(dir, name); };
    s.disk.sweepSpecFiles = [](const std::string &dir) { sweepSetupSpecFiles(dir); };
    s.pid = getpid();
    s.now = [] { return CFAbsoluteTimeGetCurrent(); };
    return s;
}

} // namespace intake
