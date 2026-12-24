//
//  SimPlaylistController+Styles.h
//  foo_simplaylist_mac
//
//  The controller's display style glue (p6-design 2.7), in SimPlaylistController+Styles.mm: the Display Style menu's host
//  (UI/SimPlaylistStyleMenu.h) and its live preview (Y14, D179). The menu itself, and the host methods that hand its item
//  to the track and column header menus, are SimPlaylistController.mm's: the context menu's and the columns controller's
//  host protocols are adopted there, and clang requires a protocol's methods in the class that adopts it.
//
//  The preview (core/simplaylist/StylePreview.h) goes through the controller's own settings path, applySettings:classes:anchor:, with
//  the anchor its pin gives and no config write or notification, so no other panel moves. While it shows an option, a
//  SettingsChanged load keeps that option over the stored settings (-handleSettingsChanged:). The switch pin of D190 is
//  the settings path's own, in -applySettings:classes:. The state they share is the class extension below, so both files
//  reach it; the methods it declares are SimPlaylistController.mm's. A panel whose layout line fixes its style (jl_style,
//  D221) has no preview: no session begins, and a choice stores its option alone (DisplayStyleOptions.h).
//
//  The welcome sheet previews through the same session (D310, SimPlaylistController.h's welcomePreviewShow: and
//  welcomePreviewEndKeeping:): begun as the column header menu's rule pins it, with the sheet as its owner, so the menu's
//  calls leave it alone (core/simplaylist/StylePreview.h), and ended by the sheet, kept after Done's writes or reverted. The panels
//  stay in use while the sheet is up, so before a step its pin is read again once the pin's tracks have moved on screen
//  since the last one (a scroll, a resize, a playlist switch, a regroup that moved them; a reload that moved nothing keeps
//  it: StylePreview::pinHolds, D313), and the columns' widths and List's sideways scroll are held again where the user, or
//  another panel's column change, left them (SimPlaylistColumnsController's -holdPreviewAgainIfMovedInList:).
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build.
//

#pragma once

#import "SimPlaylistController.h"
#import "SimPlaylistStyleMenu.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/StylePreview.h"
#include "../Core/CoreNames.h"

#include <optional>

namespace simplaylist {
struct PlaylistChanges;
}  // namespace simplaylist
JL_COMPONENT_BEGIN(simplaylist)
struct PlaylistRef;
JL_COMPONENT_END

NS_ASSUME_NONNULL_BEGIN

// Where the preview's pin comes from (_stylePinFrom), set before a menu with the Display Style items pops.
typedef NS_ENUM(NSInteger, SimPlaylistStylePinFrom) {
    // The column header menu's rule, and what's left after any other menu: the first selected track if it's in view,
    // else the viewport's capture. The preview never scrolls to a selection off screen.
    SimPlaylistStylePinFromSelection = 0,
    // The right-clicked track, _stylePinTrack: in Grid its tile's group start.
    SimPlaylistStylePinFromTrack = 1,
    // The viewport's capture: empty space, where nothing was right-clicked.
    SimPlaylistStylePinFromCapture = 2,
};

@interface SimPlaylistController () {
    // The live preview while a Display Style menu is open: what it shows, at which pin.
    simplaylist::StylePreview _stylePreview;
    // D190: the pin committed style switches keep while the viewport stays where the last one left it.
    simplaylist::StyleSwitchPin _styleSwitchPin;
    SimPlaylistStylePinFrom _stylePinFrom;
    NSInteger _stylePinTrack;
    // Whether the switch pin held when the preview's pin was read, and where the viewport was: a revert that puts it back
    // keeps it.
    BOOL _switchPinHeldAtPreview;
    simplaylist::ViewportMark _viewportAtPreview;
    // The playlist the preview's pin was read in (the view's playlistToken): in another, a step applies no anchor.
    NSString *_stylePreviewToken;
}

// In SimPlaylistController.mm.
// The settings the panel shows: what it last applied, a preview's included.
- (const simplaylist::SimPlaylistSettings &)appliedSettings;
// Rows' column set, loaded if the panel shows Rows and hasn't it yet (K3): only read while a preview that could still be
// taken back shows it, so a session's end calls this again, for the copy or the repair that load left out.
- (void)loadRowsColumnsIfShown;
// The settings path past its capture: the view, the header and group column, and the session take these settings, and
// the session applies this anchor where the classes move rows. -applySettings:classes: captures, then calls this.
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)next
              classes:(unsigned)classes
               anchor:(const std::optional<simplaylist::ScrollAnchor> &)anchor;
