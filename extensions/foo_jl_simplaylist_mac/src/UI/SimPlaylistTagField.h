//
//  SimPlaylistTagField.h
//  foo_simplaylist_mac
//
//  The field a tag is edited in, over its cell in the list. SDK-free, as the view is.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The field over a cell. It has a field editor of its own, with its own undo and none of the substitutions macOS can make
// while typing, so what is saved is what was typed.
@interface SimPlaylistTagField : NSTextField
// Whether typing goes to it.
@property (nonatomic, readonly) BOOL hasFocus;
@end

NS_ASSUME_NONNULL_END
