//
//  VectorscopeBarsView.h
//  foo_jl_vectorscope_mac
//
//  The moving part of the correlation meter, in a view just large enough for
//  it. The bars change every frame; what stands still under them, the tracks,
//  names and scale, belongs to the scope view and isn't drawn again.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface VectorscopeBarsView : NSView
@property (nonatomic, copy, nullable) void (^drawHandler)(void);
@end

NS_ASSUME_NONNULL_END
