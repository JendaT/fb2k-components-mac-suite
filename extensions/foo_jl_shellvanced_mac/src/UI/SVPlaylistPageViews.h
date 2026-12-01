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
@property (nonatomic) NSUInteger thumbToken; // pending SVCoverMosaic thumbnail request (0: none)
@property (nonatomic) BOOL playing;
@end

// Rating column: five small stars (star.fill / star). A click on star N calls onClick(N).
@interface SVPlaylistRatingCell : NSTableCellView
@property (nonatomic) NSInteger rating;      // 0-5
@property (nonatomic) BOOL playing;
@property (nonatomic, copy, nullable) void (^onClick)(SVPlaylistRatingCell *cell, NSInteger star);
// YES for a left mouse-down over the stars. View-based tables keep mouse-downs on non-control
// subviews for row selection unless validateProposedFirstResponder: says YES; the cell and
// both track tables use this so star clicks reach the cell.
- (BOOL)isStarClick:(NSEvent *)event;
@end

// Full-width rounded hover tint; selection drawn rounded, merged across adjacent selected rows.
@interface SVPlaylistRowView : NSTableRowView
@property (nonatomic) BOOL hovered;
@end

// Table that forwards key presses (Return, Q, Delete; ⌘A / ⌘Z / ⇧⌘Z while it is first
// responder) to the page and tracks the hovered row.
@interface SVPlaylistTrackTable : NSTableView
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^hoverHandler)(NSInteger oldRow, NSInteger newRow);
@property (nonatomic, readonly) NSInteger hoveredRow;
- (void)updateHoverFromMouse;
@end

/// SimPlaylist-compatible rows payload type (NSKeyedArchiver dictionary {sourcePlaylist, indices, paths}).
extern NSPasteboardType const SVPlaylistRowsPasteboardType;

// One dragged row: the track's file URL (Finder / file drops) plus, on the first row, the rows payload.
@interface SVPlaylistDragWriter : NSObject <NSPasteboardWriting>
@property (nonatomic, copy, nullable) NSURL *fileURL;
@property (nonatomic, copy, nullable) NSData *rowsData;
@end

// Label that ignores the mouse, so drags over the empty-state text reach the table below it.
@interface SVPlaylistPassthroughLabel : NSTextField
@end

NS_ASSUME_NONNULL_END
