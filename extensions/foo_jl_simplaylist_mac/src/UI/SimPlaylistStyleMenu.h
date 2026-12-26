//
//  SimPlaylistStyleMenu.h
//  foo_simplaylist_mac
//
//  The Display Style menu (p6-design 2.7, D180): a "Display Style" submenu for the track and column header menus, and a
//  menu of its own with the same items for empty space in Rows and Grid. Three sections from core/simplaylist/DisplayStyleOptions.h,
//  each a disabled title item with its style's options indented under it; one check mark, on the option the host's
//  settings show. Choosing an option tells the host once, with its index in kDisplayStyleChoices; the host stores it and
//  tells every panel.
//
//  The live preview (Y14, D179): every menu built here has this object as its delegate. Its opening begins the host's
//  preview, or resumes the one under way, and cancels a revert still to come; resting on an option for kPreviewDelay
//  (80 ms, in the run loop's common modes, so it fires while the menu tracks) asks the host to show it, a title or nothing
//  highlighted the settings as stored; a highlight before that replaces the one waiting, so a pass over the options
//  previews only where it stops. Its closing asks the host to put the panel back a run-loop turn later, which an option's
//  action in the meantime makes a no-op on the host's side, and a reopening cancels. The host's return from a menu it
//  popped with these items asks for the session's end a turn later too (menuTrackingDidReturn), which a reopening also
//  cancels, so a menu opened again at once keeps its live preview. The host does it all on the panel itself: nothing is
//  stored until an option is chosen.
//
//  After the sections, a separator and the one toggle that isn't a style option: "Album Colors (Experimental)" (P13 S1),
//  checked while the host's settings have album colors on, in every panel, jl_style or not. Choosing it tells the host to
//  store the other state (styleMenuSetAlbumColors:). It has no index in kDisplayStyleChoices: resting on it previews the
//  stored settings, as a title does.
//
//  A panel whose layout line fixes its style (jl_style, p7-design D221; the host's styleMenuLayoutStyle) gets the same items
//  under a disabled "Set by the layout" title and a separator: that style's options stay enabled, with the check mark on the
//  one the host's settings show, and the other two styles' options are disabled. Its menus ask nothing of the live preview:
//  no begin, no preview, no revert, no end. A choice there stores its option alone (the host's commit, DisplayStyleOptions.h's
//  panelChoiceKeyWrites), and every panel applies it as any settings change.
//
//  A panel showing a linked playlist or the search view (display-profiles design A.5; the host's styleMenuKindTitle) sets
//  that kind's style: its menu starts with the kind's title, disabled, and "Same as Playlists" indented under it, then a
//  separator and the sections. "Same as Playlists" is an option with the index kStyleChoiceSameAsPlaylists: checked while
//  the kind follows display_style (styleMenuKindFollowsPlaylists), and then no other option is; a highlight previews it
//  and choosing it commits it like any option. The live preview works as on any panel. With jl_style the layout's menu
//  wins and no kind title shows.
//
//  The items and the preview's timing are core/simplaylist/StyleMenu.h's.
//
//  SDK-free (Scripts/check_sdk_free.sh), and tested window-less by Tests/SimPlaylistStyleMenuTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "simplaylist/SimPlaylistSettings.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@protocol SimPlaylistStyleMenuHost <NSObject>
// The settings the check mark goes by, read each time a menu is built.
- (simplaylist::SimPlaylistSettings)styleMenuCurrentSettings;
// The display style the panel's layout line fixes (jl_style: a DisplayStyle value), -1 for none. Read as a menu is built and
// at each of the menu's delegate calls.
- (NSInteger)styleMenuLayoutStyle;
// The kind whose style the menu sets (display-profiles design A.5): "Linked playlists" or "Search view" on a panel showing
// one, nil on a Main panel and with jl_style. Read as a menu is built, after styleMenuCurrentSettings.
- (nullable NSString *)styleMenuKindTitle;
// With a kind title: the kind follows display_style ("Same as Playlists", its key -1). Read as a menu is built.
- (BOOL)styleMenuKindFollowsPlaylists;
// An option was chosen: its index in kDisplayStyleChoices, or kStyleChoiceSameAsPlaylists.
- (void)styleMenuCommitChoice:(NSInteger)choice;
// The album colors toggle was chosen: store album colors on or off and tell every panel.
- (void)styleMenuSetAlbumColors:(BOOL)on;
// A menu built here opened: begin the live preview, or carry on with the one under way.
- (void)styleMenuBeginPreview;
// Resting on an option: show it, by its index in kDisplayStyleChoices or kStyleChoiceSameAsPlaylists; -1 shows the
// settings as stored.
- (void)styleMenuPreviewChoice:(NSInteger)choice;
// A menu built here closed, a run-loop turn ago, and none has opened since: put the panel back, unless an option was
// chosen meanwhile.
- (void)styleMenuRevertPreview;
// The host's menu with these items returned a run-loop turn ago (-menuTrackingDidReturn), after the revert its close asked
// for, and none built here has opened since: the session is over, the panel put back if it still shows an option.
- (void)styleMenuEndPreview;
@end

// The title of the item above the sections in a panel whose layout fixes its style.
extern NSString *const SimPlaylistStyleMenuLayoutTitle;
// "Same as Playlists", under the kind's title on a linked or search view panel.
extern NSString *const SimPlaylistStyleMenuSameAsTitle;
// The album colors toggle's title, after the sections.
extern NSString *const SimPlaylistStyleMenuAlbumColorsTitle;

// The delegate of every menu it builds: AppKit calls menuWillOpen:, menu:willHighlightItem: and menuDidClose:.
@interface SimPlaylistStyleMenu : NSObject <NSMenuDelegate>

// How long the pointer rests on an option before the host shows it: 80 ms (D179).
@property (class, nonatomic, readonly) NSTimeInterval previewDelay;

// The host is held weakly. The items target this object, and its menus have it as their delegate, so keep it for as long
// as a menu built from it can be open.
- (instancetype)initWithHost:(id<SimPlaylistStyleMenuHost>)host NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// A new "Display Style" item with the submenu, each call: an item can be in one menu only.
- (NSMenuItem *)displayStyleItem;

// The same items as a menu of their own, a new one each call.
- (NSMenu *)standaloneMenu;

// The preview a highlight is waiting to ask for, asked now if there is one: what the delay would do, without the wait.
// Whether one was waiting.
- (BOOL)flushPendingPreview;

// The host popped a menu with these items (the track menu, the empty-space menu) and it has returned: the host's session
// ends a run-loop turn later (styleMenuEndPreview), after the revert the close asked for, in the common modes. A menu
// built here that opens before then cancels it, as it cancels that revert, so a quick reopen isn't ended under it.
- (void)menuTrackingDidReturn;

// The last menu built here, while it lives: the submenu of the last item, or the last menu of its own. For the probe's
// menu trial, which drives its highlight.
@property (nonatomic, readonly, weak, nullable) NSMenu *lastMenu;

@end

NS_ASSUME_NONNULL_END
