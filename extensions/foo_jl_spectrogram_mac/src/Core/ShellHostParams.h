//
//  ShellHostParams.h
//  foo_jl_spectrogram_mac
//
//  The parameters a host hands the panel at instantiate. JL Shell passes an
//  NSDictionary of strings with exactly two keys:
//    jl_host   shell
//    jl_slot   bar, top, pane, page, sidebar or inspector
//  Main.mm unwraps the dictionary and SpectrogramController's
//  -initWithParameters: parses it here, once.
//
//  Parsing:
//  - Anything that isn't an NSDictionary is Classic. A key or value that isn't
//    an NSString is skipped, checked before any UTF8String is sent.
//  - Keys match exactly; values compare ASCII case-insensitively.
//  - jl_host absent or not "shell" is Classic, and every other key is ignored.
//  - jl_host=shell with jl_slot absent or unknown is Other. JL Shell 0.2.0's
//    "transport" falls here; there is no alias.
//
//  What Spectrogram does with it (presentationFor): in any shell slot it draws
//  no panel background, clips no corners, ignores the stored "Use: Light or
//  Dark" and adds no Required minimum size, so the shell's panel shows through
//  and sizes it. The plot itself stays opaque. Nothing here is saved, and a
//  settings reload never changes it.
//
//  Plain C++ apart from fromParameters, which is under __OBJC__ and needs only
//  Foundation. Tested by Tests/ShellHostParamsTests.mm. Copied from Spectrum
//  Analyzer's src/Core/ShellHostParams.h.
//

#pragma once

#include <map>
#include <string>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

namespace spectrogram_host {

enum class HostSlot { Classic, Bar, Top, Pane, Page, Sidebar, Inspector, Other };

struct SlotPresentation {
    bool transparent = false;     // no panel background fill of its own
    bool honourColourPin = true;  // the stored Use: Light or Dark applies
    bool requiredMinSize = true;  // the Required 80 x 40 minimum on the root view
    double containerRadius = 6.0; // corner radius (and clip) of the root view
};

namespace detail {

inline bool equalsAsciiNoCase(const std::string& a, const char* b) {
    size_t i = 0;
    for (; i < a.size() && b[i] != '\0'; ++i) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = (char)(x - 'A' + 'a');
        if (y >= 'A' && y <= 'Z') y = (char)(y - 'A' + 'a');
        if (x != y) return false;
    }
    return i == a.size() && b[i] == '\0';
}

}  // namespace detail

inline HostSlot parse(const std::map<std::string, std::string>& params) {
    const auto host = params.find("jl_host");
    if (host == params.end() || !detail::equalsAsciiNoCase(host->second, "shell")) return HostSlot::Classic;

    const auto slot = params.find("jl_slot");
    if (slot == params.end()) return HostSlot::Other;
    static const struct { const char* name; HostSlot slot; } kSlots[] = {
        {"bar", HostSlot::Bar},       {"top", HostSlot::Top},         {"pane", HostSlot::Pane},
        {"page", HostSlot::Page},     {"sidebar", HostSlot::Sidebar}, {"inspector", HostSlot::Inspector},
    };
    for (const auto& s : kSlots) {
        if (detail::equalsAsciiNoCase(slot->second, s.name)) return s.slot;
    }
    return HostSlot::Other;
}

inline bool inShell(HostSlot slot) { return slot != HostSlot::Classic; }

// Classic keeps today's behaviour; every shell slot gets the same no-chrome
// presentation (Spectrogram has no slot-specific layout).
inline SlotPresentation presentationFor(HostSlot slot) {
    SlotPresentation p;
    if (inShell(slot)) {
        p.transparent = true;
        p.honourColourPin = false;
        p.requiredMinSize = false;
        p.containerRadius = 0.0;
    }
    return p;
}

#ifdef __OBJC__
inline HostSlot fromParameters(id params) {
    if (![params isKindOfClass:[NSDictionary class]]) return HostSlot::Classic;
    std::map<std::string, std::string> map;
    for (id key in (NSDictionary*)params) {
        if (![key isKindOfClass:[NSString class]]) continue;
        id value = ((NSDictionary*)params)[key];
        if (![value isKindOfClass:[NSString class]]) continue;
        const char* k = [(NSString*)key UTF8String];
        const char* v = [(NSString*)value UTF8String];
        if (!k || !v) continue;
        map[k] = v;
    }
    return parse(map);
}
#endif

}  // namespace spectrogram_host
