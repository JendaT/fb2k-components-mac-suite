//
//  PlaylistCommands.h
//  foo_simplaylist_mac
//
//  core/simplaylist/PanelCommands.h with Foundation's types: what a panel does to the host's playlist when the user acts
//  on the list on screen. What each command checks and which host calls it makes, in which order, is said there, and
//  tests/PanelCommandsTests.cpp holds it. Here: index sets, blocks, objects for a press and a drag's capture, and the
//  main queue as the hop.
//  Foundation only, no SDK and no view. Main thread only. One a panel, owned by its controller.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/PanelCommands.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include <memory>
#include <optional>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

// A DragCapture as a view keeps it: opaque to the view, held for the length of the drag and never archived. Made by
// -captureIndices:, taken by -receiveCapture:atInsertionIndex:move:, whichever panel's commands the drop lands in.
@interface SimPlaylistDragCapture : NSObject
- (instancetype)initWithCapture:(simplaylist::DragCapture)capture NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (const simplaylist::DragCapture &)capture;
@end

// SortMenuState, by the same numbers.
typedef NS_ENUM(NSInteger, PlaylistSortMenu) {
    PlaylistSortMenuHidden = 0,
    PlaylistSortMenuDisabled,
    PlaylistSortMenuEnabled,
};

// ColumnSortEnd, by the same numbers.
typedef NS_ENUM(NSInteger, ColumnSortResult) {
    ColumnSortResultSorted = 0,
    ColumnSortResultAlreadyInOrder,
    ColumnSortResultRefused,
    ColumnSortResultNoPattern,
    ColumnSortResultDropped,
    ColumnSortResultCancelled,
    ColumnSortResultGone,
};

@interface PlaylistCommands : NSObject

// PanelCommands::Setup. target nil: the active playlist, which is what every panel but a bound one passes. hop nil:
// dispatch_async to the main queue. log nil: nothing is logged.
- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<simplaylist::PlaylistRef> (^)(void))playlist
                      target:(nullable std::optional<simplaylist::PlaylistRef> (^)(void))target
                         hop:(nullable void (^)(dispatch_block_t block))hop
                         log:(nullable void (^)(NSString *line))log NS_DESIGNATED_INITIALIZER;
// With no target: the active playlist's commands.
- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<simplaylist::PlaylistRef> (^)(void))playlist
                         hop:(nullable void (^)(dispatch_block_t block))hop
                         log:(nullable void (^)(NSString *line))log;
- (instancetype)init NS_UNAVAILABLE;

- (std::optional<simplaylist::PlaylistRef>)gatedPlaylist;

// The indices are copied at the call; focus is read after the hop.
- (void)pushSelection:(NSIndexSet *)indices focusAfterHop:(NSInteger (^)(void))focus;

- (simplaylist::FocusEchoAction)focusEchoFor:(NSInteger)to
                                   inPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref;
- (simplaylist::FocusEchoAction)focusEchoFor:(NSInteger)to;  // in the playlist on screen
+ (void)forgetPushedFocusIn:(const std::optional<simplaylist::PlaylistRef> &)ref;
+ (void)forgetPushedFocus;

// Equal under isEqual: to another exactly when both are the same playlist and the same host track. It holds the host's
// track until it's let go of, so a view drops it when a drag ends and at quit.
- (nullable id)pressedTrackAt:(NSInteger)playlistIndex;

- (nullable NSMutableIndexSet *)hostSelection;  // a new set the caller keeps; nil when there's no such playlist
- (NSInteger)hostFocus;                         // -1 for none

- (void)undoPanelPlaylist;
- (void)redoPanelPlaylist;

- (void)activateIndex:(NSInteger)playlistIndex preserveQueue:(BOOL)preserveQueue;
- (void)playPauseWithFocus:(NSInteger)focus
                 selection:(nullable NSIndexSet *)selection
             preserveQueue:(BOOL)preserveQueue;
- (void)queueIndices:(NSIndexSet *)indices;

- (BOOL)mayShowInBrowser;
- (BOOL)showsBrowser;
- (BOOL)showIndices:(nullable NSIndexSet *)indices;

// The view's own set may be given: it's read again after the commit, whose callbacks may bring it up to date.
- (void)removeIndices:(nullable NSIndexSet *)indices;

- (PlaylistSortMenu)sortMenu;
- (void)sortPattern:(nullable NSString *)pattern selectionOnly:(BOOL)selectionOnly;  // nil shuffles
- (void)reverseSelectionOnly:(BOOL)selectionOnly;

- (simplaylist::ColumnSortState)columnSortState;
- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                        completion:(nullable void (^)(ColumnSortResult result))completion;
- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                       willReorder:(nullable void (^)(void))willReorder
                        completion:(nullable void (^)(ColumnSortResult result))completion;
- (void)cancelColumnSort;
- (BOOL)columnSortRunning;

- (nullable SimPlaylistDragCapture *)captureIndices:(NSIndexSet *)indices;
- (BOOL)dragIndicesNameActivePlaylist;
- (void)receiveCapture:(SimPlaylistDragCapture *)capture atInsertionIndex:(NSInteger)insertionIndex move:(BOOL)move;

// A path or location with no UTF-8 form is left out, and a URL with no absoluteString.
- (void)insertPaths:(NSArray<NSString *> *)paths atInsertionIndex:(NSInteger)insertionIndex;
- (void)insertLocations:(NSArray<NSString *> *)paths
               subsongs:(NSArray<NSNumber *> *)subsongs
       atInsertionIndex:(NSInteger)insertionIndex;
// Each URL goes to the host as importURLString writes it (ImportURLString.h).
- (void)importURLs:(NSArray<NSURL *> *)urls atInsertionIndex:(NSInteger)insertionIndex keepOrder:(BOOL)keepOrder;

@end

NS_ASSUME_NONNULL_END
