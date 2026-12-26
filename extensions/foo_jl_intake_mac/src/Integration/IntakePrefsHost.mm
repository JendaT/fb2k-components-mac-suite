//
//  IntakePrefsHost.mm
//  foo_jl_intake
//

#include "IntakePrefsHost.h"

#include "../Core/IntakeEnvironment.h"
#include "../Core/IntakeLinkReader.h"
#include "../Core/IntakePathChecks.h"
#include "Bridge.h"
#include "IntakeMounts.h"
#include "IntakeService.h"
#include "IntakeSetupFlow.h"
#include "Services.h"
#include "intake/fb2k/IntakeConfig.h"

#include <sys/stat.h>

namespace intake JL_HIDDEN {

PrefsPageServices prefsPageServices() {
    PrefsPageServices s;
    PrefsHost &h = s.host;
    h.settings = &config::store();
    h.resetSetting = [](const char *key) { config::deleteInt(key); };
    h.settingsChanged = [] {
        [[NSNotificationCenter defaultCenter] postNotificationName:IntakeSettingsDidChangeNotification object:nil];
    };
    h.defaultLogLevel = config::defaultLogLevel();
    h.executor = jl::makeExecutor();
    h.disk.files = cliFilesOnDisk();
    h.disk.checkReadable = checkReadableFile;
    h.disk.checkExecutable = checkExecutable;
    h.disk.checkFolder = checkDirectory;
    h.disk.exists = [](const std::string &path) {
        struct stat st;
        return lstat(path.c_str(), &st) == 0;
    };
    h.disk.mounts = readMountTable;
    h.disk.readLink = posixLinkReader;
    h.home = jl::str(NSHomeDirectory());
    h.environment = processEnvironmentSnapshot;
    h.bundledCli = serviceBundledCli;
    h.status = serviceStatus;
    h.setupBusy = setupFlowBusy;
    h.setupBusyText = setupFlowBusyText;
    h.testCli = serviceTestCli;
    h.reload = [](std::function<void(const LoaderStatus &)> done) { serviceReload(true, std::move(done)); };
    h.doctor = [](std::function<void(const DoctorReply &)> done) {
        serviceDoctor([done = std::move(done)](const ServiceDoctorResult &r) {
            done({r.findings, r.error, r.notRun});
        });
    };
    s.openSetup = setupFlowOpen;
    s.beep = [] { NSBeep(); };
    s.settingsChangedName = IntakeSettingsDidChangeNotification;
    s.setupFlow = setupFlowNotificationObject();
    s.statusChangedName = IntakeStatusDidChangeNotification;
    return s;
}

} // namespace intake
