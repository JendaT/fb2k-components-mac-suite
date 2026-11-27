//
//  SVPlaylistPageViews.h
//  foo_jl_shellvanced_mac
//
//  Small views used by SVPlaylistPageViewController: cover square, header
//  buttons, track-list cells, row view and the track table. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

static const CGFloat kSVPlaylistThumbSize = 40.0;

/// SF Symbol at a point size / weight (nil if the symbol is missing).
NSImage * _Nullable SVPlaylistSymbol(NSString *name, CGFloat points, NSFontWeight weight, NSString * _Nullable desc);

// Rounded square with a placeholder symbol behind the image (header mosaic, row thumbnails).
@interface SVPlaylistCoverView : NSView
@property (nonatomic, strong, nullable) NSImage *image;
- (instancetype)initWithCornerRadius:(CGFloat)radius symbolSize:(CGFloat)symbolSize shadow:(BOOL)shadow;
@end

// Round accent Play button: white play glyph on a controlAccentColor circle.
@interface SVPlaylistPlayButton : NSButton
@end

// Borderless SF Symbol button: secondary tint, primary on hover.
@interface SVPlaylistIconButton : NSButton
+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label target:(id)target action:(SEL)action;
@end

// "#" column: index, ▶ while the row is hovered, speaker for the playing row.
@interface SVPlaylistIndexCell : NSTableCellView
@property (nonatomic, readonly) NSButton *playButton;
@property (nonatomic) BOOL rowHovered;
@property (nonatomic) BOOL playing;
@end

// "Title" column: 40 pt rounded thumbnail, title over artist.
@interface SVPlaylistTrackCell : NSTableCellView
@property (nonatomic, readonly) SVPlaylistCoverView *thumb;
@property (nonatomic, readonly) NSTextField *artistField;
@property (nonatomic) uintptr_t handleKey;   // guards async thumbnails against cell reuse
@property (nonatomic) BOOL playing;
@end

// Full-width rounded hover tint; selection drawn rounded, merged across adjacent selected rows.
@interface SVPlaylistRowView : NSTableRowView
@property (nonatomic) BOOL hovered;
@end

// Table that forwards plain key presses (Return, Q) to the page and tracks the hovered row.
@interface SVPlaylistTrackTable : NSTableView
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^hoverHandler)(NSInteger oldRow, NSInteger newRow);
@property (nonatomic, readonly) NSInteger hoveredRow;
- (void)updateHoverFromMouse;
@end

NS_ASSUME_NONNULL_END
