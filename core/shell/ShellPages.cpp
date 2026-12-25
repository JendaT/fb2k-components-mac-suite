//
//  ShellPages.cpp
//  foo_jl_shell
//

#include "shell/ShellPages.h"

#include "shell/ShellSettings.h"

#include <initializer_list>

JL_COMPONENT_BEGIN(shell)

namespace {

int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

bool storableName(const std::string& name) {
    return !name.empty() && name.find(',') == std::string::npos && name.find('=') == std::string::npos;
}

int firstIndexOf(const std::vector<std::string>& pages, std::initializer_list<const char*> elements) {
    for (size_t i = 0; i < pages.size(); ++i) {
        for (const char* element : elements) {
            if (pages[i] == element) return (int)i;
        }
    }
    return -1;
}

}  // namespace

PageFolds parsePageFolds(const std::string& stored) {
    PageFolds folds;
    size_t start = 0;
    while (start <= stored.size()) {
        size_t end = stored.find(',', start);
        if (end == std::string::npos) end = stored.size();
        const std::string entry = stored.substr(start, end - start);
        const size_t equals = entry.find('=');
        if (equals != std::string::npos) {
            const std::string name = trimmed(entry.substr(0, equals));
            const std::string value = trimmed(entry.substr(equals + 1));
            if (!name.empty() && (value == "0" || value == "1")) folds[name] = value == "1";
        }
        start = end + 1;
    }
    return folds;
}

std::string pageFoldsToStored(const PageFolds& folds) {
    std::string stored;
    for (const auto& [name, open] : folds) {
        if (!storableName(name)) continue;
        if (!stored.empty()) stored += ',';
        stored += name;
        stored += open ? "=1" : "=0";
    }
    return stored;
}

bool foldFollowsPage(bool hasBrowserPage, bool overlay) {
    return hasBrowserPage && !overlay;
}

bool pageWantsPaneOpen(const PageFolds& folds, const std::string& element, bool shared) {
    const auto own = folds.find(element);
    if (own != folds.end()) return own->second;
    if (element == kSearchPageElement) return false;
    return shared;
}

PageFolds foldsAfterToggle(const PageFolds& folds, const std::vector<std::string>& pages, const std::string& toggled,
                           bool open, bool shared) {
    PageFolds after = folds;
    for (const std::string& page : pages) {
        if (!page.empty() && !after.count(page)) after[page] = pageWantsPaneOpen(folds, page, shared);
    }
    if (!toggled.empty()) after[toggled] = open;
    return after;
}

int browserPageIndex(const std::vector<std::string>& pages) {
    return firstIndexOf(pages, {kSearchPageElement});
}

int playlistPageIndex(const std::vector<std::string>& pages) {
    return firstIndexOf(pages, {"simplaylist", "playlist"});
}

bool browsingEnabled(int64_t stored) {
    return stored == 1;
}

std::optional<GuidBytes> parseGuidText(const std::string& text) {
    if (text.size() != 36) return std::nullopt;
    GuidBytes bytes{};
    size_t pos = 0;
    bool any = false;
    for (size_t i = 0; i < bytes.size(); ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10) {
            if (text[pos++] != '-') return std::nullopt;
        }
        const int high = hexValue(text[pos++]);
        const int low = hexValue(text[pos++]);
        if (high < 0 || low < 0) return std::nullopt;
        bytes[i] = (uint8_t)((high << 4) | low);
        any = any || bytes[i] != 0;
    }
    if (!any) return std::nullopt;  // the null GUID: no playlist
    return bytes;
}

PageSwitch pageForActivePlaylist(const ActivationFacts& facts) {
    if (!facts.browsingOn || !facts.hasBrowserPage) return PageSwitch::None;
    if (facts.toBrowserPlaylist) return facts.browserPageShown ? PageSwitch::None : PageSwitch::Browser;
    return (facts.browserPageShown && facts.hasPlaylistPage) ? PageSwitch::Playlist : PageSwitch::None;
}

bool deferredChangeHolds(const std::optional<GuidBytes>& before, const std::optional<GuidBytes>& now) {
    return before != now;
}

int requestedBrowserPage(const ShownPages& pages) {
    const int index = browserPageIndex(pages.elements);
    return index >= 0 && pages.selected == index && !pages.covered ? -1 : index;
}

PageChoice activePlaylistPage(const ShownPages& pages, bool toBrowser, bool browsingOn) {
    const int browser = browserPageIndex(pages.elements);
    const int playlist = playlistPageIndex(pages.elements);
    const PageSwitch page = pageForActivePlaylist({
        .browsingOn = browsingOn,
        .toBrowserPlaylist = toBrowser,
        .hasBrowserPage = browser >= 0,
        .hasPlaylistPage = playlist >= 0,
        .browserPageShown = browser >= 0 && pages.selected == browser && !pages.covered,
    });
    return {page, page == PageSwitch::Browser ? browser : page == PageSwitch::Playlist ? playlist : -1};
}

bool followsActivePlaylist(const std::vector<std::string>& pages, bool inWindow, bool quitting) {
    return inWindow && !quitting && browserPageIndex(pages) >= 0;
}

std::string browserRequestText(bool shown) {
    return shown ? "Cmd+Shift+F: Browser page" : "Cmd+Shift+F: Browser page not shown; the pages haven't loaded yet";
}

std::string pageChoiceText(PageSwitch page, bool shown) {
    if (page == PageSwitch::None) return {};
    return std::string(page == PageSwitch::Browser ? "active playlist: the Browser playlist; Browser page"
                                                   : "active playlist: another playlist; Playlist page") +
           (shown ? "" : " not shown, the pages haven't loaded yet");
}

JL_COMPONENT_END
