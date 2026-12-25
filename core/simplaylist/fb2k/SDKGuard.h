//
//  SDKGuard.h
//  foo_simplaylist_mac
//
//  One exception guard for entry points that reach the SDK. An exception that escapes into the system's frames, or the
//  host's, terminates the host.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

// Runs body, logs and swallows what it throws, with "[SimPlaylist] <what> failed: " before the reason. False if something
// was thrown. What isn't a C++ exception is caught by the platform's hook (fb2kx::setForeignCatch).
bool runGuarded(const char *what, const std::function<void()> &body) noexcept;

JL_COMPONENT_END
