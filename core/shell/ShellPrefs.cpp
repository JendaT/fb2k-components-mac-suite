//
//  ShellPrefs.cpp
//  foo_jl_shell
//

#include "shell/ShellPrefs.h"

#include "shell/PageHeader.h"
#include "shell/ShellPlan.h"

#include <algorithm>
#include <iterator>

JL_COMPONENT_BEGIN(shell)

namespace {

template <typename Value>
struct Choice {
    Value value;
    const char* title;
    const char* help;
};

constexpr Choice<Preset> kPresets[] = {
    {Preset::BarBottom, "Player bar at the bottom", "Playback controls and a slim waveform in a bar along the bottom."},
    {Preset::WaveTop, "Waveform on top",
     "A large waveform with its time ruler across the top. The playback controls go in a bar along the bottom, or at "
     "the bottom of a column (Playback controls, below)."},
    {Preset::LayoutLine, "From the layout line",
     "The jl_shell line in the layout editor sets the regions: sidebar=, pages=, titles=, inspector=, controls=, "
     "seekbar=, sidebar_drawer=, inspector_drawer=. A region it leaves out gets the default; a drawer it leaves out "
     "gets the tabs chosen under Drawers."},
};

// Where Playback Controls sits under Waveform on top (P13b).
constexpr Choice<ControlsPlace> kControlsPlaces[] = {
    {ControlsPlace::Bar, "Bar along the bottom", ""},
    {ControlsPlace::Sidebar, "Bottom of the sidebar", ""},
    {ControlsPlace::Middle, "Bottom of the middle column", ""},
    {ControlsPlace::Inspector, "Bottom of the inspector", ""},
};

constexpr Choice<Titlebar> kTitlebars[] = {
    {Titlebar::Standard, "Standard", "The panels start below foobar2000's title bar and toolbar."},
    {Titlebar::FullBleed, "Full-bleed", "The background runs under the titlebar; the window title is hidden."},
    {Titlebar::Compact, "Compact",
     "No titlebar strip: the panels reach the top, the window buttons sit over the top-left corner, and Output device "
     "and DSP preset move to a button at the top right. foobar2000's toolbar is hidden while Compact is on."},
};

constexpr const char* kControlsPlaceHelp =
    "Waveform on top only. A side column is 320 pt wide while it holds them; if that column is hidden, they go back "
    "to the bar.";
constexpr const char* kControlsWidthHelp =
    "Room for the controls beside the waveform, which keeps at least 240 pt. Not used under Waveform on top.";
constexpr const char* kChoicesHelp =
    "SimPlaylist with Browser adds a Browser page after the Playlist page (SimPlaylist 2.1 or "
    "later). Under From the layout line, the line's sidebar= and pages= come first.";
constexpr const char* kPanelsHelp = "Set by the layout line.";
constexpr const char* kDrawersHelp =
    "Tabs from left to right; the button at the top right of the sidebar or inspector opens its drawer. "
    "Library is foobar2000's Album List. Under From the layout line, the line's sidebar_drawer= and "
    "inspector_drawer= come first.";
constexpr const char* kPaneHelp =
    "Open or close it with the button at the top right of the playlist; right-click the button to show "
    "Spectrogram in it or over the playlist. Drag the gap above it to resize.";
constexpr const char* kNoLiquidGlassNote = "Before macOS 26, Glass is a translucent window without Liquid Glass.";
constexpr const char* kReduceTransparencyNote = "Reduce transparency is on in System Settings, so Refined is used.";
constexpr const char* kIncreaseContrastNote = "Increase contrast is on in System Settings, so Frosted is used.";
constexpr const char* kNotInstalled = " (not installed)";

constexpr int kNoTab = -1;

struct Drawer {
    const char* key;
    const char* name;
};
constexpr Drawer kDrawers[] = {{keys::kSidebarDrawer, "Sidebar"}, {keys::kInspectorDrawer, "Inspector"}};

std::string noteText(LookNote note) {
    switch (note) {
        case LookNote::None: return "";
        case LookNote::ReduceTransparency: return kReduceTransparencyNote;
        case LookNote::NoLiquidGlass: return kNoLiquidGlassNote;
        case LookNote::IncreaseContrast: return kIncreaseContrastNote;
    }
    return "";
}

void addChoice(PrefsRow& row, int number, std::string title, bool offered = true) {
    row.setting.choices.emplace_back(number, std::move(title));
    row.offered.push_back(offered);
}

template <typename Value, std::size_t N>
void addChoices(PrefsRow& row, const Choice<Value> (&choices)[N], Value shown) {
    for (const Choice<Value>& choice : choices) {
        addChoice(row, static_cast<int>(choice.value), choice.title);
        if (!*choice.help) continue;
        row.helps.emplace_back(choice.help);
        if (choice.value == shown) row.help = choice.help;
    }
}

void setHelp(PrefsRow& row, const char* text, int lines) {
    row.help = text;
    row.helps = {text};
    row.helpLines = lines;
}

PrefsRow heading(const char* title) {
    PrefsRow row;
    row.setting.label = title;
    return row;
}

/// The choice whose element is `element`; the first, the default, for any
/// other name.
template <typename List>
std::size_t indexOf(const List& choices, const std::string& element, std::size_t otherwise) {
    for (std::size_t i = 0; i < choices.size(); ++i) {
        if (element == choices[i].element) return i;
    }
    return otherwise;
}

bool contains(const std::vector<std::string>& list, const std::string& name) {
    return std::find(list.begin(), list.end(), name) != list.end();
}

}  // namespace

