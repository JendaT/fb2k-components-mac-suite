//
//  SearchHostParams.mm
//  foo_simplaylist_mac
//

#import <Foundation/Foundation.h>

#include "SearchHostParams.h"

namespace simplaylist {

namespace {

char asciiLower(char c) {
    return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
}

// keyword is lowercase ASCII.
bool equalsIgnoringAsciiCase(const std::string &value, const char *keyword) {
    size_t i = 0;
    for (; keyword[i] != '\0'; i++) {
        if (i >= value.size() || asciiLower(value[i]) != keyword[i]) return false;
    }
    return i == value.size();
}

const char *styleName(const std::optional<DisplayStyle> &style) {
    if (!style) return nullptr;
    switch (*style) {
        case kDisplayStyleList: return "list";
        case kDisplayStyleRows: return "rows";
        case kDisplayStyleGrid: return "grid";
    }
    return nullptr;
}

}  // namespace

bool showsStripBorder(const SearchHostParams &params) {
    return params.panel.chrome != PanelChrome::None;
}

std::vector<std::pair<std::string, std::string>> embeddedPanelParameters(const SearchHostParams &params) {
    std::vector<std::pair<std::string, std::string>> out;
    if (params.browser != SearchBrowser::Embedded) return out;
    out.emplace_back("jl_bind", "role:browser");
    out.emplace_back("jl_chrome", params.panel.chrome == PanelChrome::Full ? "full" : "minimal");
    if (const char *style = styleName(params.panel.style)) out.emplace_back("jl_style", style);
    if (params.panel.shell) out.emplace_back("jl_host", "shell");
    if (!params.panel.slot.empty()) out.emplace_back("jl_slot", params.panel.slot);
    return out;
}

std::string describe(const SearchHostParams &params) {
    std::string panel = describe(params.panel);
    // describe(PanelHostParams) ends " bind=<kind>": a jl_search line's bind means nothing, so it is left out.
    const size_t bind = panel.rfind(" bind=");
    if (bind != std::string::npos) panel.erase(bind);
    const char *style = styleName(params.panel.style);
    return std::string("browser=") + (params.browser == SearchBrowser::Embedded ? "embedded" : "none") + " " + panel +
           " style=" + (style ? style : "-");
}

SearchHostParams parseSearchHostParams(id _Nullable params) {
    SearchHostParams parsed;
    parsed.panel = parsePanelHostParams(params);
    if (![params isKindOfClass:[NSDictionary class]]) return parsed;
    id value = ((NSDictionary *)params)[@"jl_browser"];
    if (![value isKindOfClass:[NSString class]]) return parsed;
    const char *utf8 = [(NSString *)value UTF8String];
    if (utf8 && equalsIgnoringAsciiCase(utf8, "none")) parsed.browser = SearchBrowser::None;
    return parsed;
}

}  // namespace simplaylist
