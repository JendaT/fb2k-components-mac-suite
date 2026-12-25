//
//  SpectrogramSettingsPage.h
//
//  The preferences page as data.
//
//  A Heading opens a card, in the left (0) or right (1) column. A Note with a
//  label names what comes next: the rows on its line, or else the lines below
//  it. A Note with only a help text is a hint of its own. A Colour's help is
//  its tooltip; the help of any other row is the hint below its line.
//

#pragma once

#include "common/Settings.h"

JL_COMPONENT_BEGIN(spectrogram)

std::vector<SettingRow> settingsPage();

// Whether the menu of `row` has a line above this choice: Custom, the general
// colormaps and the Spectrum Analyzer's themes are apart.
bool startsGroup(const SettingRow& row, std::int64_t choice);

// The number and the text of a control. As common's settingValue and
// settingText, except that a slider's text and a number field show what is
// stored also when it lies outside the control's range.
double shownNumber(const SettingRow& row, SettingsStore& store);
std::string shownText(const SettingRow& row, SettingsStore& store);

// The rows that show something else after a change of `row`, itself not among
// them, by id.
std::vector<std::string> alsoChanged(const SettingRow& row);

// Both ends of the frequency range, as the two fields hold them. Returns the
// highest frequency that was stored: at least 100 Hz above the lowest.
int setFrequencyRange(SettingsStore& store, int low, int high);

JL_COMPONENT_END
