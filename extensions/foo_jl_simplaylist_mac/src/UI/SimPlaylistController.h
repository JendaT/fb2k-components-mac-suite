//
//  SimPlaylistController.h
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistPanels.h"
#include "simplaylist/GroupLayout.h"
#include "simplaylist/PlaylistHost.h"
#include "../Core/CoreNames.h"

JL_COMPONENT_BEGIN(simplaylist)
struct PlaylistChanges;
struct PreviewLook;
JL_COMPONENT_END

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistView;

@interface SimPlaylistController : NSViewController <SimPlaylistPanel>

// params: the layout parameters the host wrapped for instantiate, or nil. Anything that isn't a dictionary gives the
// defaults; inside a dictionary, any key or value that isn't a string is skipped (core/simplaylist/PanelHostParams.h). -init is
// -initWithParameters:nil.
- (instancetype)initWithParameters:(nullable NSDictionary *)params NS_DESIGNATED_INITIALIZER;

// The controller is always made with layout parameters; there is no nib or archive to load it from.
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, readonly) SimPlaylistView *playlistView;

// Back to the results (S43), for the embedded Browser of a jl_search: a fresh Backspace in this panel while it shows the
// router's Browser calls it. nil in any other panel, which asks for the element in its window (SearchPageShortcut.h's
// runBackToResults).
@property (nonatomic, copy, nullable) void (^backToResults)(void);
// The jl_search element's embedded Browser: Left (-1) or Right (+1) there shows its other source (S46). YES: taken.
@property (nonatomic, copy, nullable) BOOL (^switchSource)(NSInteger delta);
// The same Browser: Up there with the focus on the first track goes to the element's field (S49). nil in any other panel.
@property (nonatomic, copy, nullable) void (^toField)(void);
// Whether this panel shows the router's Browser playlist now, by whatever binding, with Browsing on. Main thread.
- (BOOL)showsBrowserPlaylist;

// Playlist event handlers (called from PlaylistCallbacks)
- (void)handlePlaylistSwitched;
// What the active playlist's item callbacks and the metadb's said since the last flush, the same for
// every panel. changedTracks is null when no metadb note came; the flush builds it once for all of them.
- (void)applyPlaylistChanges:(const std::shared_ptr<const simplaylist::PlaylistChanges> &)changes
               changedTracks:(const simplaylist::ChangedTracksPtr &)changedTracks;
// A playlist was created, removed or the tab order rearranged. Numbers have moved, and the active
// playlist may be another one by now.
- (void)handlePlaylistSetChanged;
// The host's selection or focus changed in a playlist (D207). bound NO: the panels' own callback's, in the active
// playlist, ref its GUID while a bound panel shows a playlist and nullopt otherwise; a panel that follows the active
// playlist takes it as it always has. bound YES: the bound callback's, in ref, a playlist a bound panel shows, while
// another was active. A bound panel takes either only in the playlist it shows
// (PlaylistViewportSession::takesChangeIn).
- (void)handleSelectionChangedInPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref bound:(BOOL)bound;
- (void)handleFocusChanged:(NSInteger)from
                        to:(NSInteger)to
                inPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref
                     bound:(BOOL)bound;

// Playback event handlers
- (void)handlePlaybackNewTrack;
- (void)handlePlaybackStopped;

// Queue event handlers
- (void)handleQueueChanged;

// Rebuild the view from current playlist
- (void)rebuildFromPlaylist;

// For on_quit: a column gesture that hasn't ended is stored now.
- (void)storeColumnGestureForQuit;

// For on_quit: the current playlist's position is stored now. Layouts are flushed after this.
- (void)persistPositionForQuit;

// Stop any running group detection (called at shutdown, after the save above)
- (void)cancelGroupDetection;

// For on_quit, after the saves: lets go of the list it holds, and with it the host's handles.
- (void)releaseTracksForQuit;

// For the background builder (N1), on main. The spec this panel's layouts are detected under, and whether it's idle:
// no job of its own out, no window up, no lookup of changed tracks out.
- (simplaylist::GroupSpec)backgroundBuildSpec;
- (BOOL)isIdleForBackgroundBuild;

@end

// The welcome sheet's live preview (D310), from Integration/WelcomeCoordinator.mm, on main; implemented in
// SimPlaylistController+Styles.mm, which holds the preview session. Show: the sheet's look (core/simplaylist/StylePreview.h's
// PreviewLook) over the stored settings, through the Display Style menu's preview session, with nothing written. A panel
// previewing already shows it; a visible one with no jl_style and no menu's session begins its session first; any other
// does nothing (core/simplaylist/WelcomeSheetPolicy.h's welcomePreviewStep). End: the sheet's session ends, kept (Done, after its
// writes: the settings as now stored, at the pin) or reverted (the stored settings at the pin); nothing for a panel with no
// such session.
@interface SimPlaylistController (WelcomePreview)
- (void)welcomePreviewShow:(const simplaylist::PreviewLook &)look;
- (void)welcomePreviewEndKeeping:(BOOL)keep;
@end

