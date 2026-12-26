//
//  SimPlaylistRoleBand.h
//  foo_simplaylist_mac
//
//  The band (p7-design D224, 3.9): one line at the column header's height above it, which says what a bound panel shows
//  (core/simplaylist/RoleBandText.h), with an optional button at its right end. The controller makes it for a panel that shows a
//  playlist by jl_bind=guid or a role (W14), unless jl_chrome=none (core/simplaylist/PanelHostParams.h, showsBand), and sets its text
//  and button (SimPlaylistController+Binding.mm); every other panel has none. Drawn as the column header's background is, glass and
//  accent included, so the two read as one strip.
//
//  And the panel's stack, SimPlaylistLayoutPanelStack: the band, the column header and the scroll view from the root's
//  top down, which -[SimPlaylistController layoutHeaderAndScrollView] lays out through it. With no band it lays out what
//  that method did before the band, frame for frame.
//
//  Where everything goes: core/simplaylist/RoleBandPlan.h.
//
//  SDK-free, as the view is: Scripts/check_sdk_free.sh compiles it alone. Tested by Tests/SimPlaylistViewFrameTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

NS_ASSUME_NONNULL_BEGIN

namespace jl::simplaylist { struct RoleBandPlan; }

// The band by core's plan (core/simplaylist/RoleBandPlan.h), into the flipped view whose bounds these are.
void SimPlaylistDrawBand(const jl::simplaylist::RoleBandPlan &plan, NSRect bounds, fb2k_ui::AccentMode accent, BOOL glass);

@interface SimPlaylistRoleBand : NSView

// The one line, truncated at its tail where it doesn't fit. Empty to start with, and nil sets it empty.
@property (nonatomic, copy, null_resettable) NSString *text;
// The column header's size (its height, the font) and accent, and whether the panel draws no fill of its own: set with
// the header bar's, from the same settings.
@property (nonatomic, assign) fb2k_ui::SizeVariant headerSize;
@property (nonatomic, assign) fb2k_ui::AccentMode accentMode;
@property (nonatomic, assign) BOOL glassBackground;
// The button at the right end: shown with a title, hidden with nil or an empty one. A click calls action once, on main.
// A guid panel's states have none; a role panel's [Turn On...] and [Create] (W14, RoleBandText.h), and [Save] with W17.
- (void)setButtonTitle:(nullable NSString *)title action:(nullable void (^)(void))action;
// The button's tooltip, nil for none. -setButtonTitle:action: clears it.
@property (nonatomic, copy, nullable) NSString *buttonToolTip;
// The right-click menu's "SimPlaylist Preferences…" (S46, UI/PreferencesMenu.h), after the host's own items where the
// panel's host has a menu, JL Shell's say. No menu of the band's with none.
@property (nonatomic, copy, nullable) void (^onPreferences)(void);
// The button itself, for the tests: hidden while there's none.
@property (nonatomic, readonly) NSButton *button;

@end

// The panel's subviews in its root, which isn't flipped, from the top: the band at headerHeight (when there is one), the
// column header at headerHeight under it, and the scroll view below, to the root's bottom. headerShown NO (jl_chrome=none,
// or a display style with no column header) hides the header, which keeps its frame, and the scroll view reaches up to
// the band, or with none to the root's top. Each spans the root's width. band nil is a panel with no band, laid out as
// before it existed. topInset: the find bar's height while it's open (H4), left free at the root's top; 0 otherwise.
void SimPlaylistLayoutPanelStack(NSView *root, SimPlaylistRoleBand *_Nullable band, NSView *header, NSScrollView *scrollView,
                                 BOOL headerShown, CGFloat headerHeight, CGFloat topInset = 0);

NS_ASSUME_NONNULL_END
