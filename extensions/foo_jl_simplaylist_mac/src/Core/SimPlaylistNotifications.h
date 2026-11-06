//
//  SimPlaylistNotifications.h
//  foo_simplaylist_mac
//
//  The component's four internal NSNotification names, in one place.
//
//  These were previously raw string literals at ~21 sites, with a single
//  constant declared in a *view* header that almost none of the posters used.
//  Poster and observer shared no symbol, so a name that no one listened for was
//  indistinguishable from one that worked: no compile error, no runtime error,
//  no log. That failure mode shipped twice — the grouping-preset switch and the
//  custom-column editor both posted into the void. Declaring the names here
//  makes an orphan a missing symbol at build time instead of silence at runtime.
//
//  This header is deliberately free of any SDK or AppKit-view dependency so the
//  preferences panes can import it without pulling in SimPlaylistView.h.
//
//  Channel contract:
//
//    SettingsChanged, RedrawNeeded — a setting changed. They mean the same now:
//                       observers re-read config, compare with what they hold
//                       (SimPlaylistSettings.h) and pay for what differs, so a
//                       poster can't choose wrong.
//    ColumnsChanged   — the custom-column catalogue changed (added, removed,
//                       renamed), or a panel changed the visible layout (resized,
//                       reordered, added, removed) or the group column width.
//                       Observers re-read both and recompile their title-format
//                       scripts. A panel's columns controller posts with
//                       object:self after a user's edit and ignores its own posts.
//                       A repair write doesn't post, or two panels could ping-pong.
//    ArtChanged       — a load has an answer, image or not, for the track whose path
//                       is in SimPlaylistArtChangedKey, at some size. A panel showing
//                       that track's cover at any size redraws.
//                       With no path, every panel redraws and asks for art again:
//                       what's known about missing art has been forgotten, or a
//                       track's art has gone out of date.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const SimPlaylistSettingsChangedNotification;
extern NSString *const SimPlaylistRedrawNeededNotification;
extern NSString *const SimPlaylistColumnsChangedNotification;
extern NSString *const SimPlaylistArtChangedNotification;
extern NSString *const SimPlaylistArtChangedKey;

NS_ASSUME_NONNULL_END
