//
//  BiographyCreditView.h
//  foo_jl_biography_mac
//
//  Whose a text or a picture is, with links
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "biography/CreditText.h"

NS_ASSUME_NONNULL_BEGIN

/// Opens links in the browser. Never takes the keyboard, so that the lightbox keeps hearing its keys.
@interface BiographyCreditView : NSTextView

/// Called for a click on the name that opens the menu of the texts
@property (nonatomic, copy, nullable) void (^onTexts)(void);

- (void)setTextColor:(NSColor *)plain linkColor:(NSColor *)link size:(CGFloat)size alignment:(NSTextAlignment)alignment;
- (void)showRuns:(const std::vector<jl::biography::LinkRun> &)runs;

/// Of the text, if its lines wrap at this width
- (NSSize)sizeForWidth:(CGFloat)width;

@end

NS_ASSUME_NONNULL_END
