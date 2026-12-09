//
//  ShellHostParams.h
//  foo_jl_wave_seekbar_mac
//
//  The parameters a host hands the seekbar at instantiate. JL Shell passes an
//  NSDictionary of strings with exactly two keys:
//    jl_host   shell
//    jl_slot   bar, top, pane, page, sidebar or inspector
//  Main.mm unwraps the dictionary and WaveformSeekbarController's
//  -initWithParameters: parses it here, once.
//
//  Parsing:
//  - Anything that isn't an NSDictionary is Classic. A key or value that isn't
//    an NSString is skipped, checked before any UTF8String is sent.
//  - Keys match exactly; values compare ASCII case-insensitively.
//  - jl_host absent or not "shell" is Classic, and every other key is ignored.
//  - jl_host=shell with jl_slot bar is ShellBar, top is ShellTop; any other
//    slot, an unknown one or none is ShellOther. JL Shell 0.2.0's "transport"
//    falls there; there is no alias.
//
//  What the seekbar does with it (presentationFor):
//  - Every shell slot: no background fill and no blur of its own, no corner
//    clip, the stored "Use: Light or Dark" ignored (it follows the window),
//    no Required minimum size, size locks ignored and their menu items hidden,
//    so the shell's panel shows through and sizes it.
//  - bar (the player bar): compact. Ruler, level gutter and margins off, so
//    the waveform fills the slot's height; the scroll wheel goes to the host.
//  - top (the band across the top): large. The time ruler on whatever the
//    setting says (it still gives way when the view is too short); gutter,
//    margins and wheel zoom follow the settings.
//  - other shell slots: ruler, gutter, margins and zoom follow the settings.
//  Nothing here is saved, and a settings reload never changes it.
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

namespace waveseek_host {

enum class HostSlot { Classic, ShellBar, ShellTop, ShellOther };

// A drawing part the host may force on or off over its setting
enum class Tri { Follow, ForceOn, ForceOff };
enum class ColourPin { Honour, Ignore };
enum class Wheel { Follow, Ignore };

// Defaults are Classic: today's behaviour
struct SlotPresentation {
    bool transparent = false;      // no background fill; colours as over glass
    bool ownBlur = true;           // the Glass background setting adds a blur view
    bool honourLocks = true;       // stored Lock Width / Lock Height apply
    bool requiredMinSize = true;   // the Required 100 x 40 minimum on the root view
    bool showLockItems = true;     // Lock Width / Lock Height in the context menu
    ColourPin colourPin = ColourPin::Honour;   // the stored Use: Light or Dark
    double containerRadius = 6.0;  // corner radius (and clip) of the root view and the waveform view
    Tri ruler = Tri::Follow;       // the time ruler
    Tri gutter = Tri::Follow;      // the level scale on the right
    Tri margins = Tri::Follow;     // 8 pt above and below the waveform once it is tall enough
    Wheel wheel = Wheel::Follow;   // scroll wheel zoom and pan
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
    if (slot == params.end()) return HostSlot::ShellOther;
    if (detail::equalsAsciiNoCase(slot->second, "bar")) return HostSlot::ShellBar;
    if (detail::equalsAsciiNoCase(slot->second, "top")) return HostSlot::ShellTop;
    return HostSlot::ShellOther;
}

inline bool inShell(HostSlot slot) { return slot != HostSlot::Classic; }

inline SlotPresentation presentationFor(HostSlot slot) {
    SlotPresentation p;
    if (!inShell(slot)) return p;
    p.transparent = true;
    p.ownBlur = false;
    p.honourLocks = false;
    p.requiredMinSize = false;
    p.showLockItems = false;
    p.colourPin = ColourPin::Ignore;
    p.containerRadius = 0.0;
    switch (slot) {
        case HostSlot::ShellBar:
            p.ruler = p.gutter = p.margins = Tri::ForceOff;
            p.wheel = Wheel::Ignore;
            break;
        case HostSlot::ShellTop:
            p.ruler = Tri::ForceOn;
            break;
        default:
            break;
    }
    return p;
}

// A part's state: the setting, unless the host forces it
inline bool resolve(Tri tri, bool setting) {
    switch (tri) {
        case Tri::ForceOn: return true;
        case Tri::ForceOff: return false;
        default: return setting;
    }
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

}  // namespace waveseek_host
