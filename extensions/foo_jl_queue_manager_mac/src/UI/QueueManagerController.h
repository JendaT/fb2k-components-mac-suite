//
//  QueueManagerController.h
//  foo_jl_queue_manager
//
//  Main view controller for Queue Manager UI element
//

#pragma once

#import <Cocoa/Cocoa.h>

@interface QueueManagerController : NSViewController <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>

// Main views
@property (nonatomic, strong) NSScrollView* scrollView;
@property (nonatomic, strong) NSTableView* tableView;
@property (nonatomic, strong) NSTextField* statusBar;

// State
@property (nonatomic) BOOL transparentBackground;

// Reload queue contents from SDK
- (void)reloadQueueContents;

// Remove selected items from queue
- (void)removeSelectedItems;

// Play selected item (double-click action)
- (void)playSelectedItem;

@end
