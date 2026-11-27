//
//  JLShellPages.h
//  foo_jl_shell
//
//  The content area: one hosted component per page, a segmented control to
//  switch. Pages are hidden, never destroyed, so they keep their state and
//  well-behaved components pause while hidden (readiness contract, section 3).
//
//  A 36 pt header holds the switcher, centred, and an optional trailing
//  accessory. It is there when there are two or more pages or an accessory;
//  otherwise the page fills the view. Right-clicking its empty space shows
//  the shell menu.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellPagesViewController : NSViewController
/// `titles` are optional page labels in page order; a missing or empty one
/// falls back to a short built-in label, then the element's own name.
/// `diagnostics` (meter=1) adds the page CPU sampler and the safe-area line.
- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                         diagnostics:(BOOL)diagnostics;
/// A view at the header's trailing edge, 8 pt in, centred vertically; it
/// keeps its own size. Setting one brings the header in, nil takes it out
/// again with a single page.
@property (nonatomic, strong, nullable) NSView* trailingAccessory;
@end

NS_ASSUME_NONNULL_END