void ShellPrefs::load() {
    shown_ = config_.loadSettings();
    drawers_ = {drawerRowFromList(shown_.sidebarDrawer), drawerRowFromList(shown_.inspectorDrawer)};

    installed_.clear();
    const auto check = [&](const std::string& element) { installed_[element] = platform_.installed(element); };
    for (const ElementChoice& choice : sidebarElementChoices()) check(choice.element);
    for (const ElementChoice& choice : playlistElementChoices()) check(choice.element);
    for (const VisCandidate& candidate : visCandidates()) check(candidate.element);
    for (const DrawerCandidate& candidate : drawerCandidates()) check(candidate.element);
    for (const std::string& element : defaultInspector()) check(element);

    // The sidebar's checkbox names the element chosen for it.
    const auto& sidebars = sidebarElementChoices();
    sidebarTitle_ = named(std::string("Sidebar: ") + sidebars[indexOf(sidebars, shown_.sidebarElement, 0)].title, shown_.sidebarElement);

    // The inspector's default pages (B2): it is there when any one is
    // installed, and its checkbox names those, or all when none is.
    std::vector<std::string> pages;
    for (const std::string& element : defaultInspector()) {
        if (installed_[element]) pages.push_back(element);
    }
    inspectorInstalled_ = !pages.empty();
    if (pages.empty()) pages = defaultInspector();
    inspectorTitle_ = "Inspector: " + joinedTitles(pageTitles(pages, {}, [&](const std::string& element) { return platform_.displayName(element); }));
    if (!inspectorInstalled_) inspectorTitle_ += kNotInstalled;

    const SystemFacts facts = platform_.facts();
    liquidGlass_ = facts.liquidGlass;
    styleNote_ = lookNote(facts.reduceTransparency, facts.liquidGlass);
    updateGlass();
}

/// The glass choice counts only while Glass is drawn.
void ShellPrefs::updateGlass() {
    const SystemFacts facts = platform_.facts();
    glassEnabled_ = shown_.look == Look::Glass && !facts.reduceTransparency;
    glassNote_ = glassNote(shown_.look, facts.reduceTransparency, facts.increaseContrast);
}

bool ShellPrefs::change(const PrefsRow& row, double value) {
    const auto& choices = row.setting.choices;
    for (std::size_t i = 0; i < choices.size(); ++i) {
        if (choices[i].first == value && !row.offered[i] && value != shown(row)) return false;
    }
    return changeSetting(row.setting, config_.store(), value);
}

