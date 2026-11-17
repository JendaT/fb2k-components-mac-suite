//
//  PanelHostParams.h
//  foo_simplaylist_mac
//
//  The layout parameters a host hands the panel at instantiate: the words after the element's name on a layout line
//  (`simplaylist jl_host=shell jl_slot=main`), or what the shell passes. foobar2000 wraps them as an NSDictionary of
//  strings; Main.mm unwraps it and SimPlaylistController's -initWithParameters: parses it here, once.
//
//  The keys (knowledge_base/15_SHELL_READINESS.md):
//    jl_host   shell                                              hosted by the shell; absent is the layout editor
//    jl_slot   any text, kept verbatim                            where in the shell; nothing reads it yet
//    jl_chrome none, minimal, full                                the panel's own header and borders
//    jl_bind   active, role:browser, role:nowplaying, guid:{...}  which playlist: guid:{...} shows that one (W5), a role
//                                                                 the router's playlist for it (W14)
//    jl_style  list, rows, grid                                   the panel's display style, whatever display_style says
//                                                                 (W8, D221)
//
//  Parsing:
//  - Anything that isn't an NSDictionary gives the defaults.
//  - Keys match exactly. A key or value that isn't an NSString is skipped, checked before any UTF8String is sent.
//  - Keyword values compare ASCII case-insensitively.
//  - guid: has to be guid:{8-4-4-4-12 hex}, braces included, or the bind is Unknown. The host keeps the braces in a layout
//    line's value (p7-design K1 outcomes), so a bare guid:8-4-4-4-12 stays Unknown.
//  - Any other value gives the key's default: for jl_style none, so the panel goes by the stored display_style. Unknown keys
//    are ignored.
//
//  What the panel does with them: panelBackground and settingsForView below (jl_host), showsHeader and headerAccent
//  (jl_chrome), and bindRef (jl_bind=guid), the playlist the panel shows whichever is active (p7-design D205, D206), with
//  showsBand its band above the header (D224). A role bind shows the play router's Browser or Now Playing with Browsing on,
//  and an empty list with "Browsing is off" with it off (W14, D226). Unknown shows the active playlist, as with no jl_bind.
//  style (jl_style) fixes the panel's display style: the controller folds it into every load (Core/DisplayStyle.h,
//  withLayoutStyle), and that panel's Display Style menu has the other two styles disabled (UI/SimPlaylistStyleMenu.h).
//
//  No SDK here: the parse is under __OBJC__ and needs only Foundation, and SimPlaylistSettings.h is SDK-free too.
//  Tested by Tests/PanelHostParamsTests.mm.
//

#pragma once

#include "DisplayStyle.h"
#include "PlaylistRef.h"
#include "SimPlaylistSettings.h"

#include <optional>
#include <string>

namespace simplaylist {

enum class PanelChrome { Full, Minimal, None };
enum class PanelBindKind { Active, Browser, NowPlaying, Guid, Unknown };

struct PanelHostParams {
    bool shell = false;                          // jl_host=shell
    std::string slot;                            // jl_slot verbatim; nothing reads it yet
    PanelChrome chrome = PanelChrome::Full;      // jl_chrome
    PanelBindKind bind = PanelBindKind::Active;  // jl_bind
    std::string bindText;                        // jl_bind verbatim
    std::optional<PlaylistRef> bindRef;          // the playlist a guid bind names; set exactly when bind is Guid
    std::optional<DisplayStyle> style;           // jl_style; none for no jl_style or a value that isn't one
};

// One line for the probe's notes: "shell=1 slot=main chrome=full bind=active". The slot is '-' when empty, and a
// space, tab or other control character in it becomes '_', so the line stays one token per field. bind is active,
// browser, nowplaying, guid or unknown. jl_style isn't in it: the probe's panel line has its own field (style_pin).
std::string describe(const PanelHostParams &params);

// The panel's background, from the stored Glass background preference and the host. In classic the list, the column
// header and the scroll view fill it, or with glass on they don't and the panel adds a blur of its own beneath them.
// Hosted by the shell they do neither, glass or not, so the shell shows through. One exception, in the shell as in
// classic glass mode: with no fill the column header draws fb2k_ui::headerBackgroundColorForGlass, which still fills,
// translucent, with the Tinted accent or with the system's Reduce transparency on.
//   glass  shell  fill  ownBlur
//   off    no     yes   no
//   on     no     no    yes
//   off    yes    no    no
//   on     yes    no    no
struct PanelBackground {
    bool fill = true;      // the list, the column header and the scroll view fill; false: none do (but see above)
    bool ownBlur = false;  // the panel adds its own blur layer beneath them
};
PanelBackground panelBackground(bool glassPreference, const PanelHostParams &host);

// The settings the view is handed: a copy whose glass means "no fill of its own", !panelBackground(...).fill. The
// controller keeps the stored preference for its diffs and its own blur. With a classic host it equals settings.
SimPlaylistSettings settingsForView(const SimPlaylistSettings &settings, const PanelHostParams &host);

// The column header, from jl_chrome. none hides it: the list starts at the panel's top, and that panel has no column
// menu, resize or reorder. minimal keeps it, all of that working, without the accent tint. full, or no jl_chrome, is
// the header as the settings make it.
//   chrome   shown  accent
//   full     yes    the setting
//   minimal  yes    0 (none)
//   none     no     0 (none)
bool showsHeader(const PanelHostParams &host);
// The header's accent mode (SimPlaylistSettings::accentMode, 0 is none), from the stored setting and jl_chrome.
long headerAccent(long accentSetting, const PanelHostParams &host);

// The band (p7-design D224, UI/SimPlaylistRoleBand.h): one line above the column header, naming the playlist a guid bind
// shows, or saying what a role panel shows (W14). Hidden under jl_chrome=none, as the header is, and on every panel that
// shows the active playlist (no jl_bind, active, Unknown), so those panels' frames are as before.
//   bind     chrome         band
//   guid     full, minimal  yes
//   role     full, minimal  yes
//   guid     none           no
//   role     none           no
//   other    any            no
bool showsBand(const PanelHostParams &host);

// The layout line that shows this playlist in a panel whichever is active: "simplaylist jl_bind=guid:{8-4-4-4-12}", the GUID
// upper case, as Preferences' Copy Line puts it on the clipboard (W7). The parse above reads it back to the same ref.
std::string bindLayoutLine(const PlaylistRef &ref);

#ifdef __OBJC__
PanelHostParams parsePanelHostParams(id _Nullable params);
#endif

}  // namespace simplaylist
