//
//  SimPlaylistNotifications.h
//  foo_simplaylist_mac
//
//  The component's internal NSNotification names, in one place.
//
//  These were previously raw string literals at ~21 sites, with a single
//  constant declared in a *view* header that almost none of the posters used.
//  Poster and observer shared no symbol, so a name that no one listened for was
//  indistinguishable from one that worked: no compile error, no runtime error,
//  no log. That failure mode shipped twice — the grouping-preset switch and the
//  custom-column editor both posted into the void. Declaring the names here
//  makes an orphan a missing symbol at build time instead of silence at runtime.
//
//  What they mean is the same for C++ parts, which hear and post them through one hub (simplaylistNotices(),
//  core/simplaylist/Notices.h): each post of a name below but ViewRevealed and ShellSwitched reaches it, and each notice
//  posted there goes out under its name, all before the post returns.
//
//  This header is deliberately free of any SDK or AppKit-view dependency so the
//  preferences panes can import it without pulling in the views.
//
//  Channel contract:
//
//    SettingsChanged, RedrawNeeded — a setting changed. They mean the same now:
//                       observers re-read config, compare with what they hold
//                       (SimPlaylistSettings.h) and pay for what differs, so a
//                       poster can't choose wrong.
//    ColumnsChanged   — the custom-column catalogue changed (added, removed,
//                       renamed), a panel or the Preferences changed a set's layout
//                       (resized, reordered, added, removed), or a panel the group
//                       column width. SimPlaylistColumnsChangedSetKey says which
//                       set's, List's or Rows' (K3); without it both, as after an
//                       edit of the catalogue, and from a poster that doesn't say.
//                       Every panel re-reads List's layout on a post about List,
//                       whatever it draws, or its next save would put back an old
//                       one; Rows' set on one about Rows, if it has loaded it. The
//                       group column width is re-read whatever the post is about.
//                       The Preferences pages that list columns re-read too.
//                       A panel's columns controller and those pages post with
//                       object:self after a user's edit and ignore their own posts.
//                       A repair write doesn't post, or two panels could ping-pong.
//    ArtChanged       — an answer came, image or not, for the cover in
//                       SimPlaylistArtChangedKey (ArtStore.h's artStoreKey), at some
//                       size, from the store or from a fetch. A panel showing that
//                       cover at any size redraws.
//                       With no cover, every panel redraws and asks for art again:
//                       what's known about missing art has been forgotten, or the
//                       cache has been cleared.
//    BrowsingChanged  — the play router has applied jl.browsing.enabled (p7-design K4):
//                       its start hop, a hop after on_init, and every change since.
//                       Posted on main by Integration/PlayRouterService.mm; role
//                       panels (W14) re-resolve their playlist and band.
//    BrowserKindChanged — with Browsing on, the Browser playlist came to hold a source's
//                       radio, or holds none any more (S50), whoever changed it. Posted
//                       on main by Integration/PlaylistKindsService.mm, a hop after the
//                       change, and once after a launch's first one. The search strip
//                       lights the icon of the kind's style; the Browser's panels go by
//                       their own flush.
//    BrowserWentBack  — Back put an earlier screen into the Browser playlist (S52).
//                       Posted on main by core's BrowsingVerbs, after the write and
//                       the selection. A jl_search element drops its running Show
//                       and takes the screen's own up again.
//    ViewRevealed     — a panel's view can be seen where it couldn't: a hidden
//                       ancestor shown again (a shell page selected, which only
//                       toggles hidden) or the view put back into a window (a tab
//                       view's tab selected). Neither opens a playlist, so neither
//                       lands. Posted on main by the panel's window, object: the
//                       view. The welcome sheet's coordinator re-checks on it while
//                       the sheet is unanswered (p8-design L8).
//    ShellSwitched    — Try JL Shell's install switched the window to JL Shell from its
//                       restart question, or tried to (P17). Posted on main by
//                       Integration/ShellDependency.mm, object: the install's manager
//                       (simplaylistShellDependency()); SimPlaylistShellSwitchRestartFailedKey
//                       an NSNumber, YES when the switch was done but foobar2000's restart
//                       didn't run. The Preferences page lays its Try JL Shell card out again.
//

#import <Foundation/Foundation.h>

#include "simplaylist/Notices.h"
#include "CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const SimPlaylistSettingsChangedNotification;
extern NSString *const SimPlaylistRedrawNeededNotification;
extern NSString *const SimPlaylistColumnsChangedNotification;
extern NSString *const SimPlaylistColumnsChangedSetKey;
extern NSString *const SimPlaylistColumnsChangedList;
extern NSString *const SimPlaylistColumnsChangedRows;
// Whether a ColumnsChanged post is about that set: the one it names, or either when it names none this build knows.
BOOL SimPlaylistColumnsChangedIn(NSNotification *notification, NSString *set);
extern NSString *const SimPlaylistArtChangedNotification;
extern NSString *const SimPlaylistArtChangedKey;
extern NSString *const SimPlaylistBrowsingChangedNotification;
extern NSString *const SimPlaylistBrowserKindChangedNotification;
extern NSString *const SimPlaylistBrowserWentBackNotification;
extern NSString *const SimPlaylistViewRevealedNotification;
extern NSString *const SimPlaylistShellSwitchedNotification;
extern NSString *const SimPlaylistShellSwitchRestartFailedKey;

// The component's hub. A notice posted there has no object: its sender is Notice::from, which for one posted under a name
// is that post's object. Main thread.
simplaylist::Notices &simplaylistNotices();

NS_ASSUME_NONNULL_END
