//
//  PanelHostParams.mm
//  foo_simplaylist_mac
//

#include "PanelHostParams.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include "common/Text.h"

namespace simplaylist {

namespace {

// guid:{8-4-4-4-12 hex}, either case: the playlist it names, or none for any other text. PlaylistRef::parse takes exactly
// the 36 characters between the braces.
std::optional<PlaylistRef> guidBindRef(const std::string &value) {
    static const size_t kPrefix = 5;  // "guid:"
    if (value.size() != kPrefix + 38) return std::nullopt;
    if (value[kPrefix] != '{' || value.back() != '}') return std::nullopt;
    return PlaylistRef::parse(value.substr(kPrefix + 1, 36));
}

void applyHost(PanelHostParams &params, const std::string &value) {
    params.shell = jl::text::equalsAsciiCase(value, "shell");
}

void applyChrome(PanelHostParams &params, const std::string &value) {
    if (jl::text::equalsAsciiCase(value, "none")) {
        params.chrome = PanelChrome::None;
    } else if (jl::text::equalsAsciiCase(value, "minimal")) {
        params.chrome = PanelChrome::Minimal;
    } else {
        params.chrome = PanelChrome::Full;
    }
}

void applyBind(PanelHostParams &params, const std::string &value) {
    params.bindText = value;
    params.bindRef.reset();
    if (jl::text::equalsAsciiCase(value, "active")) {
        params.bind = PanelBindKind::Active;
    } else if (jl::text::equalsAsciiCase(value, "role:browser")) {
        params.bind = PanelBindKind::Browser;
    } else if (jl::text::equalsAsciiCase(value, "role:nowplaying")) {
        params.bind = PanelBindKind::NowPlaying;
    } else if (jl::text::startsWithAsciiCase(value, "guid:")) {
        params.bindRef = guidBindRef(value);
        params.bind = params.bindRef ? PanelBindKind::Guid : PanelBindKind::Unknown;
    } else {
        params.bind = PanelBindKind::Active;
    }
}

// list, rows or grid, in any ASCII case; anything else is none, and the panel goes by the stored display_style.
void applyStyle(PanelHostParams &params, const std::string &value) {
    if (jl::text::equalsAsciiCase(value, "list")) {
        params.style = kDisplayStyleList;
    } else if (jl::text::equalsAsciiCase(value, "rows")) {
        params.style = kDisplayStyleRows;
    } else if (jl::text::equalsAsciiCase(value, "grid")) {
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

PanelBackground panelBackground(bool glassPreference, const PanelHostParams &host, bool reduceTransparency) {
    if (reduceTransparency) return {};
    return {!(glassPreference || host.shell), glassPreference && !host.shell, glassPreference};
}

bool showsHeader(const PanelHostParams &host) {
    return host.chrome != PanelChrome::None;
}

int64_t headerAccent(int64_t accentSetting, const PanelHostParams &host) {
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

PanelHostParams parsePanelHostParams(const jl::HostParameters &parameters) {
    PanelHostParams parsed;
    for (const auto &[key, value] : parameters) {
        if (key == "jl_host") {
            applyHost(parsed, value);
        } else if (key == "jl_slot") {
            parsed.slot = value;
        } else if (key == "jl_chrome") {
            applyChrome(parsed, value);
        } else if (key == "jl_bind") {
            applyBind(parsed, value);
        } else if (key == "jl_style") {
            applyStyle(parsed, value);
        }
    }
    return parsed;
}

}  // namespace simplaylist
