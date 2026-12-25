//
// JLSuitePopover.h - the suite's other components, from any component's
// preferences page: a download button beside the "?" opens a popover that
// lists every released component, installs or updates the ticked ones
// (JLComponentInstaller) and offers the restart.
//
// A page does nothing for it: JLAddPreferencesInfoButton in
// PreferencesCommon.h adds the button through JLSuiteAddButton. A component
// compiles JLSuitePopover.mm and JLComponentInstaller.mm through one-line
// .mm files (docs/jl-dependency.md); without them it does not link.
//

#pragma once

#import <Cocoa/Cocoa.h>

// The button, left of `infoButton`, in the same container
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *container, NSButton *infoButton);

// For the "?" popover: closes it and opens this component's own page
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *infoButton);
