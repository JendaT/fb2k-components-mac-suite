//
//  PlaylistOrganizerController.h
//  foo_plorg_mac
//
//  Main controller for the Playlist Organizer panel
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "PlorgOutlineView.h"
#import "UUIDRemappingWindowController.h"

NS_ASSUME_NONNULL_BEGIN

@class TreeNode;
@class TreeModel;

@interface PlaylistOrganizerController : NSViewController <NSOutlineViewDataSource, PlorgOutlineViewDelegate, UUIDRemappingWindowDelegate>

@property (nonatomic, strong, readonly) NSOutlineView *outlineView;
@property (nonatomic, strong, readonly) NSScrollView *scrollView;

@end

// Files and folders dropped from the Finder (POSIX paths): through the link when "Store share tracks through the
// link" is on (PlorgLinkPaths.h), then foobar2000's import, appended to the playlist named foobarName when it
// completes. NO when there is nothing to import. Main thread.
FOUNDATION_EXTERN BOOL PlorgImportDroppedPaths(NSArray<NSString *> *paths, NSString *foobarName);

NS_ASSUME_NONNULL_END
