#pragma once

//
// ShellConfig.h
// foo_jl_shell
//
// The shell's settings in foobar2000's configStore, under "foo_jl_shell.".
// Key names and how values read back live in core/shell/ShellSettings.h; this
// layer only moves them in and out of the store. Reads and writes never
// throw: a store error reads as the default and drops the write.
//

#include "shell/ShellSettings.h"

#include <cstdint>
#include <map>
#include <string>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
/// Posted on the main thread by the Preferences page after it writes a
/// setting. Open shells re-read the settings and apply what changed.
static NSString* const JLShellSettingsChangedNotification = @"JLShellSettingsChanged";
/// Posted on the main thread by the Preferences page when Compact is chosen
/// while it is already the stored titlebar (nothing is written): an open
/// shell whose window's Compact yielded to foobar2000's toolbar asks for
/// Compact again.
static NSString* const JLShellCompactChosenAgainNotification = @"JLShellCompactChosenAgain";
#endif

namespace jlshell_config {

inline constexpr const char* kPrefix = "foo_jl_shell.";

/// Every settings key that is stored, as text (ints as decimal). A key that
/// was never written is not in the map.
std::map<std::string, std::string> loadStored();

/// loadStored() read through jl::shell::parseSettings.
jl::shell::ShellSettings loadSettings();

void saveString(const char* key, const char* value);
void saveBool(const char* key, bool value);

/// Shell state (widths): an int under `key`, `fallback` when never written
/// or unreadable. Saving posts no notification.
int64_t loadInt(const char* key, int64_t fallback);
void saveInt(const char* key, int64_t value);

/// Shell state as text (a drawer's selected tab): `fallback` when never
/// written or unreadable. Write it with saveString; no notification.
std::string loadString(const char* key, const char* fallback);

/// A suite key another component writes (core/shell/ShellPages.h, S5), by its
/// full configStore name, no prefix: `fallback` when never written or
/// unreadable. Read only; the shell never writes one.
int64_t loadSuiteInt(const char* fullKey, int64_t fallback);
/// The same as text: "" when never written or unreadable.
std::string loadSuiteString(const char* fullKey);

/// Posts JLShellSettingsChangedNotification. Call on the main thread.
void postSettingsChanged();

}  // namespace jlshell_config
