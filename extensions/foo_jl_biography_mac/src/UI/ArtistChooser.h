//
//  ArtistChooser.h
//  foo_jl_biography_mac
//
//  The popover in which the user says who an artist is. What it shows is in core/biography/ChooserPage.h
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "biography/ChooserPage.h"

NS_ASSUME_NONNULL_BEGIN

@interface ArtistChooserView : NSView

@property (nonatomic, copy, nullable) void (^onChoice)(NSUInteger row, BOOL onlyAlbum);
@property (nonatomic, copy, nullable) void (^onRetry)(void);

/// Gives the view its size.
- (void)showPage:(const jl::biography::ChooserPage &)page;

@end

@interface ArtistChooser : NSObject

@property (nonatomic, strong, readonly) ArtistChooserView *view;
/// Called once it is gone, whoever closed it
@property (nonatomic, copy, nullable) void (^onClose)(void);

/// Opens below the top edge of this view, or changes what is open.
- (void)showPage:(const jl::biography::ChooserPage &)page in:(NSView *)place;
- (void)close;

@end

NS_ASSUME_NONNULL_END
