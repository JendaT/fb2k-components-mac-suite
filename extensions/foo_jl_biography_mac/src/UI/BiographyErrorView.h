//
//  BiographyErrorView.h
//  foo_jl_biography_mac
//
//  A message with a button to try again
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class BiographyErrorView;

@protocol BiographyErrorViewDelegate <NSObject>
- (void)errorViewDidTapRetry:(BiographyErrorView *)errorView;
@end

@interface BiographyErrorView : NSView

@property (nonatomic, weak, nullable) id<BiographyErrorViewDelegate> delegate;

/// Set the text above the button
- (void)setMessage:(NSString *)message;

@end

NS_ASSUME_NONNULL_END
