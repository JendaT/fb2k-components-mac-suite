//
//  MeterDisplay.cpp
//  core/levelmeter
//

#include "levelmeter/MeterDisplay.h"
#include "levelmeter/LevelMeterConfig.h"

JL_COMPONENT_BEGIN(levelmeter)

Layers MeterDisplay::load(SettingsStore &store, bool dark) {
    _settings = loadDisplaySettings(store, dark);
    return {};
}

Layers MeterDisplay::show(const Snapshot &snapshot) {
    // Mono and stereo sources lay the analog faces out differently, so the
    // still layers follow a change.
    const bool changed = (snapshot.channels == 1) != (_snapshot.channels == 1);
    _snapshot = snapshot;
    return { .still = changed, .live = true, .overlay = changed };
}

std::optional<bool> pinnedDark(SettingsStore &store) {
    switch (getColorMode(store)) {
        case ColorModeLight: return false;
        case ColorModeDark: return true;
        default: return std::nullopt;
    }
}

bool hasGlass(SettingsStore &store) { return getConfigBool(store, kKeyGlass, kDefaultGlass); }

std::vector<MenuItem> contextMenu(SettingsStore &store) {
    const auto style = (MeterStyle)getConfigIntClamped(store, kKeyStyle, kDefaultStyle, 0, 1);
    const auto item = [](MenuCommand command, const char *title, bool checked = false) {
        MenuItem i;
        i.id = (int)command;
        i.title = title;
        i.checked = checked;
        return i;
    };
    MenuItem line;
    line.kind = MenuItem::Kind::Separator;
    return { item(MenuCommand::ResetPeaks, "Reset Peaks"),
             item(MenuCommand::ResetLoudness, "Reset Loudness"),
             line,
             item(MenuCommand::Digital, "Digital", style == MeterStyle::Digital),
             item(MenuCommand::Analog, "Analog VU", style == MeterStyle::Analog),
             line,
             item(MenuCommand::Preferences, "Preferences...") };
}

HitArea resetBy(MenuCommand command) {
    switch (command) {
        case MenuCommand::ResetPeaks: return HitArea::Peaks;
        case MenuCommand::ResetLoudness: return HitArea::Loudness;
        default: return HitArea::None;
    }
}

bool chooseStyle(SettingsStore &store, MenuCommand command) {
    if (command != MenuCommand::Digital && command != MenuCommand::Analog) return false;
    setConfigInt(store, kKeyStyle, (int)(command == MenuCommand::Analog ? MeterStyle::Analog : MeterStyle::Digital));
    return true;
}

JL_COMPONENT_END
