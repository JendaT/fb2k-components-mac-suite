//
//  ShellPages.cpp
//  foo_jl_shell
//

#include "ShellPages.h"

#include "ShellSettings.h"

#include <initializer_list>

namespace jlshell {

namespace {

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

int browserPageIndex(const std::vector<std::string>& pages) {
    return firstIndexOf(pages, {kSearchPageElement});
}

}  // namespace jlshell
