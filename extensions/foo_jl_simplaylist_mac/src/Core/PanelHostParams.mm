//
//  PanelHostParams.mm
//  foo_simplaylist_mac
//

#import <Foundation/Foundation.h>

#include "PanelHostParams.h"
#include "PlaylistRef.h"

#include <cstring>

namespace simplaylist {

namespace {

char asciiLower(char c) {
    return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
}

// keyword is lowercase ASCII.
bool equalsIgnoringAsciiCase(const std::string &value, const char *keyword) {
    const size_t length = std::strlen(keyword);
    if (value.size() != length) return false;
    for (size_t i = 0; i < length; i++) {
        if (asciiLower(value[i]) != keyword[i]) return false;
    }
    return true;
}

bool startsWithIgnoringAsciiCase(const std::string &value, const char *prefix) {
    const size_t length = std::strlen(prefix);
    return value.size() >= length && equalsIgnoringAsciiCase(value.substr(0, length), prefix);
}

// guid:{8-4-4-4-12 hex}, either case: the playlist it names, or none for any other text. PlaylistRef::parse takes exactly
// the 36 characters between the braces.
std::optional<PlaylistRef> guidBindRef(const std::string &value) {
    static const size_t kPrefix = 5;  // "guid:"
    if (value.size() != kPrefix + 38) return std::nullopt;
    if (value[kPrefix] != '{' || value.back() != '}') return std::nullopt;
    return PlaylistRef::parse(value.substr(kPrefix + 1, 36));
}

void applyHost(PanelHostParams &params, const std::string &value) {
    params.shell = equalsIgnoringAsciiCase(value, "shell");
}

void applyChrome(PanelHostParams &params, const std::string &value) {
    if (equalsIgnoringAsciiCase(value, "none")) {
        params.chrome = PanelChrome::None;
    } else if (equalsIgnoringAsciiCase(value, "minimal")) {
        params.chrome = PanelChrome::Minimal;
    } else {
        params.chrome = PanelChrome::Full;
    }
}

void applyBind(PanelHostParams &params, const std::string &value) {
    params.bindText = value;
    params.bindRef.reset();
    if (equalsIgnoringAsciiCase(value, "active")) {
        params.bind = PanelBindKind::Active;
    } else if (equalsIgnoringAsciiCase(value, "role:browser")) {
        params.bind = PanelBindKind::Browser;
    } else if (equalsIgnoringAsciiCase(value, "role:nowplaying")) {
        params.bind = PanelBindKind::NowPlaying;
    } else if (startsWithIgnoringAsciiCase(value, "guid:")) {
        params.bindRef = guidBindRef(value);
        params.bind = params.bindRef ? PanelBindKind::Guid : PanelBindKind::Unknown;
    } else {
        params.bind = PanelBindKind::Active;
    }
}

// list, rows or grid, in any ASCII case; anything else is none, and the panel goes by the stored display_style.
void applyStyle(PanelHostParams &params, const std::string &value) {
    if (equalsIgnoringAsciiCase(value, "list")) {
        params.style = kDisplayStyleList;
    } else if (equalsIgnoringAsciiCase(value, "rows")) {
        params.style = kDisplayStyleRows;
    } else if (equalsIgnoringAsciiCase(value, "grid")) {
        params.style = kDisplayStyleGrid;
    } else {
        params.style.reset();
    }
}

const char *chromeName(PanelChrome chrome) {
    switch (chrome) {
        case PanelChrome::Full: return "full";
        case PanelChrome::Minimal: return "minimal";
        case PanelChrome::None: return "none";
    }
    return "full";
}

const char *bindName(PanelBindKind bind) {
    switch (bind) {
        case PanelBindKind::Active: return "active";
        case PanelBindKind::Browser: return "browser";
        case PanelBindKind::NowPlaying: return "nowplaying";
        case PanelBindKind::Guid: return "guid";
        case PanelBindKind::Unknown: return "unknown";
    }
    return "active";
}

}  // namespace

std::string describe(const PanelHostParams &params) {
    std::string slot = params.slot.empty() ? std::string("-") : params.slot;
    for (char &c : slot) {
        const unsigned char byte = (unsigned char)c;
        if (byte <= 0x20 || byte == 0x7f) c = '_';
    }
    std::string text = "shell=";
    text += params.shell ? "1" : "0";
    text += " slot=" + slot;
    text += " chrome=";
    text += chromeName(params.chrome);
    text += " bind=";
    text += bindName(params.bind);
    return text;
}

PanelBackground panelBackground(bool glassPreference, const PanelHostParams &host) {
    PanelBackground background;
    background.fill = !(glassPreference || host.shell);
    background.ownBlur = glassPreference && !host.shell;
    return background;
}

SimPlaylistSettings settingsForView(const SimPlaylistSettings &settings, const PanelHostParams &host) {
    SimPlaylistSettings forView = settings;
    forView.glass = !panelBackground(settings.glass, host).fill;
    return forView;
}

bool showsHeader(const PanelHostParams &host) {
    return host.chrome != PanelChrome::None;
}

long headerAccent(long accentSetting, const PanelHostParams &host) {
    return host.chrome == PanelChrome::Full ? accentSetting : 0;
}

bool showsBand(const PanelHostParams &host) {
    if (host.chrome == PanelChrome::None) return false;
    if (host.bind == PanelBindKind::Guid) return host.bindRef.has_value();
    return host.bind == PanelBindKind::Browser || host.bind == PanelBindKind::NowPlaying;
}

std::string bindLayoutLine(const PlaylistRef &ref) {
    return "simplaylist jl_bind=guid:{" + ref.toString() + "}";
}

PanelHostParams parsePanelHostParams(id _Nullable params) {
    PanelHostParams parsed;
    if (![params isKindOfClass:[NSDictionary class]]) return parsed;
    NSDictionary *dictionary = (NSDictionary *)params;
    for (id key in dictionary) {
        if (![key isKindOfClass:[NSString class]]) continue;
        id value = dictionary[key];
        if (![value isKindOfClass:[NSString class]]) continue;
        const char *utf8 = [(NSString *)value UTF8String];
        if (!utf8) continue;
        const std::string text(utf8);
        NSString *name = (NSString *)key;
        if ([name isEqualToString:@"jl_host"]) {
            applyHost(parsed, text);
        } else if ([name isEqualToString:@"jl_slot"]) {
            parsed.slot = text;
        } else if ([name isEqualToString:@"jl_chrome"]) {
            applyChrome(parsed, text);
        } else if ([name isEqualToString:@"jl_bind"]) {
            applyBind(parsed, text);
        } else if ([name isEqualToString:@"jl_style"]) {
            applyStyle(parsed, text);
        }
    }
    return parsed;
}

}  // namespace simplaylist