#if SIMPLAYLIST_PROBE
// What Integration/OpenPathProbe.mm reads from the controller, and the only way it
// reads it. Compiled out of normal builds. Code that moves keeps this working.
@interface SimPlaylistController (OpenPathProbe)
// The layout parameters as parsed at init, in PanelHostParams.h's describe form:
// "shell=1 slot=main chrome=full bind=active".
- (NSString *)probeHostParams;
// The viewport's position, from -[SimPlaylistView anchorIndex:offset:]. NO when there is none.
- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
// The position this playlist would open at: the one held in memory, else its persisted
// one. NO when it has neither.
- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset;
// For the reference shots. The panel stops hearing the host and the settings, for good, so a
// shot panel next to it is the only one that rebuilds. It stays on screen as it is.
- (void)probeDetachFromHost;
// No scrollers: their style is a system preference, and an overlay's fade would be in a shot.
- (void)probeRemoveScrollers;
- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset;
- (void)probeScrollToTop;
// A draw found a key neither held nor wanted, and it may be showing another size meanwhile.
- (BOOL)probeArtPlanStale;
- (BOOL)probeArtSizeHolding;
// An answer has come and the 16 ms batch hasn't fired yet.
- (BOOL)probeArtRedrawScheduled;
// The scroll position moves by this much, clamped to the list, as a scroll would.
- (void)probeScrollBy:(double)points;
- (double)probeScrollY;
// What memory has for a group's cover, with no plan touched and nothing asked for. Neither: no answer yet.
- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt;
// A detection job of this panel's is out, a rebuild's or an edit's, or a lookup of changed tracks (S20). An edit
// can start either with no rebuild.
- (BOOL)probeEditWorkPending;
// The knob trial (S23): the knob test reads held, as if the scroller's knob were held, until NO, which lets go of it
// as NSScrollViewDidEndLiveScrollNotification does, and takes what waited. A real drag would need the window key.
- (void)probeSetKnobHeld:(BOOL)held;
// An answer came back while it was held, and waits for the release.
- (BOOL)probeKnobWaiting;
// The panels trial: what one panel shows, by NSNumber unless noted. params (NSString): the parsed layout parameters,
// "host=1 slot=main chrome=full bind=active". scroll_draws_background, header_glass, view_glass: the three fills' flags.
// blur: an NSVisualEffectView is a subview of the root. header_hidden, header_accent: the header bar's hidden and
// accentMode. clip_w: the clip view's width. content_w: group column, gutter and the view's columns' widths. fill_index:
// the column that fills the width, the columns controller's fitter's: -1 in classic (forceFill NO) and with no columns,
// a shell panel's fill column otherwise; stored_fill_w: that column's width in the stored layout, -1 with no fill
// column. scroll_x, scroll_top, scroll_w, scroll_h: the scroll view's rect in the root, in points from its top left.
// W2's: current (NSString), the playlist on screen as its GUID's text, upper case with no braces, empty for none; opens,
// the session's opens so far; bind_text (NSString), jl_bind's value as the host passed it, empty with none. W7's: band
// (NSString), the band's state as core/simplaylist/RoleBandText.h names it, "-" for a panel with no band; band_h, its height, and
// header_h, the column header's where it shows, each 0 for none. P9-1's: band_button, whether the band shows its button
// (NO for a panel with no band).
- (NSDictionary<NSString *, id> *)probePanelSummary;
// Drives the columns controller's header delegate as a drag of a column's divider would: the first column that is neither
// locked nor the fill column, to its width plus points over steps calls, the header bar marked for display after each as
// its mouseDragged: does, then the drag's end, which stores the layout and tells the other panels. column: which, -1 for
// none (nothing else then); width_before, width_after: what it shows; stored_before, stored_after: its width in the
// stored layout, -1 for none.
- (NSDictionary<NSString *, NSNumber *> *)probeResizeColumnBy:(double)points steps:(NSInteger)steps;
// The live style preview (Y14), as the Display Style menu drives it but with no menu and no delay: a session begins pinned
// at that track as a right-click on it pins it (-1: the column header menu's rule, the first selected track in view, else
// the capture), each choice shows as a highlight resting on it does (kDisplayStyleChoices' index, -1 the stored
// settings), and the end reverts, or with a choice of 0 or more commits it as the item's action does (its keys written,
// SettingsChanged posted). Whether a session is under way.
- (void)probeStylePreviewBegin:(NSInteger)index;
- (void)probeStylePreviewChoice:(NSInteger)choice;
- (void)probeStylePreviewEnd:(NSInteger)commitChoice;
- (BOOL)probeStylePreviewActive;
// The welcome trial (Z6, D310): what the panel draws, from the settings it last applied, a preview's included. style: the
// view's display style; size: the size the sheet's size pop-up names for that style, the tile size in Grid, else the row
// size as drawn (core/simplaylist/WelcomeSheetPolicy.h's welcomeRowSize); welcome: 1 while the welcome sheet's preview session is
// under way on it, 2 while a menu's is, 0 with none.
- (NSDictionary<NSString *, NSNumber *> *)probeAppliedLook;
// The panels trial's menu_preview: the track menu popped on the right-click path, at the middle of that track's row as a
// right-click there would (blocks while the menu tracks, as the real one does); a highlight of an option in the Display
// Style menu last built, through its delegate as AppKit calls it, opening it first through its delegate if AppKit hasn't
// (a submenu the pointer never reached): 1 if a menu was there, 3 if this opened it too, 0 for none; and that menu's
// tracking cancelled, its top menu's, NO with no menu.
- (void)probePopTrackMenuAt:(NSInteger)index;
- (NSInteger)probeStyleMenuHighlight:(NSInteger)choice;
- (BOOL)probeStyleMenuCancelTracking;
// The router trial's Q step (W15): the queue column's map for the playlist on screen, row to 1-based queue position, as
// the columns controller builds it now (SimPlaylistColumnsController's probeQueueMap).
- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap;
// The roles shots (W17): the band as it says the state core/simplaylist/RoleBandText.h names state (its probe name, "browser" say) with
// text as that state's text (a label, a name), with the state's button by its title, [Save] on the states that have it, as
// -refreshBand would show them (a click on it does nothing); the state is what the "# panel" line's band= then says. nil for state reads the band again
// (-refreshBand), as the shot's end does. NO, with nothing changed, for a panel with no band or a name no state has. And
// whether the panel follows the active playlist (no jl_bind target), and the host's number for the playlist on screen,
// -1 for none, by which the shots take a bound panel's playlist as it is rather than switch to it.
- (BOOL)probeSetBandText:(nullable NSString *)text state:(nullable NSString *)state;
- (BOOL)probeFollowsActive;
- (NSInteger)probeShownPlaylistIndex;
// W18b: whether the panel's band is up and shows exactly text, which the probe works out from its own read of the playlist
// and its origin. NO for a panel with no band, or a hidden one. Only the answer leaves the panel, never its text, which names
// a playlist (the "# panel" line's band= names the state alone).
- (BOOL)probeBandShows:(NSString *)text;
// The kinds trial (display-profiles design A.9): the kind pin the panel last resolved, by NSNumber unless noted. kind
// (NSString): main, linked or search (core/simplaylist/KindStyle.h's kindName); from (NSString): none, layout or kind; pinned: the
// style it pins, -1 for none; style: the display style of the settings the panel applied; view_style: its view's.
- (NSDictionary<NSString *, id> *)probeKindPin;
// The status trial (p9s-design section 6, S6): the panel's status pill and what it sits over, by NSNumber unless noted.
// has_pill: the pill was made (the first line, D3); pill_views: the root's subviews that are status pills (0 with no
// provider, D3); shown: the pill is made and not hidden; visible: and nothing above it is hidden either; above: the pill is
// above the scroll view among the root's subviews; draws: the pill's -drawRect: count; popover: its popover open; rows: the
// open popover's rows, -1 while it isn't open; stale: the line shows dimmed (D9); progress (NSString): the open popover's
// first row's "n/m", empty for none. NSValue rects in the root's coordinates: pill_frame (NSZeroRect with no pill), scroll_frame,
// clip_frame (the clip view's frame); and clip_bounds, doc_frame (the document view's frame in the clip). right_margin and
// bottom_margin: the pill from the clip's right and bottom edges, in points (0 with no pill).
- (NSDictionary<NSString *, id> *)probeStatusSummary;
// The panel's status pill, nil until its first line: the trial presses it, closes its popover and sends it a wheel event
// as AppKit would.
- (nullable NSView *)probeStatusPill;
@end

// The browsing_hidden trial (p9-design P9-1): whether this panel's track menu would offer Show in Browser now, by the read
// the menu makes (PlaylistCommands' -mayShowInBrowser, UI/SimPlaylistContextMenu.mm). In SimPlaylistController.mm, which
// holds the commands; compiled out of normal builds.
@interface SimPlaylistController (OpenPathProbeCommands)
- (BOOL)probeShowsShowInBrowser;
// This panel's track menu for the playlist's first track, as a right-click builds it and not shown (S43, K1); nil with no
// track or when the host builds none.
- (nullable NSMenu *)probeTrackMenu;
// The same for the track at an index of the playlist on screen (K6).
- (nullable NSMenu *)probeTrackMenuAt:(NSInteger)index;
@end
#endif

NS_ASSUME_NONNULL_END
