#pragma once
#include "common/Settings.h"

JL_COMPONENT_BEGIN(vectorscope)

// The preferences page, from top to bottom. A Note is the caption of a colour group.
std::vector<SettingRow> scopePage();

// After `changed` was written, whether `row` has to show its value again: a theme sets the colours, and the colours
// decide which theme is named. Whether rows are enabled is asked again after every change.
bool showsAgain(const SettingRow& row, const SettingRow& changed);

// The two crossovers are stored together, whichever was edited, each as its field shows it.
bool storedTogether(const SettingRow& a, const SettingRow& b);

// For a crossover whose field was emptied: stores 0, which is read as the lowest value. changeSetting refuses a typed 0
// like any other number out of range.
void storeEmptied(const SettingRow& row, SettingsStore& store);

JL_COMPONENT_END
