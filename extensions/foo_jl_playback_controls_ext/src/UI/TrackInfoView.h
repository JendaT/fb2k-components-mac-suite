//
//  TrackInfoView.h
//  foo_jl_playback_controls_ext
//
//  Two-row track info display with click-to-navigate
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

// One row instead of two, for the stacked layout in JL Shell's bar: the top
// row only, 13 pt semibold, truncated at the tail with the full text as its
// tooltip, no minimum width, a lighter hover fill. The bottom row isn't shown.
// -init and -initWithFrame: give the classic two rows.
- (instancetype)initSingleRow;
@property (nonatomic, assign, readonly) BOOL singleRow;

// Display text
@property (nonatomic, copy) NSString *topRowText;
@property (nonatomic, copy) NSString *bottomRowText;

// Appearance
@property (nonatomic, strong) NSFont *topRowFont;
@property (nonatomic, strong) NSFont *bottomRowFont;
@property (nonatomic, strong) NSColor *topRowColor;
@property (nonatomic, strong) NSColor *bottomRowColor;

// NO: two lines (title over time). YES: one line, title left, time right.
@property (nonatomic, assign) BOOL singleLine;

// Shows the second (time) row. Default YES.
@property (nonatomic, assign) BOOL showsBottomRow;

// Alignment of the title text. Default left.
@property (nonatomic, assign) NSTextAlignment titleAlignment;

// Height the view needs in the given line mode, with or without the time
- (CGFloat)heightForSingleLine:(BOOL)singleLine showsTime:(BOOL)showsTime;

// Font of the time in single-line mode, for time shown elsewhere
+ (NSFont *)singleLineTimeFont;

@end

NS_ASSUME_NONNULL_END
