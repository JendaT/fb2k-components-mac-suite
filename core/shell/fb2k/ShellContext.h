//
//  ShellContext.h
//  foo_jl_shell
//
//  What the whole component shares, on foobar2000's services. No SDK header
//  here, so views can include it.
//

#pragma once

#include "common/Executor.h"
#include "shell/QuitState.h"
#include "shell/ShellConfig.h"
#include "shell/ShellLog.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

ShellConfig& config();
QuitState& quitState();
/// The console's lines start with "[JL Shell] ".
ShellLog& shellLog();

/// What the platform brings. Its Main sets it before foobar2000 starts the
/// component's services.
struct ShellPlatform {
    std::shared_ptr<Executor> executor;
    std::function<bool()> mouseButtonDown;  // any button, now
};
void setPlatform(ShellPlatform platform);
const ShellPlatform& platform();

/// Any thread: runs `task` on the main thread later, unless foobar2000 is
/// quitting by then.
void postUnlessQuitting(Task task);

/// Whether something plays, paused included; none if foobar2000 can't say.
std::optional<bool> playing();
/// Told on the main thread after a track began or playback stopped, but not
/// for the stop before another track. Ask playing() then.
ObserverList<>& playbackChanged();

/// Opens the shell's Preferences page. False, with a log line, if
/// foobar2000 can't.
bool showPreferences();

JL_COMPONENT_END
