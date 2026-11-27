//
//  ShellHostParams.h
//  foo_jl_playback_controls_ext
//
//  The parameters a host hands Playback Controls at instantiate. JL Shell
//  passes an NSDictionary of strings with exactly two keys:
//    jl_host   shell
//    jl_slot   bar, top, pane, page, sidebar or inspector
//  Main.mm unwraps the dictionary and PlaybackControlsController's
//  -initWithParameters: parses it here, once.
//
//  Parsing:
//  - Anything that isn't an NSDictionary is Classic. A key or value that isn't
//    an NSString is skipped, checked before any UTF8String is sent.
//  - Keys match exactly; values compare ASCII case-insensitively.
//  - jl_host absent or not "shell" is Classic, and every other key is ignored.
//  - jl_host=shell with jl_slot bar is Bar, top is Top; any other slot, an
//    unknown one or none is Other. JL Shell 0.2.0's "transport" falls there;
//    there is no alias.
//
//  What Playback Controls does with it (layoutFor):
//  - bar and top: the stacked layout. The track name is a row of its own
//    across the full width, the buttons, time and volume a second row below,
//    on a transparent background. Edit mode, the button order, the display
//    mode and the context menu don't apply there.
//  - every other slot, and outside the shell: the classic layout, unchanged.
//    It draws no background of its own, so it is already transparent.
//  Nothing here is saved.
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

namespace playback_controls_host {

enum class HostSlot { Classic, Bar, Top, Other };

enum class Layout { Classic, Stacked };

// The stacked layout's measurements, in points. PlaybackControlsStackedView
// lays out with these; the tests check that they fit JL Shell's slots.
//
//   row 1   track name                                         16
//           gap                                                 4
//   row 2   Previous Stop (Play) Next  12  time ...  >=12  volume  32
namespace stacked {
constexpr double kTitleHeight = 16;
constexpr double kRowGap = 4;
constexpr double kControlsRowHeight = 32;
constexpr double kGroupHeight = kTitleHeight + kRowGap + kControlsRowHeight;  // 52

constexpr double kTitleLeading = 2;   // the track name's inset from the group's leading edge
constexpr double kButtonSize = 28;    // Previous, Stop, Next
constexpr double kPlayButtonSize = 32;
constexpr double kButtonGap = 6;
constexpr double kButtonsWidth = 3 * kButtonSize + kPlayButtonSize + 3 * kButtonGap;  // 134
constexpr double kTimeGap = 12;       // Next to the time label
constexpr double kVolumeGap = 12;     // the time label to the volume, at least
constexpr double kVolumeWidth = 80;
constexpr double kVolumeHeight = 24;
}  // namespace stacked

// Everything on row 2 except the time label, which gets the rest of the width
constexpr double kStackedFixedWidth =
    stacked::kButtonsWidth + stacked::kTimeGap + stacked::kVolumeGap + stacked::kVolumeWidth;  // 238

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
    if (detail::equalsAsciiNoCase(slot->second, "bar")) return HostSlot::Bar;
    if (detail::equalsAsciiNoCase(slot->second, "top")) return HostSlot::Top;
    return HostSlot::Other;
}

inline Layout layoutFor(HostSlot slot) {
    return (slot == HostSlot::Bar || slot == HostSlot::Top) ? Layout::Stacked : Layout::Classic;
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

}  // namespace playback_controls_host
