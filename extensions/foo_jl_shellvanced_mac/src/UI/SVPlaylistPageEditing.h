//
//  SVPlaylistPageEditing.h
//  foo_jl_shellvanced_mac
//
//  Private to the playlist page (Objective-C++): state shared by the controller
//  and its Editing category (SVPlaylistPageEditing.mm) (remove, drag reorder / drop in / drag out, undo).
//  Main thread only.
//

#pragma once

#import "SVPlaylistPageViewController.h"
#include <vector>
#include "../fb2k_sdk.h"
#import "SVPlaylistPageMenu.h"
#import "SVPlaylistPageViews.h"

/// YES after foobar2000's on_quit: never touch its services again.
bool SVPlaylistPageIsShutDown();

@interface SVPlaylistPageViewController () {
@package
    SVPlaylistTrackTable *_table;
    NSString *_playlistName;
    t_size _index;                       // current index of the shown playlist (kept current on every structure event)
    metadb_handle_list _handles;         // snapshot of the playlist; row == playlist item index (Task 5: via itemIndexForRow)
    NSUInteger _showToken;               // bumped when another playlist is shown or the page clears (not on rename)

    // Drag and drop
    std::vector<size_t> _dragItems;      // item indices of this table's drag in progress (ascending)
    metadb_handle_list _dragHandles;     // the handles they held at drag start
    NSUInteger _dragShowToken;           // _showToken when the drag began
    NSInteger _dropChangeCount;          // validateDrop decodes the pasteboard once per drag
    NSDictionary *_dropRows;
    BOOL _dropHasFiles;
}
/// Task 5: YES while the in-page filter hides rows. Drag reorder is refused then.
@property (nonatomic, readonly) BOOL filterActive;
// Controller (SVPlaylistPageViewController.mm)
- (t_size)itemIndexForRow:(NSInteger)row;
- (NSInteger)rowForItemIndex:(t_size)item;
- (void)playItem:(t_size)item;
@end

@interface SVPlaylistPageViewController (Editing) <NSMenuItemValidation>
- (t_size)livePlaylistIndex;
/// (item index, handle) pairs for `rows`, from the current snapshot.
- (SVPlaylistPicks)picksForRows:(NSIndexSet *)rows;
/// Removes the picked items that are still those handles in the live playlist (one undo step).
- (void)removePicks:(const SVPlaylistPicks &)picks;
/// Plays from the first picked track wherever it is now; beeps when it is gone.
- (void)playPicks:(const SVPlaylistPicks &)picks;
- (void)undoOrRedo:(BOOL)redo;
@end
