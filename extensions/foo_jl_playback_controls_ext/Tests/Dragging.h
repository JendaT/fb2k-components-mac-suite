//
//  Dragging.h
//  foo_jl_playback_controls_ext
//
//  A drag as its destination sees it. A real one needs the real mouse.
//

#pragma once

#import <Cocoa/Cocoa.h>

@interface Dragging : NSObject <NSDraggingInfo>
@property (nonatomic) NSPoint draggingLocation;
@property (nonatomic, strong) NSPasteboard *draggingPasteboard;
@property NSDraggingFormation draggingFormation;
@property BOOL animatesToDestination;
@property NSInteger numberOfValidItemsForDrop;
@end
@implementation Dragging
- (NSWindow *)draggingDestinationWindow { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationMove; }
- (NSPoint)draggedImageLocation { return self.draggingLocation; }
- (NSImage *)draggedImage { return nil; }
- (id)draggingSource { return nil; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)point {}
- (NSArray<NSString *> *)namesOfPromisedFilesDroppedAtDestination:(NSURL *)url { return nil; }
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options forView:(NSView *)view classes:(NSArray<Class> *)classes
                            searchOptions:(NSDictionary<NSPasteboardReadingOptionKey, id> *)search
                               usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
- (NSSpringLoadingHighlight)springLoadingHighlight { return NSSpringLoadingHighlightNone; }
- (void)resetSpringLoading {}
@end
