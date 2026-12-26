//
//  AlbumArtPreferences.h
//  foo_jl_album_art_mac
//
//  The preferences page. Its rows are in core/album_art/ArtPreferences.h
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtPreferences : NSViewController
@end

/// Opens foobar2000's preferences at the page.
void AlbumArtOpenPreferences(void);

NS_ASSUME_NONNULL_END
