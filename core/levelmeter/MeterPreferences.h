//
//  MeterPreferences.h
//  core/levelmeter
//
//  The preferences page as data: its sections and rows with their texts,
//  ranges, choices and rules. The platform's page draws them.
//

#pragma once

#include "common/Settings.h"
#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

// In reading order, the left column first. A heading starts a section. The
// light and the dark well of a colour are two rows, the second on the same
// line; their captions are their units.
std::vector<SettingRow> preferenceRows();

// Which rows show now. A heading goes with the last row of its section.
std::vector<bool> shownRows(std::span<const SettingRow> rows, SettingsStore &store);

// Beside a slider: the note while it is disabled, else the value as it is
// stored, even outside the slider's range.
std::string valueText(const SettingRow &row, SettingsStore &store);

JL_COMPONENT_END
