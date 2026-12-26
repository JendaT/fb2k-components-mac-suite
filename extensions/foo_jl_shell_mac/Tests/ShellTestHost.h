//
//  ShellTestHost.h
//  foo_jl_shell
//
//  foobar2000 and the other components for tests of the shell's real views:
//  settings in memory, elements that only note when they enter and leave the
//  window, and a mouse button and accessibility settings that the test sets.
//  What happens is written to a trace, one line each.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "shell/fb2k/ShellContext.h"

#include <set>
#include <string>

namespace shelltest {

struct Host {
    std::set<std::string> installed;
    std::optional<bool> playing = true;
    bool mouseDown = false;
    bool reduceMotion = true;
    /// Playback Controls answers to playbackControlsCustomize:, as from 0.3.0 on.
    bool controlsCustomize = false;
    int customized = 0;
    std::string trace;
    /// The most instances of Playback Controls that were in the window at once.
    int controlsNow = 0, controlsMost = 0;

    void note(const std::string& line) { trace += line + "\n"; }
};
Host& host();

/// Everything as new: no stored settings, every element installed.
void reset();

/// Lets the shell's queued work and layout happen, at least `seconds` long.
void settle(NSWindow* window, double seconds = 0);

/// The window's size, the sides' widths and minimums, and each element in
/// the window with its frame from the bottom left, "hidden" without one.
std::string layoutText(NSWindow* window, NSViewController* shell);

NSSplitViewController* outerSplit(NSViewController* shell);

}  // namespace shelltest
