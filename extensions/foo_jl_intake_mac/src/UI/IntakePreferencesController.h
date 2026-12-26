//
//  IntakePreferencesController.h
//  foo_jl_intake
//
//  The Tools > Intake preferences page (PLAN.md B5, 3.9; doc 04 v1.2
//  "Preferences page"). Programmatic AppKit, registered in Main.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <functional>
#include <string>

#include "../Core/IntakeNames.h"
#include "intake/IntakePrefsModel.h"

namespace intake JL_HIDDEN {

struct PrefsPageServices {
    PrefsHost host;
    // The setup sheet on `window`; false with `why`.
    std::function<bool(NSWindow *window, SetupMode mode, const SetupDefaults &defaults, std::string *why)> openSetup;
    std::function<void()> beep;
    // Posted after a change of the settings: with `setupFlow` as the object
    // by the setup sheet, with nil by this page (PrefsHost::settingsChanged).
    NSNotificationName settingsChangedName = nil;
    id setupFlow = nil;
    // Posted when the loader's status or the setup sheet's busy line changed.
    NSNotificationName statusChangedName = nil;
};

} // namespace intake

@interface IntakePreferencesController : NSViewController
- (instancetype)initWithServices:(const intake::PrefsPageServices &)services;
- (instancetype)init NS_UNAVAILABLE;
@end
