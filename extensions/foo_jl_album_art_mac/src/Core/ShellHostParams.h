//
//  ShellHostParams.h
//  foo_jl_album_art_mac
//
//  The parameters a host hands the panel at instantiate. JL Shell passes an
//  NSDictionary of strings with exactly two keys:
//    jl_host   shell
//    jl_slot   bar, top, pane, page, sidebar, inspector or drawer
//  Main.mm unwraps the dictionary and AlbumArtController's
//  -initWithParameters: parses it here, once. The same dictionary carries the
//  layout parameters (type, square), which the controller reads itself.
//
//  Parsing:
//  - Anything that isn't an NSDictionary is Classic. A key or value that isn't
//    an NSString is skipped, checked before any UTF8String is sent.
//  - Keys match exactly; values compare ASCII case-insensitively.
//  - jl_host absent or not "shell" is Classic, and every other key is ignored.
//  - jl_host=shell with jl_slot absent or unknown is Other. JL Shell 0.2.0's
//    "transport" falls here; there is no alias.
//
//  Album Art's copy of Spectrum's src/Core/ShellHostParams.h, under its own
//  namespace, with the drawer slot added and Spectrum's presentation part left
//  out. contextName names the slot for settings keys. Nothing here is saved.
//
//  Plain C++ apart from fromParameters, which is under __OBJC__ and needs only
//  Foundation. Tested by Tests/ShellHostParamsTests.mm.
//

#pragma once

#include <map>
#include <string>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

namespace albumart_host {

enum class HostSlot { Classic, Bar, Top, Pane, Page, Sidebar, Inspector, Drawer, Other };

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
        {"bar", HostSlot::Bar},         {"top", HostSlot::Top},         {"pane", HostSlot::Pane},
        {"page", HostSlot::Page},       {"sidebar", HostSlot::Sidebar}, {"inspector", HostSlot::Inspector},
        {"drawer", HostSlot::Drawer},
    };
    for (const auto& s : kSlots) {
        if (detail::equalsAsciiNoCase(slot->second, s.name)) return s.slot;
    }
    return HostSlot::Other;
}

inline bool inShell(HostSlot slot) { return slot != HostSlot::Classic; }

// The slot's name in settings keys: "layout" outside the shell, the slot's own
// name inside it, and "shell" for a slot this build doesn't know.
inline const char* contextName(HostSlot slot) {
    switch (slot) {
        case HostSlot::Classic:   return "layout";
        case HostSlot::Bar:       return "bar";
        case HostSlot::Top:       return "top";
        case HostSlot::Pane:      return "pane";
        case HostSlot::Page:      return "page";
        case HostSlot::Sidebar:   return "sidebar";
        case HostSlot::Inspector: return "inspector";
        case HostSlot::Drawer:    return "drawer";
        case HostSlot::Other:     return "shell";
    }
    return "shell";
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

}  // namespace albumart_host