std::string ShellPrefs::named(const std::string& title, const std::string& element) const {
    const auto found = installed_.find(element);
    return found != installed_.end() && found->second ? title : title + kNotInstalled;
}

void ShellPrefs::storeText(const char* key, const std::string& value) {
    config_.saveString(key, value);
    config_.postChanged();
}

void ShellPrefs::storeFlag(const char* key, bool value) {
    config_.saveBool(key, value);
    config_.postChanged();
}

PrefsRow ShellPrefs::choiceRow(const char* key, std::string label, int value, bool enabled, Change change) {
    PrefsRow row;
    row.setting.kind = SettingRow::Kind::Choice;
    row.setting.id = key;
    row.setting.label = std::move(label);
    row.setting.read = [value](SettingsStore&) { return static_cast<double>(value); };
    row.setting.write = [change = std::move(change)](SettingsStore&, double v) { change(static_cast<int>(v)); };
    row.setting.enabled = [enabled](SettingsStore&) { return enabled; };
    return row;
}

PrefsRow ShellPrefs::toggleRow(std::string id, std::string title, bool on, bool enabled, Change change) {
    PrefsRow row = choiceRow("", std::move(title), on, enabled, std::move(change));
    row.setting.kind = SettingRow::Kind::Toggle;
    row.setting.id = std::move(id);
    return row;
}

/// A choice that isn't installed is marked and can't be picked.
PrefsRow ShellPrefs::elementRow(const char* key, std::string label, const std::vector<ElementChoice>& choices,
                                std::string ShellSettings::*field) {
    PrefsRow row = choiceRow(key, label, static_cast<int>(indexOf(choices, shown_.*field, 0)), true,
                             [this, key, &choices, field](int index) { pickElement(key, choices, field, index); });
    row.spokenName = std::move(label);
    for (std::size_t i = 0; i < choices.size(); ++i) {
        addChoice(row, static_cast<int>(i), named(choices[i].title, choices[i].element), installed_[choices[i].element]);
    }
    return row;
}

/// The element in effect again writes nothing. The page reloads either way:
/// the sidebar's checkbox names the new element.
void ShellPrefs::pickElement(const char* key, const std::vector<ElementChoice>& choices, std::string ShellSettings::*field, int index) {
    const std::string element = choices[static_cast<std::size_t>(index)].element;
    if (config_.loadSettings().*field != element) storeText(key, element);
    load();
}

/// One tab of a drawer: None, then every candidate. One in the other drawer
/// can't be picked, since each element has one instance.
PrefsRow ShellPrefs::drawerRow(std::size_t row, std::size_t position) {
    const auto& candidates = drawerCandidates();
    const std::size_t index = indexOf(candidates, drawers_[row][position], candidates.size());
    const std::string name = kDrawers[row].name;
    PrefsRow out = choiceRow("", position == 0 ? name : "", index < candidates.size() ? static_cast<int>(index) : kNoTab, true,
                             [this, row, position](int picked) { pickDrawerTab(row, position, picked); });
    out.setting.id = std::string(kDrawers[row].key) + "." + std::to_string(position);
    out.setting.sameLine = position > 0;
    out.spokenName = name + " drawer, tab " + std::to_string(position + 1);
    addChoice(out, kNoTab, "None");
    const DrawerRow& other = drawers_[1 - row];
    for (std::size_t i = 0; i < candidates.size(); ++i) {
        const std::string element = candidates[i].element;
        const bool elsewhere = std::find(other.begin(), other.end(), element) != other.end();
        addChoice(out, static_cast<int>(i), named(candidates[i].title, element), installed_[element] && !elsewhere);
    }
    return out;
}

/// A candidate already elsewhere in the row swaps with this tab's previous
/// value; the row is stored left to right without None, then reloaded, which
/// compacts it. The shown value again writes nothing.
void ShellPrefs::pickDrawerTab(std::size_t row, std::size_t position, int index) {
    const DrawerRow& before = drawers_[row];
    const std::vector<std::string> list =
        drawerListAfterChoice(before, position, index == kNoTab ? "" : drawerCandidates()[static_cast<std::size_t>(index)].element);
    std::vector<std::string> current;
    std::copy_if(before.begin(), before.end(), std::back_inserter(current), [](const std::string& name) { return !name.empty(); });
    if (list != current) storeText(kDrawers[row].key, visToStored(list));
    load();
}

