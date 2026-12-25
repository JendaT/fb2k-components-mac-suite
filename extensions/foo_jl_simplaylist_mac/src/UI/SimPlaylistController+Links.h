//
//  SimPlaylistController+Links.h
//  foo_simplaylist_mac
//
//  Go to the album, artist, year, genre or BPM, the controller's side (unified-search design S43, K6, S48): whether the
//  view's texts may link, what each leads to, and the jl_search element that goes there. The rules are
//  core/simplaylist/BrowserLinks.h's, the elements SimPlaylistMenuSearch.h's registry, the view's side SimPlaylistView+Links.h. The
//  track menu's Go to items (SimPlaylistContextMenu.mm) go the same way.
//
//  With Browsing off nothing is read but the cached mode. Whether an element can be reached is never kept: it is read at
//  each mouse move, click and menu. Main thread.
//

#pragma once

#import "SimPlaylistController.h"
#import "SimPlaylistTrackMenu.h"
#include "../fb2k_sdk.h"
#include "simplaylist/BrowserLinks.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PlaylistChangeFlush.h"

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

// SimPlaylistViewDelegate's four questions and the click, as it has them.
- (BOOL)linksLive;
- (nullable NSString *)linkKeyOfKind:(BrowserLinks::LinkKind)kind atIndex:(NSInteger)index;
- (nullable NSArray<NSString *> *)linkValuesOfKind:(BrowserLinks::LinkKind)kind atIndex:(NSInteger)index;
- (BrowserLinks::LinkKind)linkKindForRange:(NSRange)range;
- (void)goToLink:(BrowserLinks::LinkKind)kind value:(NSString *)value atIndex:(NSInteger)index;
// The track at an index of the playlist on screen, a bound panel's too; none when there is none there. Tag editing's (S47) too.
- (metadb_handle_ptr)linkTrackAt:(NSInteger)index;

// The track menu's item for that track: its title, nil for none. nil for both kinds where links aren't live or with no
// track.
- (nullable NSString *)goToTitleOfKind:(BrowserLinks::LinkKind)kind forTrack:(const metadb_handle_ptr &)track;
// The Go to submenu's (S48): the track's year, its BPM and each of its genres in their order, one that comes again left out.
// Empty where links aren't live or with no track.
- (NSArray<SimPlaylistGoToTag *> *)goToTagsForTrack:(const metadb_handle_ptr &)track;
// The track menu's items of the track's own source: its album and its artist there while the source is ready (S51), and its
// radio, disabled while the source is signed out (S50). Empty where links aren't live, with no track, and for a library file. Asks the providers, so for a menu or a click alone.
- (NSArray<SimPlaylistSourceItem *> *)sourceItemsForTrack:(const metadb_handle_ptr &)track;
// What such an item names into the Browser. Beeps when no element can be reached.
- (void)goToSource:(SimPlaylistSourceItem *)item fromTrack:(const metadb_handle_ptr &)track;
// The track's album, artist, year, genre (value) or BPM into the Browser, through the element core/simplaylist/BrowserLinks.h picks.
// Beeps when there is none or the track has no such key, or not that genre any more.
- (void)goTo:(BrowserLinks::LinkKind)kind value:(NSString *)value fromTrack:(const metadb_handle_ptr &)track;

@end

NS_ASSUME_NONNULL_END
