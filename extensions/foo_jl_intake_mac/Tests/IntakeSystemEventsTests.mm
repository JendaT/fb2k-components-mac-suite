//
//  IntakeSystemEventsTests.mm
//  foo_jl_intake
//
//  Which notifications reach the service, and until when.
//
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>

#include "../src/Core/IntakeSystemEvents.h"
#include "TestHarness.h"

static void testNotifications() {
    g_context = "notifications";
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    __block int volumes = 0, settings = 0;
    const auto post = ^{
        [workspace postNotificationName:NSWorkspaceDidMountNotification object:nil];
        [workspace postNotificationName:NSWorkspaceDidUnmountNotification object:nil];
        [center postNotificationName:IntakeSettingsDidChangeNotification object:nil];
        [center postNotificationName:IntakeSettingsDidChangeNotification object:workspace];
        [center postNotificationName:IntakeStatusDidChangeNotification object:nil];
        [workspace postNotificationName:NSWorkspaceDidWakeNotification object:nil];
    };
    std::shared_ptr<void> observers = intake::observeSystem(^{ volumes++; }, ^{ settings++; });
    post();
    // A volume of this Mac may come at the same time.
    CHECK(volumes >= 2, "a mount and an unmount, at once");
    CHECK_EQ(settings, 2, "settings, whoever posts them, at once");
    observers.reset();
    const int before = volumes;
    post();
    CHECK(volumes == before && settings == 2, "none after the end");
    CHECK([IntakeSettingsDidChangeNotification isEqualToString:@"JLIntakeSettingsDidChange"], "its name");
    CHECK([IntakeStatusDidChangeNotification isEqualToString:@"JLIntakeStatusDidChange"], "its name");
}

int main() {
    @autoreleasepool {
        testNotifications();
    }
    TEST_MAIN_END();
}
