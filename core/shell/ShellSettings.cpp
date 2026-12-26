//
//  ShellSettings.cpp
//  foo_jl_shell
//

#include "shell/ShellSettings.h"

#include "common/Numbers.h"

#include <algorithm>
#include <cstring>

JL_COMPONENT_BEGIN(shell)

namespace {

const std::string* findValue(const std::map<std::string, std::string>& stored, const char* key) {
    const auto it = stored.find(key);
    return it == stored.end() ? nullptr : &it->second;
}

bool readBool(const std::map<std::string, std::string>& stored, const char* key, bool fallback) {
    const std::string* value = findValue(stored, key);
    if (!value) return fallback;
    const std::string text = trimmed(*value);
    if (text == "1") return true;
    if (text == "0") return false;
    return fallback;
}

char lowerAscii(char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
}

bool isDrawerCandidate(const std::string& name) {
    for (const DrawerCandidate& candidate : drawerCandidates()) {
        if (name == candidate.element) return true;
    }
    return false;
}

/// A stored element choice (parseSettings' rule): the trimmed value when it
/// is exactly one of `choices`' elements, otherwise `fallback`.
std::string readChoice(const std::map<std::string, std::string>& stored, const char* key,
                       const std::vector<ElementChoice>& choices, const std::string& fallback) {
    const std::string* value = findValue(stored, key);
    if (!value) return fallback;
    const std::string text = trimmed(*value);
    for (const ElementChoice& choice : choices) {
        if (text == choice.element) return text;
    }
    return fallback;
}

/// A stored drawer list (parseSettings' rule); `fallback` when absent or
/// when no candidate is left.
std::vector<std::string> readDrawer(const std::map<std::string, std::string>& stored, const char* key,
                                    const std::vector<std::string>& fallback);

}  // namespace

std::string trimmed(const std::string& text) {
    const char* const whitespace = " \t";
    const size_t first = text.find_first_not_of(whitespace);
    if (first == std::string::npos) return std::string();
    const size_t last = text.find_last_not_of(whitespace);
    return text.substr(first, last - first + 1);
}

bool equalsIgnoringCase(const std::string& text, const char* other) {
    const size_t length = std::strlen(other);
    if (text.size() != length) return false;
    for (size_t i = 0; i < length; ++i) {
        if (lowerAscii(text[i]) != lowerAscii(other[i])) return false;
    }
    return true;
}

const std::vector<SettingKey>& settingKeys() {
    static const std::vector<SettingKey> table{
        {keys::kLayoutPreset, false},
        {keys::kShowSidebar, true},
        {keys::kShowInspector, true},
        {keys::kFullBleed, true},
        {keys::kTitlebar, false},
        {keys::kAppearance, false},
        {keys::kVisElements, false},
        {keys::kSidebarDrawer, false},
        {keys::kInspectorDrawer, false},
        {keys::kPaneMode, false},
        {keys::kCornerRadius, false},
        {keys::kGlass, false},
        {keys::kSidebarElement, false},
        {keys::kPlaylistElement, false},
        {keys::kControlsPlace, false},
        {keys::kControlsWidth, true},
    };
    return table;
}

const std::vector<ElementChoice>& sidebarElementChoices() {
    static const std::vector<ElementChoice> table{
        {"plorg", "Playlist Organizer"},
        {"playlist-picker", "Playlists (foobar2000)"},
    };
    return table;
}

const std::vector<ElementChoice>& playlistElementChoices() {
    static const std::vector<ElementChoice> table{
        {"simplaylist", "SimPlaylist"},
        {"playlist", "Playlist (foobar2000)"},
        {kSearchPageElement, "SimPlaylist with Browser"},
    };
    return table;
}

const std::vector<DrawerCandidate>& drawerCandidates() {
    static const std::vector<DrawerCandidate> table{
        {"queue_manager", "Queue"},
        {"albumlist", "Library"},
        {"lastfm_scrobbler", "Last.fm"},
        {"tidal-browser", "Tidal"},
        {"cloud_browser", "Cloud"},
    };
    return table;
}

const char* drawerTitle(const std::string& element) {
    for (const DrawerCandidate& candidate : drawerCandidates()) {
        if (element == candidate.element) return candidate.title;
    }
    return "";
}

const std::vector<std::string>& defaultSidebarDrawer() {
    static const std::vector<std::string> list{"queue_manager", "albumlist"};
    return list;
}

