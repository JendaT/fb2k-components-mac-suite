//
//  MeterDisplay.h
//  core/levelmeter
//
//  What a panel shows: the settings and readings its three layers are drawn
//  from, which of them a change concerns, and its context menu.
//

#pragma once

#include "common/Input.h"
#include "common/Settings.h"
#include "levelmeter/DisplaySettings.h"
#include "levelmeter/MeterEngine.h"
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

// Which part of the meter a click landed on.
enum class HitArea {
    None,
    Peaks,      // readouts, clip lights, level bars: reset maxima
    Loudness,   // loudness bars and figures: reset the measurement
};

// What a draw call covers. Static is what only changes with the settings or
// the size (background, scales, names); Live is the rest, drawn over it.
// Overlay is drawn over Live and also only changes with the settings or the
// size: the analog pivot housing, glass glare and window shadow sit above
// the needles. All draws the three in that order.
enum class Pass {
    All,
    Static,
    Live,
    Overlay,
};

// The layers that have to be drawn again. A new size concerns all of them.
struct Layers {
    bool still = true, live = true, overlay = true;
    bool operator==(const Layers &) const = default;
};

class MeterDisplay {
public:
    // Reads the settings again, for the dark or the light colour set.
    Layers load(SettingsStore &store, bool dark);
    // Takes a new set of readings.
    Layers show(const Snapshot &snapshot);

    const DisplaySettings &settings() const { return _settings; }
    const Snapshot &snapshot() const { return _snapshot; }

private:
    DisplaySettings _settings;
    Snapshot _snapshot;
};

// Whether the panel is always light (false) or dark (true), whatever
// foobar2000's appearance is. The window's own appearance has to follow, so
// that glass and system colours match the colour set. Nothing: as foobar2000.
std::optional<bool> pinnedDark(SettingsStore &store);
bool hasGlass(SettingsStore &store);

enum class MenuCommand : int { ResetPeaks = 1, ResetLoudness, Digital, Analog, Preferences };
std::vector<MenuItem> contextMenu(SettingsStore &store);   // the ids are MenuCommand
HitArea resetBy(MenuCommand command);                      // None: the command resets nothing
// Stores the style the command stands for. False: it stands for none.
bool chooseStyle(SettingsStore &store, MenuCommand command);

JL_COMPONENT_END
