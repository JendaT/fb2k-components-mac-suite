//
//  JLShellTransport.h
//  foo_jl_shell
//
//  The transport bar: a fixed-height region (not a split) holding playback
//  controls and a seekbar inside a glass capsule (NSGlassEffectView on
//  macOS 26+, a vibrancy view before that).
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellTransportViewController : NSViewController
/// `controls` and `seekbar` are layout names; nil leaves that part out.
/// The controls get a fixed width, the seekbar takes the rest.
- (instancetype)initWithControls:(nullable NSString*)controls
                         seekbar:(nullable NSString*)seekbar
                   controlsWidth:(CGFloat)controlsWidth
                          height:(CGFloat)height;
@end

NS_ASSUME_NONNULL_END