/// Writes titlebar, and full_bleed beside it so an older build reads
/// something close; the choice in effect writes nothing. Compact picked again
/// still asks a window where it yielded to take it back.
void ShellPrefs::pickTitlebar(Titlebar titlebar) {
    shown_.titlebar = titlebar;
    if (titlebar != config_.loadSettings().titlebar) {
        config_.saveString(keys::kTitlebar, titlebarToStored(titlebar));
        storeFlag(keys::kFullBleed, fullBleedFlagFor(titlebar));
    } else if (titlebar == Titlebar::Compact) {
        config_.compactChosenAgain.notify();
    }
}

std::vector<PrefsRow> ShellPrefs::rows() {
    std::vector<PrefsRow> rows;

    rows.push_back(heading("Layout"));
    rows.push_back(choiceRow(keys::kLayoutPreset, "Layout", static_cast<int>(shown_.preset), true, [this](int value) {
        shown_.preset = static_cast<Preset>(value);
        storeText(keys::kLayoutPreset, presetToStored(shown_.preset));
    }));
    addChoices(rows.back(), kPresets, shown_.preset);
    rows.back().helpLines = 3;
    // Counts only under Waveform on top; the stored choice is kept under the
    // others. The one in effect again writes nothing.
    rows.push_back(choiceRow(keys::kControlsPlace, "Playback controls", static_cast<int>(shown_.controlsPlace),
                             shown_.preset == Preset::WaveTop, [this](int value) {
        shown_.controlsPlace = static_cast<ControlsPlace>(value);
        if (shown_.controlsPlace != config_.loadSettings().controlsPlace) storeText(keys::kControlsPlace, controlsPlaceToStored(shown_.controlsPlace));
    }));
    addChoices(rows.back(), kControlsPlaces, shown_.controlsPlace);
    rows.back().spokenName = rows.back().setting.label;
    setHelp(rows.back(), kControlsPlaceHelp, 2);
    // Under Waveform on top they never share a band.
    rows.push_back(choiceRow(keys::kControlsWidth, "Controls width", 0, shown_.preset != Preset::WaveTop, [this](int value) {
        shown_.controlsWidth = value;
        if (shown_.controlsWidth == config_.loadSettings().controlsWidth) return;
        config_.saveInt(keys::kControlsWidth, value);
        config_.postChanged();
    }));
    SettingRow& width = rows.back().setting;
    width.kind = SettingRow::Kind::Slider;
    width.unit = " pt";
    width.low = kControlsWidth;
    width.high = kControlsWidthMost;
    width.step = 10;
    width.read = [this](SettingsStore&) { return shown_.controlsWidth; };
    rows.back().spokenName = "Playback controls width";
    setHelp(rows.back(), kControlsWidthHelp, 2);
    // Enabled in every preset and with the sidebar off: they are stored
    // defaults, and under From the layout line they fill in what it leaves out.
    rows.push_back(elementRow(keys::kSidebarElement, "Sidebar", sidebarElementChoices(), &ShellSettings::sidebarElement));
    rows.push_back(elementRow(keys::kPlaylistElement, "Playlist page", playlistElementChoices(), &ShellSettings::playlistElement));
    setHelp(rows.back(), kChoicesHelp, 3);

    rows.push_back(heading("Panels"));
    const bool fromLine = shown_.preset == Preset::LayoutLine;
    rows.push_back(toggleRow(keys::kShowSidebar, sidebarTitle_, shown_.sidebar, !fromLine && installed_[shown_.sidebarElement], [this](int on) {
        shown_.sidebar = on != 0;
        storeFlag(keys::kShowSidebar, shown_.sidebar);
    }));
    rows.push_back(toggleRow(keys::kShowInspector, inspectorTitle_, shown_.inspector, !fromLine && inspectorInstalled_, [this](int on) {
        shown_.inspector = on != 0;
        storeFlag(keys::kShowInspector, shown_.inspector);
    }));
    setHelp(rows.back(), kPanelsHelp, 1);
    if (!fromLine) rows.back().help.clear();

    // Enabled in every preset and with a side off, so the stored tabs are
    // kept and can be set ahead.
    rows.push_back(heading("Drawers"));
    for (std::size_t row = 0; row < drawers_.size(); ++row) {
        for (std::size_t position = 0; position < kDrawerTabsMax; ++position) rows.push_back(drawerRow(row, position));
    }
    setHelp(rows.back(), kDrawersHelp, 3);

    // The pane counts in every preset. One that isn't installed keeps its
    // stored state for when it is.
    rows.push_back(heading("Visualisation pane"));
    for (const VisCandidate& candidate : visCandidates()) {
        const std::string element = candidate.element;
        rows.push_back(toggleRow("vis." + element, named(candidate.title, element), contains(shown_.vis, element), installed_[element], [this, element](int on) {
            std::vector<std::string> vis;
            for (const VisCandidate& each : visCandidates()) {
                if (element == each.element ? on != 0 : contains(shown_.vis, each.element)) vis.emplace_back(each.element);
            }
            shown_.vis = vis;
            storeText(keys::kVisElements, visToStored(vis));
        }));
    }
    setHelp(rows.back(), kPaneHelp, 3);

    rows.push_back(heading("Appearance"));
    rows.push_back(choiceRow(keys::kAppearance, "Style", static_cast<int>(shown_.look), true, [this](int value) {
        shown_.look = static_cast<Look>(value);
        updateGlass();
        storeText(keys::kAppearance, lookToStored(shown_.look));
    }));
    rows.back().radios = true;
    addChoice(rows.back(), static_cast<int>(Look::Solid), "Refined");
    addChoice(rows.back(), static_cast<int>(Look::Glass), "Glass");
    // Only what this system can show; its version can't change while running,
    // Reduce Transparency can.
    rows.back().help = noteText(styleNote_);
    if (!liquidGlass_) rows.back().helps.emplace_back(kNoLiquidGlassNote);
    rows.back().helps.emplace_back(kReduceTransparencyNote);
    rows.back().helpLines = 2;

    // Clear changes the panels and the bar's glass; the window's blurred
    // background is the same in both.
    rows.push_back(choiceRow(keys::kGlass, "Glass", static_cast<int>(shown_.glass), glassEnabled_, [this](int value) {
        shown_.glass = static_cast<GlassStyle>(value);
        storeText(keys::kGlass, glassStyleToStored(shown_.glass));
    }));
    rows.back().radios = true;
    addChoice(rows.back(), static_cast<int>(GlassStyle::Frosted), "Frosted");
    addChoice(rows.back(), static_cast<int>(GlassStyle::Clear), "Clear");
    setHelp(rows.back(), kIncreaseContrastNote, 1);
    rows.back().help = noteText(glassNote_);

    rows.push_back(choiceRow(keys::kCornerRadius, "Corners", static_cast<int>(shown_.corners), true, [this](int value) {
        shown_.corners = static_cast<Corners>(value);
        storeText(keys::kCornerRadius, cornersToStored(shown_.corners));
    }));
    rows.back().radios = true;
    addChoice(rows.back(), static_cast<int>(Corners::Standard), "Standard");
    addChoice(rows.back(), static_cast<int>(Corners::Large), "Large");

    rows.push_back(choiceRow(keys::kTitlebar, "Titlebar", static_cast<int>(shown_.titlebar), true,
                             [this](int value) { pickTitlebar(static_cast<Titlebar>(value)); }));
    addChoices(rows.back(), kTitlebars, shown_.titlebar);
    rows.back().spokenName = rows.back().setting.label;
    rows.back().helpLines = 3;
    return rows;
}

JL_COMPONENT_END
