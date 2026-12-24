//
//  ShellLayoutParams.cpp
//  foo_jl_shell
//

#include "shell/ShellLayoutParams.h"
#include "shell/ShellSettings.h"

JL_COMPONENT_BEGIN(shell)

namespace {

std::vector<std::string> splitTrimmed(const std::string& list) {
    std::vector<std::string> items;
    size_t start = 0;
    while (start <= list.size()) {
        size_t comma = list.find(',', start);
        if (comma == std::string::npos) comma = list.size();
        items.push_back(trimmed(list.substr(start, comma - start)));
        start = comma + 1;
    }
    return items;
}

bool isNone(const std::string& value) {
    return value.empty() || equalsIgnoringCase(value, "none");
}

}  // namespace

std::vector<std::string> parseNameList(const std::string& list) {
    std::vector<std::string> names;
    for (const std::string& item : splitTrimmed(list)) {
        if (!isNone(item)) names.push_back(item);
    }
    return names;
}

LayoutParams parseLayoutParams(const std::map<std::string, std::string>& params) {
    LayoutParams out;

    const auto value = [&](const char* key) -> std::optional<std::string> {
        const auto it = params.find(key);
        if (it == params.end()) return std::nullopt;
        return trimmed(it->second);
    };

    if (const auto mode = value("mode")) out.tabs = equalsIgnoringCase(*mode, "tabs");
    if (const auto meter = value("meter")) out.meter = *meter == "1";
    out.chromeGiven = params.count("chrome") > 0;

    // Present and empty: none in window mode, not given in tabs mode (0.2.0).
    const auto given = [&](const char* key) -> std::optional<std::string> {
        auto v = value(key);
        if (v && v->empty() && out.tabs) return std::nullopt;
        return v;
    };

    const auto single = [&](const char* key) -> std::optional<std::string> {
        const auto v = given(key);
        if (!v) return std::nullopt;
        return isNone(*v) ? std::string() : *v;
    };
    out.sidebar = single("sidebar");
    out.controls = single("controls");
    out.seekbar = single("seekbar");

    const auto list = [&](const char* key) -> std::optional<std::vector<std::string>> {
        const auto v = given(key);
        if (!v) return std::nullopt;
        return parseNameList(*v);
    };
    out.inspector = list("inspector");  // B2: biography,jl_fileinfo is two pages
    out.pages = list("pages");
    out.sidebarDrawer = list("sidebar_drawer");
    out.inspectorDrawer = list("inspector_drawer");

    if (const auto titles = given("titles")) {
        // Window mode: none or empty means the built-in labels. Tabs mode
        // keeps 0.2.0's reading, where "none" is a label like any other.
        if (titles->empty() || (!out.tabs && equalsIgnoringCase(*titles, "none"))) {
            out.titles = std::vector<std::string>();
        } else {
            out.titles = splitTrimmed(*titles);
        }
    }

    return out;
}

bool hasRegionKeys(const LayoutParams& params) {
    return params.sidebar || params.inspector || params.controls || params.seekbar ||
           params.pages || params.titles || params.sidebarDrawer || params.inspectorDrawer;
}

JL_COMPONENT_END
