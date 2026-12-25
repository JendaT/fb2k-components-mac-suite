//
//  ShellContext.h
//  foo_jl_shell
//
//  What the whole component shares, on foobar2000's services. No SDK header
//  here, so views can include it.
//

#pragma once

#include "shell/QuitState.h"
#include "shell/ShellConfig.h"
#include "shell/ShellLog.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

ShellConfig& config();
QuitState& quitState();
/// The console's lines start with "[JL Shell] ".
ShellLog& shellLog();

/// Whether something plays, paused included; none if foobar2000 can't say.
std::optional<bool> playing();

JL_COMPONENT_END
