//
//  ShellDependency.mm
//  foo_simplaylist_mac
//
//  See ShellDependency.h.
//

#include "../fb2k_sdk.h"

#import "ShellDependency.h"

#include "../Core/ShellDependencyRules.h"
#include "SDKGuard.h"
#include "ShellTrialService.h"
#import "../UI/SimPlaylistPreferences.h"

JLDependencyManager *simplaylistShellDependency(void) {
    static JLDependencyManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        JLDependencyDescriptor *d = [[JLDependencyDescriptor alloc] init];
        d.component = @(simplaylist::kShellComponentFile);
        d.displayName = @(simplaylist::kShellDisplayName);
        d.tagPrefix = @(simplaylist::kShellReleaseTagPrefix);
        d.assetName = @(simplaylist::kShellReleaseAsset);
        d.minVersion = @(simplaylist::kShellMinVersion);
        d.repository = @(simplaylist::kShellRepository);
        d.dependentName = @(simplaylist::kShellDependentName);
        manager = [JLDependencyManager managerForDescriptor:d];
        manager.serviceAvailable = ^BOOL {
            return simplaylist::shellServiceAvailable(simplaylist::shellElementResolves(),
                                                      simplaylist::loadedShellVersion());
        };
        manager.preferencesPageGUID = SimPlaylistPreferencesPageGUIDString();
        manager.enableFeature = nil;
    });
    return manager;
}

void simplaylistResumeShellDependency(void) {
    simplaylist::runGuarded("Shell dependency: resume after launch", ^{
        [simplaylistShellDependency() resumeAfterLaunch];
    });
}
