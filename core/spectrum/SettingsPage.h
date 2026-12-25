#pragma once
#include "common/Settings.h"

JL_COMPONENT_BEGIN(spectrum)

// The preferences page as data: a choice of presets, then four sections of rows.
// A light and a dark colour share a line; the unit names each of the two.
std::vector<SettingRow> settingsRows();

// Always reads kPresetPrompt rather than claiming the current settings match a preset.
SettingRow presetRow();
inline constexpr const char* kPresetPrompt = "Apply preset…";

// The page shows what is stored even where it is out of range: a number field's
// value, and a slider's text while its knob stops at the end.
double fieldValue(const SettingRow& row, SettingsStore& store);
std::string rowText(const SettingRow& row, SettingsStore& store);   // or the note of a disabled row

JL_COMPONENT_END
