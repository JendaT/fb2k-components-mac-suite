#include "playback_controls/ControlsPreferences.h"
#include "playback_controls/PanelModel.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
const PanelKey kLayout{"main"}, kBar{"shell.bar"}, kTop{"shell.top"};

std::string shownBy(ArrangementStore& store, const PanelKey& panel) {
    const std::string chosen = store.choice(panel);
    const std::vector<ArrangementInfo> all = store.list();
    return std::ranges::find(all, chosen, &ArrangementInfo::id) == all.end() ? defaultFor(panel.slot()).id : chosen;
}

SettingRow toggle(const char* key, const char* label, const char* help) {
    return {.kind = SettingRow::Kind::Toggle, .id = key, .label = label, .help = help, .key = key, .fallback = 1};
}
}

std::string firstArrangement(ArrangementStore& store) { return shownBy(store, store.shown(kBar) ? kBar : kLayout); }

std::vector<PanelUse> panelUses(ArrangementStore& store, bool shellInstalled) {
    std::vector<PanelKey> layout{kLayout}, shell;
    if (shellInstalled) shell = {kBar, kTop};
    for (const PanelKey& panel : store.panels()) {
        if (panel == kLayout || panel == kBar || panel == kTop) continue;
        (panel.instance() ? layout : shell).push_back(panel);
    }
    layout.insert(layout.end(), shell.begin(), shell.end());
    std::vector<PanelUse> uses;
    for (const PanelKey& panel : layout) {
        const char* help = panel == kLayout ? "Used by every panel without an id in its layout line."
            : panel == kBar ? "Also used at the bottom of a column." : "";
        uses.push_back({panel, panel.title(), help, shownBy(store, panel)});
    }
    return uses;
}

Prompt deletePrompt(ArrangementStore& store, const ArrangementInfo& arrangement) {
    std::string users;
    for (const PanelKey& panel : store.panels()) {
        if (store.choice(panel) == arrangement.id) users += "\n" + panel.title();
    }
    return {.title = "Delete \"" + arrangement.name + "\"?",
            .message = users.empty() ? "No panel uses it." : "These panels go back to their default:" + users,
            .buttons = {"Delete", "Cancel"}, .cancel = 1, .warning = true};
}

Prompt failedPrompt(const char* what, const Error& error) { return {.title = what, .message = error.message, .warning = true}; }

std::vector<SettingRow> behaviourRows() {
    return {toggle(kVolumeScroll, "Change the volume by scrolling over it",
                   "With the wheel or two fingers, only over the volume control, in foobar2000's own volume step."),
            toggle(kHoldToCustomize, "Hold the mouse on an empty spot to customize", "Never on a control, and not in JL Shell's bar.")};
}

SettingRow sliderColourRow() {
    return {.kind = SettingRow::Kind::Choice, .id = kSliderColour, .label = "Color of the sliders", .key = kSliderColour,
            .choices = {{0, "System accent"}, {1, "Grey"}, {2, "Own color"}}};
}

SettingRow sliderOwnColourRow() {
    return {.kind = SettingRow::Kind::Colour, .id = kSliderOwnColour, .label = "Own color of the sliders", .key = kSliderOwnColour,
            .fallback = kFirstOwnColour, .high = 0xFFFFFFFF,
            .visible = [](SettingsStore& store) { return sliderFill(store).colour == SliderColour::Own; }};
}

double previewWidth(double slider) {
    constexpr double kHolds = 5;
    double width = std::clamp(std::round(slider), kLeastPreview, kMostPreview), distance = kHolds;
    for (const double mark : kPreviewMarks) {
        if (const double d = std::abs(slider - mark); d <= distance) {
            width = mark;
            distance = d;
        }
    }
    return width;
}

JL_COMPONENT_END
