//
//  ShellSettings.cpp
//  foo_jl_shell
//

#include "ShellSettings.h"

#include <cstring>

namespace jlshell {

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
        {keys::kAppearance, false},
        {keys::kVisElements, false},
    };
    return table;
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

    settings.sidebar = readBool(stored, keys::kShowSidebar, settings.sidebar);
    settings.inspector = readBool(stored, keys::kShowInspector, settings.inspector);
    settings.fullBleed = readBool(stored, keys::kFullBleed, settings.fullBleed);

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

    return settings;
}

}  // namespace jlshell
