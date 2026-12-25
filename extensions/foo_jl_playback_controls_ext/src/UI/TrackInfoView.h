//
//  TrackInfoView.h
//  foo_jl_playback_controls_ext
//
//  Two-row track info display with click-to-navigate. To the keyboard and to
//  VoiceOver it is a button.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class TrackInfoView;

@protocol TrackInfoViewDelegate <NSObject>
@optional
- (void)trackInfoViewDidClick:(TrackInfoView *)view;
@end

@interface TrackInfoView : NSView

@property (nonatomic, weak, nullable) id<TrackInfoViewDelegate> delegate;

// One row instead of two: the top row only, 13 pt semibold, truncated at the tail, a lighter hover fill. The
// bottom row isn't shown.
// -init and -initWithFrame: give two rows.
- (instancetype)initSingleRow;
@property (nonatomic, assign, readonly) BOOL singleRow;

// NO: a click goes on up to the host, as if it were beside the text
@property (nonatomic, assign) BOOL enabled;

// As NSControl has it: the keyboard doesn't reach it
@property (nonatomic, assign) BOOL refusesFirstResponder;

// Display text
@property (nonatomic, copy) NSString *topRowText;
@property (nonatomic, copy) NSString *bottomRowText;

// Appearance
@property (nonatomic, strong) NSFont *topRowFont;
@property (nonatomic, strong) NSFont *bottomRowFont;
@property (nonatomic, strong) NSColor *topRowColor;
@property (nonatomic, strong) NSColor *bottomRowColor;

@end

NS_ASSUME_NONNULL_END
