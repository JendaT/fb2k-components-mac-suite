//
//  IntakeSessionHost.mm
//  foo_jl_intake
//
//  What core's session (fb2k/IntakeSession.h) needs from the Mac, the actions
//  and the auto-scan.
//

#import "../fb2k_sdk.h"

#include "IntakeAutoScanHost.h"
#include "IntakeMounts.h"
#include "IntakeService.h"

#include "../Core/IntakeCliMac.h"
#include "../Core/IntakeEnvironment.h"
#include "../Core/IntakeLoaderServices.h"
#include "../Core/IntakeWatchStreams.h"
#include "Services.h"
#include "intake/fb2k/IntakeActionFlow.h"
#include "intake/fb2k/IntakePlatform.h"

#include <sys/stat.h>

// A class of this component, for +[NSBundle bundleForClass:].
@interface IntakeBundleAnchor : NSObject
@end
@implementation IntakeBundleAnchor
@end

JL_COMPONENT_BEGIN(intake)

namespace {

ServiceSystem systemOnMac() {
    ServiceSystem s;
    s.executor = intakeExecutor();
    s.loader = ::intake::loaderSettingsOnMac();
    s.loader.readMounts = &::intake::readMountTable;
    s.loader.currentEventId = &::intake::currentWatchEventId;
    s.watch = ::intake::watchHostOnMac();
    s.checks = std::make_shared<::intake::ProcessRunner>();
    const char *bundle = [NSBundle bundleForClass:IntakeBundleAnchor.class].bundlePath.fileSystemRepresentation;
    s.bundled = ::intake::bundledCliIn(bundle != nullptr ? std::string(bundle) : std::string());
    s.checkBundled = &::intake::checkBundledCli;
    s.exists = [](const std::string &path) {
        struct stat st;
        return lstat(path.c_str(), &st) == 0;
    };
    s.environment = &::intake::processEnvironmentSnapshot;
    s.observe = &::intake::observeSystem;
    s.statusChanged = [] {
        [NSNotificationCenter.defaultCenter postNotificationName:IntakeStatusDidChangeNotification object:nil];
    };
    return s;
}

LogFilePlace logFileOnMac() {
    LogFilePlace place;
    place.path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000/jl_intake.log"].fileSystemRepresentation;
    place.files = jl::makeFiles();
    place.clock = intakeClock();
    place.calendar = jl::makeCalendar();
    return place;
}

} // anonymous namespace

SessionHost sessionHost() {
    SessionHost host;
    host.system = systemOnMac();
    host.logFile = logFileOnMac();
    host.autoScan = &::intake::autoScanDriver();
    host.errors = &actionErrors();
    host.startRunScan = [] { actionMenu().start(); };
    host.stopActions = [] { actionMenu().shutdown(); };
    return host;
}

JL_COMPONENT_END
