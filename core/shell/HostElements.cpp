//
//  HostElements.cpp
//  foo_jl_shell
//

#include "shell/HostElements.h"

#include <exception>

JL_COMPONENT_BEGIN(shell)

namespace {

/// Runs `found` on the first element that answers to `name`; what throws
/// ends the search.
void withFirst(HostElements& elements, const std::string& name, bool skipShell, const std::function<void(HostElement&)>& found) {
    if (name.empty()) return;
    try {
        elements.each([&](HostElement& element) {
            if (!element.answersTo(name) || (skipShell && element.isShell())) return true;
            found(element);
            return false;
        });
    } catch (...) {
    }
}

std::string nameForUsers(HostElement& element) {
    std::string name;
    try {
        name = element.displayName();
    } catch (...) {
    }
    return name.empty() ? "(unnamed)" : name;
}

std::string joined(const std::vector<std::string>& items) {
    std::string out;
    for (const std::string& item : items) {
        if (&item != &items.front()) out += ", ";
        out += item;
    }
    return out;
}

// Names from a real UI-Layout.txt and from the core binary, then guesses
// at the core visualisers' layout names (their display names are known:
// Oscilloscope, Peak Meter, VU Meter, Spectrum Analyzer).
constexpr const char* kProbes[] = {
    "splitter", "h-splitter", "tabs", "playlist", "playlist-picker", "playlist-manager",
    "albumlist", "album-list", "library", "albumart", "album-art", "selection-properties",
    "playback-controls", "seekbar", "console", "audiounit", "refacets",
    "oscilloscope", "Oscilloscope", "scope",
    "peakmeter", "peak-meter", "peak_meter", "Peak Meter",
    "vumeter", "vu-meter", "vu_meter", "VU Meter",
    "spectrum-analyzer", "spectrum-analyser", "spectrumanalyzer", "spectrum_analyzer", "Spectrum Analyzer",
    "visualisation", "visualization", "projectM",
};

}  // namespace

bool elementResolves(HostElements& elements, const std::string& name) {
    bool resolves = false;
    withFirst(elements, name, true, [&](HostElement&) { resolves = true; });
    return resolves;
}

std::string elementIdentity(HostElements& elements, const std::string& name) {
    std::string identity;
    withFirst(elements, name, true, [&](HostElement& element) { identity = element.identity(); });
    return identity;
}

std::string elementDisplayName(HostElements& elements, const std::string& name) {
    std::string text;
    withFirst(elements, name, false, [&](HostElement& element) { text = element.displayName(); });
    return text;
}

std::string hostElement(HostElements& elements, const std::string& name, const std::function<bool(HostElement&)>& make) {
    if (name.empty()) return "no element name";
    std::string failure = "not installed";
    try {
        elements.each([&](HostElement& element) {
            if (!element.answersTo(name)) return true;
            if (element.isShell()) failure = "the shell cannot host itself";
            else failure = make(element) ? "" : "the element returned no view controller";
            return false;
        });
    } catch (const std::exception& e) {
        failure = std::string("the element threw: ") + e.what();
    }
    return failure;
}

std::vector<std::string> elementCensus(HostElements& elements, const std::function<void(std::vector<std::string>&)>& sort) {
    std::vector<std::string> names;
    try {
        elements.each([&](HostElement& element) { names.push_back(nameForUsers(element)); return true; });
    } catch (...) {
    }
    sort(names);

    std::vector<std::string> hostable, internal;
    for (const char* probe : kProbes) {
        std::string owner;
        withFirst(elements, probe, false, [&](HostElement& element) { owner = nameForUsers(element); });
        if (owner.empty()) internal.emplace_back(probe);
        else hostable.push_back(std::string(probe) + " -> " + owner);
    }
    return {
        "census: " + std::to_string(names.size()) + " ui_element_mac services: " + joined(names),
        "census: hostable by the shell: " + (hostable.empty() ? "none" : joined(hostable)),
        "census: no ui_element_mac (core-internal or not installed): " + (internal.empty() ? "none" : joined(internal)),
    };
}

JL_COMPONENT_END
