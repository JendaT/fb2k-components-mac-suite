//
//  IntakeConfig.h
//  foo_jl_intake
//
//  The settings (IntakeSettings) in foobar2000's configStore
//  (knowledge_base/08; never cfg_var). No call throws: the store may be gone
//  during shutdown, and a value that can't be saved is one log line.
//
//  load() reads every key: once in on_init, and again in IntakeService
//  whenever the preferences page posts IntakeSettingsDidChangeNotification.
//  The values are kept in memory by the caller and never read on the
//  decorate path.
//
//  Thread-safety: configStore calls belong on the main thread.
//

#pragma once

#include <SDK/foobar2000.h>

#include <cstdint>
#include <string>

#include "intake/IntakeSettings.h"

JL_COMPONENT_BEGIN(intake)
namespace config {

// The preferences page's GUID (Tools > Intake, Main.mm get_guid).
// {B5B6AB95-DB13-45D9-A9F1-A85E014C08C8}
inline constexpr GUID kPreferencesPageGuid = {
    0xb5b6ab95, 0xdb13, 0x45d9, {0xa9, 0xf1, 0xa8, 0x5e, 0x01, 0x4c, 0x08, 0xc8}};

// foobar2000's configStore under the rules above; never destroyed. Its keys
// are storedKey's.
SettingsStore &store();

// `key` without the prefix.
int64_t getInt(const char *key, int64_t defaultValue);
std::string getString(const char *key, const char *defaultValue);
void setInt(const char *key, int64_t value);
void setString(const char *key, const std::string &value);
// Removes the key, so it reads as its default again.
void deleteInt(const char *key);

// 1 (Info), or 2 (Debug) in DEBUG builds (PLAN.md 3.9).
int defaultLogLevel();

IntakeSettings load();
IntakePalette loadPalette();

} // namespace config
JL_COMPONENT_END