// The column header's height above the list under these settings, 0 where it's hidden (a style with none, jl_chrome=none),
// plus a bound panel's band above it (D224), which shows in every style.
- (double)columnHeaderTopFor:(const simplaylist::SimPlaylistSettings &)settings;
// Where the viewport stands now, for the switch pin.
- (simplaylist::ViewportMark)viewportMark;
// A pin from the viewport's capture, in the style the panel shows: into another style from the first track at or below the
// top, through the rows as they are now.
- (simplaylist::StylePin)stylePinOfCapture:(const simplaylist::ScrollAnchor &)captured;
// The Display Style menu's items, the panel's one SimPlaylistStyleMenu.
- (SimPlaylistStyleMenu *)displayStyleMenu;
// The settings as stored, as this panel shows them (display-profiles design A.3, C1): loadSettings() with the style the
// panel's jl_style pins, else the one the kind of the playlist on screen pins (core/simplaylist/KindStyle.h), resolved again into
// _kindPin. Every site that stands for "the stored settings" takes these: -handleSettingsChanged:'s fold, the menu's check
// mark, commit, preview and revert, the welcome sheet's look and keep. So a step back from a preview on a linked panel
// goes to the linked style, not Main's. On such a panel the menu's choices store the kind's style (A.5,
// -styleMenuCommitChoice:), and its "Same as Playlists" previews display_style over these.
- (simplaylist::SimPlaylistSettings)panelStoredSettings;
// An open switches the panel to ref (A.4 case b, I1): the panel side's showing(), before the open reads the group spec
// or derives. The kinds key read again (A.6). If the style the incoming playlist pins differs from the one the panel went
// by, a welcome session here ends with no step when the incoming playlist's style isn't Main's (I2), and the panel takes
// the incoming playlist's display style through the style-change half of the settings path: the group column, the header
// and the view, never the session's begin or end of a settings change, and with any group column gesture's post one hop
// later. Nothing is posted from inside the open.
- (void)adoptStyleForOpen:(const std::optional<simplaylist::PlaylistRef> &)ref;
// I2: a welcome session here ends, with no step, when _kindPin, just resolved, takes the panel off Main's style
// (core/simplaylist/KindStyle.h's welcomeLookEnds). The adopt calls it for a switch, -handleSettingsChanged:'s fold for a change of
// the shown playlist's own kind (Browsing turned on with the Browser shown, a mark, a kind style chosen). Whether it ended
// one.
- (BOOL)endWelcomeLookIfPinnedAway;
// The session's openIfDifferent returned true, for a host event or a rebind: every caller says so here. Ends a header
// sort's mark and asks the Browser's kind again (S50), as an open of the same playlist, the host's undo or redo of the
// active one (D303), passes neither -adoptStyleForOpen: nor a flush with its changes.
- (void)noteOpened;

@end

@interface SimPlaylistController (Styles) <SimPlaylistStyleMenuHost>

// Before the track menu pops: the preview's pin is the track under the point, or a header or padding row's group's first
// track, in Grid the tile's group start. With none, the column header menu's rule.
- (void)pinStylePreviewAtPoint:(NSPoint)point;
// Before the empty-space menu of Rows and Grid pops: the preview's pin is the viewport's capture.
- (void)pinStylePreviewToCapture;
// Before the session applies an edit to the playlist on screen, the active one: a preview's pin moves with its tracks.
- (void)stylePreviewWillApplyChanges:(const simplaylist::PlaylistChanges &)changes
                          inPlaylist:(const simplaylist::PlaylistRef &)playlist;
// After a menu with the Display Style items, popped by the controller, has returned: the pin goes back to the column
// header menu's rule, and the preview session ends a turn later (SimPlaylistStyleMenu -menuTrackingDidReturn), putting
// the panel back if nothing was chosen, unless a menu of the items opens before then. The submenu's own close has asked
// for that already; this is for a close it didn't hear.
- (void)styleMenuTrackingDidReturn;

@end

NS_ASSUME_NONNULL_END
