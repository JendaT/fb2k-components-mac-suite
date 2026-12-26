#pragma once
#include "common/Settings.h"

JL_COMPONENT_BEGIN(spectrum)

// The preferences page as data: a choice of presets, then four sections of rows.
// A light and a dark colour share a line; the unit names each of the two.
std::vector<SettingRow> settingsRows();

// Always reads its prompt rather than claiming the current settings match a preset.
SettingRow presetRow();

// The page shows what is stored even where it is out of range: storedSetting()
// in a number field, and storedSettingText() beside a slider whose knob stops
// at the end.

JL_COMPONENT_END
