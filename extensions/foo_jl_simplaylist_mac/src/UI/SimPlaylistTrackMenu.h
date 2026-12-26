//
//  SimPlaylistTrackMenu.h
//  foo_simplaylist_mac
//
//  The track context menu, from core/simplaylist/TrackMenu.h's list: its own items and their order, around the host's commands, which UI/SimPlaylistContextMenu.mm
//  appends from the SDK where they go:
//  - where links are live (unified-search design S43, K6), Go to Album "X" and Go to Artist "Y" of the clicked track, and
//    Go to with a submenu of its year, BPM and genres (S48), the ones it has; for a track of a source's own, the album and
//    artist there under Local's (S51) and, for a single track, its radio (S50); and a separator first;
//  - with Browsing on, outside the Browser, Show in Browser and a separator (p7-design W16, K14);
//  - Reload Info, Remove but for the Browser's panel with Browsing on (S43, K1), a disabled row for each reload still
//    running, a separator;
//  - the Sort submenu ("Sort", or "Sort Selection" with two or more tracks selected) and the Display Style item, then a
//    separator after whichever there is;
//  - the host's commands and the decorators' actions;
//  - a separator and Focus Playing Now.
//  With Browsing off, every install's state (Browsing is built but hidden, D250), the items, their titles and their order
//  are 7e6fc44's. What the menu needs to know is asked of the source, in a fixed order.
//
//  SDK-free (Scripts/check_sdk_free.sh), so Tests/SimPlaylistTrackMenuTests.mm builds it window-less.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/TrackMenu.h"
#include "../Core/CoreNames.h"
#import "../Core/PlaylistCommands.h"

NS_ASSUME_NONNULL_BEGIN

// A Sort entry's tag: its action, with kSortSelectionOnlyFlag when it sorts only the selection, so a click acts on what
// the menu was built for. A pattern entry's pattern is its representedObject.
enum : NSInteger {
    kSortActionPrompt = (NSInteger)simplaylist::SortAction::Prompt,  // "Sort by..." - ask for a title-formatting pattern
    kSortActionRandomize = (NSInteger)simplaylist::SortAction::Randomize,
    kSortActionReverse = (NSInteger)simplaylist::SortAction::Reverse,
    kSortActionPattern = (NSInteger)simplaylist::SortAction::Pattern,  // representedObject holds the pattern
};
inline constexpr NSInteger kSortSelectionOnlyFlag = 1 << 16;

// An item of the Go to submenu (S48), its representedObject: a year, a BPM or one genre.
@interface SimPlaylistGoToTag : NSObject
- (instancetype)initWithTitle:(NSString *)title kind:(BrowserLinks::LinkKind)kind value:(NSString *)value;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) BrowserLinks::LinkKind kind;
@property (nonatomic, readonly) NSString *value;  // the genre as the tag has it; "" for the others
@end

// An item that goes to the clicked track's own source (S50), its representedObject: which provider, and what of the track.
@interface SimPlaylistSourceItem : NSObject
- (instancetype)initWithTitle:(NSString *)title
                     provider:(NSString *)provider
                     relation:(SourceRelations::Relation)relation
                      enabled:(BOOL)enabled;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *provider;  // its GUID text
@property (nonatomic, readonly) SourceRelations::Relation relation;
@property (nonatomic, readonly) BOOL enabled;
@end

// What the menu is built from, and where its items' actions go.
@protocol SimPlaylistTrackMenuSource <NSObject>
// Each read once a build, in this order.
// The titles of Go to Album and Go to Artist, for the clicked track (K6); nil leaves the item out. Both nil with Browsing
// off, with no jl_search element that can be reached and with no track clicked.
- (nullable NSString *)trackMenuGoToAlbumTitle;
- (nullable NSString *)trackMenuGoToArtistTitle;
// What the clicked track's own source has for it (S50, S51), a radio left out of a menu for several tracks; empty for a
// library file, and with links not live.
- (NSArray<SimPlaylistSourceItem *> *)trackMenuSourceItems;
// The Go to submenu's, in its order: the year and the BPM, then the genres. Empty leaves the item out.
- (NSArray<SimPlaylistGoToTag *> *)trackMenuGoToTags;
// Show in Browser applies in this panel (PlaylistCommands' -mayShowInBrowser): NO with Browsing off.
- (BOOL)trackMenuShowsShowInBrowser;
// Remove is in the menu: NO in a panel showing the router's Browser with Browsing on, where nothing is removed.
- (BOOL)trackMenuShowsRemove;
// The reload operations' progress rows' titles, the completed ones dropped first.
- (NSArray<NSString *> *)trackMenuReloadProgressTitles;
// The Sort submenu's state (PlaylistCommands' -sortMenu).
- (PlaylistSortMenu)trackMenuSortMenu;
// The Display Style item, a new one each call; nil for none.
- (nullable NSMenuItem *)trackMenuDisplayStyleItem;
// Focus Playing Now's enabled state, read after the host's commands are in.
- (BOOL)trackMenuFocusPlayingNowEnabled;

// The items' actions, each sent to the source.
- (void)goToAlbumClicked:(NSMenuItem *)sender;
- (void)goToArtistClicked:(NSMenuItem *)sender;
- (void)goToTagClicked:(NSMenuItem *)sender;  // its representedObject says which
- (void)goToSourceClicked:(NSMenuItem *)sender;  // likewise
- (void)showInBrowserClicked:(NSMenuItem *)sender;
- (void)reloadInfoClicked:(NSMenuItem *)sender;
- (void)removeSelectedTracksClicked:(NSMenuItem *)sender;
- (void)sortMenuItemClicked:(NSMenuItem *)sender;
- (void)focusPlayingNowClicked:(NSMenuItem *)sender;
@end

@interface SimPlaylistTrackMenu : NSObject

// A new menu with no autoenabling, its items' targets the source (held by the items weakly, as an NSMenuItem holds its
// target). selectedCount is how many tracks the menu is for: two or more make it "Sort Selection". hostCommands appends
// the host's commands and the decorators' actions at their place, before Focus Playing Now's separator.
+ (NSMenu *)menuWithSource:(id<SimPlaylistTrackMenuSource>)source
             selectedCount:(NSUInteger)selectedCount
              hostCommands:(void(NS_NOESCAPE ^)(NSMenu *menu))hostCommands;

- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
