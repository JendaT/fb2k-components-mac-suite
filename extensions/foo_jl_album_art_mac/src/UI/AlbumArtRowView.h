//
//  AlbumArtRowView.h
//  foo_jl_album_art_mac
//
//  A row of controls that scrolls sideways when it is wider than its place:
//  the small pictures of a search, and the viewer's filters.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The row is its documentView. A wheel that only turns up and down moves it too.
@interface AlbumArtRowView : NSScrollView
@end

NS_ASSUME_NONNULL_END