const std::vector<std::string>& defaultInspectorDrawer() {
    static const std::vector<std::string> list{"lastfm_scrobbler", "tidal-browser", "cloud_browser"};
    return list;
}

DrawerRow drawerRowFromList(const std::vector<std::string>& list) {
    DrawerRow row;
    for (size_t i = 0; i < row.size() && i < list.size(); ++i) row[i] = list[i];
    return row;
}

std::vector<std::string> drawerListAfterChoice(const DrawerRow& row, size_t position, const std::string& choice) {
    DrawerRow next = row;
    if (position < next.size()) {
        if (!choice.empty()) {
            for (size_t i = 0; i < next.size(); ++i) {
                if (i != position && next[i] == choice) {
                    next[i] = row[position];
                    break;
                }
            }
        }
        next[position] = choice;
    }
    std::vector<std::string> list;
    for (const std::string& name : next) {
        if (!name.empty()) list.push_back(name);
    }
    return list;
}

const std::vector<VisCandidate>& visCandidates() {
    static const std::vector<VisCandidate> table{
        {"spectrum", "Spectrum", PaneKind::Flexible},
        {"vectorscope", "Vectorscope", PaneKind::Square},
    };
    return table;
}

PaneKind paneKindOf(const std::string& element) {
    for (const VisCandidate& candidate : visCandidates()) {
        if (element == candidate.element) return candidate.kind;
    }
    return PaneKind::Flexible;
}

const char* presetToStored(Preset preset) {
    switch (preset) {
        case Preset::WaveTop: return "wave_top";
        case Preset::LayoutLine: return "layout_line";
        case Preset::BarBottom: break;
    }
    return "bar_bottom";
}

const char* lookToStored(Look look) {
    return look == Look::Solid ? "solid" : "glass";
}

const char* paneModeToStored(PaneMode mode) {
    switch (mode) {
        case PaneMode::Spectrogram: return "spectrogram";
        case PaneMode::SpectrogramOverPages: return "spectrogram_over_pages";
        case PaneMode::Vis: break;
    }
    return "vis";
}

const char* cornersToStored(Corners corners) {
    return corners == Corners::Large ? "large" : "standard";
}

const char* glassStyleToStored(GlassStyle glass) {
    return glass == GlassStyle::Clear ? "clear" : "frosted";
}

const char* controlsPlaceToStored(ControlsPlace place) {
    switch (place) {
        case ControlsPlace::Sidebar: return "sidebar";
        case ControlsPlace::Middle: return "middle";
        case ControlsPlace::Inspector: return "inspector";
        case ControlsPlace::Bar: break;
    }
    return "bar";
}

const char* titlebarToStored(Titlebar titlebar) {
    switch (titlebar) {
        case Titlebar::Standard: return "standard";
        case Titlebar::Compact: return "compact";
        case Titlebar::FullBleed: break;
    }
    return "full_bleed";
}

bool fullBleedFlagFor(Titlebar titlebar) {
    return titlebar != Titlebar::Standard;
}

std::string joinedTitles(const std::vector<std::string>& titles) {
    std::string out;
    for (size_t i = 0; i < titles.size(); ++i) {
        if (i > 0) out += (i + 1 == titles.size()) ? " and " : ", ";
        out += titles[i];
    }
    return out;
}

std::string visToStored(const std::vector<std::string>& vis) {
    if (vis.empty()) return "none";
    std::string out;
    for (const std::string& name : vis) {
        if (!out.empty()) out += ',';
        out += name;
    }
    return out;
}

