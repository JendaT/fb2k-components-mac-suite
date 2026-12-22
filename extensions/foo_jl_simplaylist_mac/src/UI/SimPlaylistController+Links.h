//
//  SimPlaylistController+Links.h
//  foo_simplaylist_mac
//
//  Go to the album or artist, the controller's side (unified-search design S43, K6): whether the view's Artist and Album
//  texts may link, what each leads to, and the jl_search element that goes there. The rules are Core/BrowserLinks.h's,
//  the elements SimPlaylistMenuSearch.h's registry, the view's side SimPlaylistView+Links.h. The track menu's two items
//  (SimPlaylistContextMenu.mm) go the same way.
//
//  With Browsing off nothing is read but the cached mode. Whether an element can be reached is never kept: it is read at
//  each mouse move, click and menu. Main thread.
//

#pragma once

#import "SimPlaylistController.h"
#include "../fb2k_sdk.h"
#include "../Core/BrowserLinks.h"
#include "../Core/PlaylistChangeFlush.h"

#include <optional>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (Links)

// The view's linksOffered and showsBrowser for this playlist, the one on screen from here on, and a clicked link that waits
// dropped. From the panel side's showing(), which every open reaches: another playlist, a rebind, the host's undo (D303).
- (void)linksNoteShowing:(const std::optional<simplaylist::PlaylistRef> &)ref;
// The same two, as Browsing went on or off.
- (void)linksNoteBrowsing;
// A flush: a waiting link dropped when tracks came, went or moved in the playlist on screen. A tag edit doesn't drop it.
- (void)linksNoteChanges:(const simplaylist::PlaylistChanges &)changes;

// SimPlaylistViewDelegate's three questions and the click, as it has them.
- (BOOL)linksLive;
- (nullable NSString *)linkKeyOfKind:(BrowserLinks::LinkKind)kind atIndex:(NSInteger)index;
- (BrowserLinks::LinkKind)linkKindForRange:(NSRange)range;
- (void)goToLink:(BrowserLinks::LinkKind)kind atIndex:(NSInteger)index;
// The track at an index of the playlist on screen, a bound panel's too; none when there is none there. Tag editing's (S47) too.
- (metadb_handle_ptr)linkTrackAt:(NSInteger)index;

// The track menu's item for that track: its title, nil for none. nil for both kinds where links aren't live or with no
// track.
- (nullable NSString *)goToTitleOfKind:(BrowserLinks::LinkKind)kind forTrack:(const metadb_handle_ptr &)track;
// The track's album or artist into the Browser, through the element Core/BrowserLinks.h picks. Beeps when there is none or
// the track has no such key.
- (void)goTo:(BrowserLinks::LinkKind)kind fromTrack:(const metadb_handle_ptr &)track;

@end

NS_ASSUME_NONNULL_END
