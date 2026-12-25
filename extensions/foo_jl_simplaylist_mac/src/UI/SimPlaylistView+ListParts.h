//
//  SimPlaylistView+ListParts.h
//  foo_simplaylist_mac
//
//  List's private methods and accessors that the style category files reuse (p6-design section 2.2): declarations only,
//  in a named category with no @implementation. Each is implemented in SimPlaylistView.mm, as it was before phase 6, by
//  the main @implementation or synthesized from its class extension, so this adds no code and changes none.
//
//  Imported by the style files only (SimPlaylistView+Rows.mm, SimPlaylistView+Grid.mm), never by SimPlaylistView.mm,
//  which already declares all of this in its class extension or defines it before use: it would see each twice. A
//  selector here that the view doesn't answer compiles, then fails at run time with an unrecognized selector;
//  Tests/SimPlaylistViewLinkTests.mm asks the class for each one.
//
//  SDK-free, as the view is: check_sdk_free compiles it through each style file.
//

#pragma once

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"

#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
struct PaintHeading;
struct PaintRow;
struct PaintState;
struct PaintWash;
JL_COMPONENT_END
namespace simplaylist { class RowPainter; }

@class PlaylistLayoutModel;
@class PlaylistSelectionModel;

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistView (ListParts)

// Drawing.
// The view as it is now.
- (simplaylist::PaintState)paintState;
// A row of the plan. painter: the draw's.
- (void)drawRow:(const simplaylist::PaintRow &)row with:(simplaylist::RowPainter &)painter;
- (void)drawWash:(const simplaylist::PaintWash &)wash cover:(nullable NSImage *)cover inRect:(NSRect)dirtyRect;
- (void)drawHeading:(const simplaylist::PaintHeading &)heading;
- (void)drawAlbumArtPlaceholderInRect:(NSRect)rect;
// The group's header text, then its duration if shown and its decoration badge, in titleAttrs' font and paragraph
// style.
- (NSAttributedString *)headerAttributedStringForGroup:(NSInteger)groupIndex titleAttrs:(NSDictionary *)titleAttrs;
// The text with what's inside () and [] in dimmedColor. Only for dimParentheses, which is when List passes a colour.
- (NSAttributedString *)attributedString:(NSString *)text
                                    font:(NSFont *)font
                               textColor:(NSColor *)textColor
                             dimmedColor:(NSColor *)dimmedColor
                          paragraphStyle:(NSParagraphStyle *)style;

// The hovered part of a text (S48), in what its column holds.
- (NSRange)hoveredRange;
// A track's texts as its row draws them, from the cache or else the data source; nil while there are none.
- (nullable NSArray<NSString *> *)columnValuesForIndex:(NSInteger)playlistIndex;

// A List cell and its text's place (S47), its playing mark included, and what the column holds; the same place alone; where
// a group's heading is, in any header style. Empty rects for no text.
- (simplaylist::TextCell)cellForIndex:(NSInteger)playlistIndex
                              column:(NSInteger)column
                                text:(NSString *_Nullable *_Nullable)value;
- (NSRect)cellTextRectForIndex:(NSInteger)playlistIndex column:(NSInteger)column text:(NSString *_Nullable *_Nullable)value;
// Where parts of that text are drawn (S48): UTF-16 ranges in what the column holds, a rect each, empty for one that isn't
// seen.
- (std::vector<NSRect>)cellPartRectsForIndex:(NSInteger)playlistIndex
                                      column:(NSInteger)column
                                      ranges:(const std::vector<NSRange> &)ranges;
- (NSRect)headingTextRectForGroup:(NSInteger)groupIndex;
// A heading's text as drawn, on one line, or under a cover in that room.
- (NSSize)headingSizeForGroup:(NSInteger)groupIndex inRoom:(NSSize)room;

// Art.
// Device pixels per point for a cover: the window's backing scale, 1 with no window.
- (CGFloat)artScale;
// What is outside the view and covers may be drawn in: marked, so that it draws when it comes back.
- (void)markOutsideView:(const simplaylist::art::ArtColumnOutside &)outside;

// Selection.
- (void)notifySelectionChanged;
- (nullable id)trackAtPlaylistIndex:(NSInteger)playlistIndex;

// State, from SimPlaylistView.mm's class extension.
@property (nonatomic, readonly) PlaylistLayoutModel *layout;
@property (nonatomic, readonly) PlaylistSelectionModel *selection;
@property (nonatomic, readonly) uint64_t layoutGeneration;
@property (nonatomic, assign) NSInteger dropTargetRow;
@property (nonatomic, assign) NSPoint dragStartInWindow;
- (void)setIsDragging:(BOOL)isDragging;
// For a short while after a drag ends, no focus ring.
@property (nonatomic, readonly) BOOL suppressFocusRing;
// What a click on a link does (TagEditRules.h's LinkClick).
@property (nonatomic, readonly) long linkClick;

@end

NS_ASSUME_NONNULL_END