ShellSettings parseSettings(const std::map<std::string, std::string>& stored) {
    ShellSettings settings;

    if (const std::string* value = findValue(stored, keys::kLayoutPreset)) {
        const std::string text = trimmed(*value);
        if (text == "bar_bottom") settings.preset = Preset::BarBottom;
        else if (text == "wave_top") settings.preset = Preset::WaveTop;
        else if (text == "layout_line") settings.preset = Preset::LayoutLine;
    }

    if (const std::string* value = findValue(stored, keys::kAppearance)) {
        const std::string text = trimmed(*value);
        if (text == "glass") settings.look = Look::Glass;
        else if (text == "solid") settings.look = Look::Solid;
    }

    if (const std::string* value = findValue(stored, keys::kPaneMode)) {
        const std::string text = trimmed(*value);
        if (text == "vis") settings.paneMode = PaneMode::Vis;
        else if (text == "spectrogram") settings.paneMode = PaneMode::Spectrogram;
        else if (text == "spectrogram_over_pages") settings.paneMode = PaneMode::SpectrogramOverPages;
    }

    if (const std::string* value = findValue(stored, keys::kCornerRadius)) {
        const std::string text = trimmed(*value);
        if (text == "standard") settings.corners = Corners::Standard;
        else if (text == "large") settings.corners = Corners::Large;
    }

    if (const std::string* value = findValue(stored, keys::kGlass)) {
        const std::string text = trimmed(*value);
        if (text == "frosted") settings.glass = GlassStyle::Frosted;
        else if (text == "clear") settings.glass = GlassStyle::Clear;
    }

    if (const std::string* value = findValue(stored, keys::kControlsPlace)) {
        const std::string text = trimmed(*value);
        if (text == "bar") settings.controlsPlace = ControlsPlace::Bar;
        else if (text == "sidebar") settings.controlsPlace = ControlsPlace::Sidebar;
        else if (text == "middle") settings.controlsPlace = ControlsPlace::Middle;
        else if (text == "inspector") settings.controlsPlace = ControlsPlace::Inspector;
    }

    if (const std::string* value = findValue(stored, keys::kControlsWidth)) {
        if (const auto width = num::parseInt(trimmed(*value))) {
            settings.controlsWidth = std::clamp(static_cast<double>(*width), kControlsWidth, kControlsWidthMost);
        }
    }

    settings.sidebarElement = readChoice(stored, keys::kSidebarElement, sidebarElementChoices(), settings.sidebarElement);
    settings.playlistElement =
        readChoice(stored, keys::kPlaylistElement, playlistElementChoices(), settings.playlistElement);

    settings.sidebar = readBool(stored, keys::kShowSidebar, settings.sidebar);
    settings.inspector = readBool(stored, keys::kShowInspector, settings.inspector);
    // The titlebar choice; without a valid one, the legacy full_bleed int.
    settings.titlebar = readBool(stored, keys::kFullBleed, true) ? Titlebar::FullBleed : Titlebar::Standard;
    if (const std::string* value = findValue(stored, keys::kTitlebar)) {
        const std::string text = trimmed(*value);
        if (text == "standard") settings.titlebar = Titlebar::Standard;
        else if (text == "full_bleed") settings.titlebar = Titlebar::FullBleed;
        else if (text == "compact") settings.titlebar = Titlebar::Compact;
    }

    if (const std::string* value = findValue(stored, keys::kVisElements)) {
        const std::string text = trimmed(*value);
        if (equalsIgnoringCase(text, "none")) {
            settings.vis.clear();
        } else {
            const auto& candidates = visCandidates();
            std::vector<bool> enabled(candidates.size(), false);
            bool any = false;
            size_t start = 0;
            while (start <= text.size()) {
                size_t comma = text.find(',', start);
                if (comma == std::string::npos) comma = text.size();
                const std::string name = trimmed(text.substr(start, comma - start));
                for (size_t i = 0; i < candidates.size(); ++i) {
                    if (name == candidates[i].element) {
                        enabled[i] = true;
                        any = true;
                    }
                }
                start = comma + 1;
            }
            if (any) {
                settings.vis.clear();
                for (size_t i = 0; i < candidates.size(); ++i) {
                    if (enabled[i]) settings.vis.emplace_back(candidates[i].element);
                }
            }
        }
    }

    settings.sidebarDrawer = readDrawer(stored, keys::kSidebarDrawer, settings.sidebarDrawer);
    settings.inspectorDrawer = readDrawer(stored, keys::kInspectorDrawer, settings.inspectorDrawer);

    return settings;
}

namespace {

std::vector<std::string> readDrawer(const std::map<std::string, std::string>& stored, const char* key,
                                    const std::vector<std::string>& fallback) {
    const std::string* value = findValue(stored, key);
    if (!value) return fallback;
    const std::string text = trimmed(*value);
    if (equalsIgnoringCase(text, "none")) return {};
    std::vector<std::string> list;
    size_t start = 0;
    while (start <= text.size() && list.size() < kDrawerTabsMax) {
        size_t comma = text.find(',', start);
        if (comma == std::string::npos) comma = text.size();
        const std::string name = trimmed(text.substr(start, comma - start));
        if (isDrawerCandidate(name) && std::find(list.begin(), list.end(), name) == list.end()) list.push_back(name);
        start = comma + 1;
    }
    return list.empty() ? fallback : list;
}

}  // namespace

JL_COMPONENT_END
