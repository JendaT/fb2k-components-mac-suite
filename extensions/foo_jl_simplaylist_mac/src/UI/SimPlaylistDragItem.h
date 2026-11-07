//
//  SimPlaylistDragItem.h
//  foo_simplaylist_mac
//
//  One track on a drag's pasteboard, and what a reader gets for it.
//
//  No foobar2000 SDK: Integration/DragNativePath.h has what asks the host.
//  Unit tested in Tests/DragItemTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Pasteboard type for internal drag & drop
extern NSPasteboardType const SimPlaylistPasteboardType;

// Wraps NSURL pasteboard writing and adds SimPlaylistPasteboardType.
// NSURL's native writing is required for Finder to accept drops.
// The custom type is needed for cross-playlist drops (Plorg, other SimPlaylist panels).
@interface SimPlaylistDragItem : NSObject <NSPasteboardWriting>
@property (nonatomic, copy, nullable) NSURL *fileURL;
@property (nonatomic, copy, nullable) NSData *internalData;
// Writing a file URL to a pasteboard makes AppKit stat the file, on this thread, however it's
// written. So one off the local volumes, with a symlink that may lead off them, or whose path is only
// the host's text for its volume, is only promised, and that stat waits for something to read the URL,
// which a drag inside the app doesn't.
@property (nonatomic, assign) BOOL promisesFileURL;
// What a promise's URL really is, asked once, when something reads a URL type. nil leaves fileURL
// standing. Left unset, there's nothing to ask. It runs on the thread that reads.
@property (nonatomic, copy, nullable) NSString *_Nullable (^pathAtRead)(void);
@end

NS_ASSUME_NONNULL_END
