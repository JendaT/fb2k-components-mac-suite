//
//  IntakeSystemEvents.h
//  foo_jl_intake
//
//  What the service (core's IntakeService) hears of on the Mac: volumes from
//  NSWorkspace, and settings from the preferences page and the setup flow.
//

#pragma once

#import <Foundation/Foundation.h>

#include <memory>

#include "IntakeNames.h"
#include "common/Executor.h"

// Main thread, posted by the preferences page after it wrote a setting.
FOUNDATION_EXPORT NSNotificationName const IntakeSettingsDidChangeNotification;
// Main thread, posted by the service after the loader's status changed.
FOUNDATION_EXPORT NSNotificationName const IntakeStatusDidChangeNotification;

namespace intake JL_HIDDEN {

// Main thread. Calls both on the main thread until the result goes: at once
// when the notification is posted there.
std::shared_ptr<void> observeSystem(jl::Task volumesChanged, jl::Task settingsChanged);

} // namespace intake
