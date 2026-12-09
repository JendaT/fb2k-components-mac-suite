//
//  AlbumArtPlaceholder.h
//  foo_simplaylist_mac
//
//  What a group with no cover draws: one image for the whole process, made on first use. The view draws it, and
//  AlbumArtCache's +placeholderImage hands out the same instance, because the probe counts placeholders by identity.
//
//  AppKit only, no SDK. Scripts/check_sdk_free.sh compiles it without one.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtPlaceholder : NSObject

// The placeholder: a dark square with a music note, 128 by 128 points. Always the same object.
+ (NSImage *)placeholderImage;

@end

NS_ASSUME_NONNULL_END
