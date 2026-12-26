//
//  IntakeAutoScanHost.mm
//  foo_jl_intake
//

#import "../fb2k_sdk.h"

#include "IntakeAutoScanHost.h"

#include "../Core/IntakeLinkReader.h"
#include "../Core/IntakeWatchStreams.h"
#include "IntakeActions.h"
#include "IntakeMounts.h"
#include "intake/fb2k/IntakePlatform.h"

#include <sys/stat.h>

namespace intake JL_HIDDEN {

AutoScanDriver &autoScanDriver() {
    static AutoScanDriver *driver = [] {
        AutoScanDriver::Host host;
        host.executor = intakeExecutor();
        host.clock = intakeClock();
        host.readMounts = &readMountTable;
        host.readLink = &posixLinkReader;
        host.isFolder = [](const std::string &path) {
            struct stat st;
            return lstat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
        };
        host.currentEventId = &currentWatchEventId;
        host.laneFree = &actionsLaneFree;
        host.startScan = &actionsStartAutoScan;
        host.afterRunScan = &actionsAfterRunScan;
        return new AutoScanDriver(std::move(host));
    }();
    return *driver;
}

} // namespace intake
