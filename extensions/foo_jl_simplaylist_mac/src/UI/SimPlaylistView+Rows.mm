//
//  SimPlaylistView+Rows.mm
//  foo_simplaylist_mac
//
//  The Rows style (experimental; p6-design Y6 with sections 2.2, 2.3 and 2.5, D171-D174): tall rows, each with its
//  group's cover in a cell on the left, the title over the artist, and the length on the right; a one-line light group
//  header, or none.
//
//  Rows has no geometry of its own. The layout model has Rows' metrics (40/48/56 pt tracks, 25/28/32 pt light headers,
//  DisplayStyle.h) and the styled derive's rows (no subgroup or padding rows), so a row is a header or a track, and row
//  mapping, hit testing, keys, selection, the focus and drops are List's code, unchanged. With no group column (D173)
//  those run from x 0. What changes is the draw, the art plan and the column a cover's arrival redraws:
//  SimPlaylistView.mm hands those here with a one-line guard each, while displayStyle is Rows.
//
//  - Covers (D174): the group's, through albumArtForGroupAtIndex: with the group's first index, looked up once per
//    group a draw and drawn in each of its track rows. An estimated group's cell is blank and looks nothing up; an
//    ungrouped playlist has no cell, and its text starts at x 8.
//  - Text: the data source's rowsTextForIndex: (title, artist, length), cached in rowsTextCache; never the column
//    values.
//  - A cover's arrival redraws the cell column (ArtColumnMarks.h's functions, the column rowsArtSide + 2 x
//    kArtColumnGap wide), and a draw that stays inside it paints the rows' backgrounds, the headers and the covers, and
//    lays out no track text, which starts right of it.
//  - A decorator's row icon (p9s-design G1): while a provider exists (decorationGutterWidth > 0), the text band's last
//    16 points, just left of the length's gap, hold it, centred, in List's font and colour; the title and artist end
//    short of them. The cover cell, its marks and its redraw column stay put, and with no provider nothing moves.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistView+Links.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistViewDrawing.h"
#import "IconGlyphs.h"
#include "../Core/ArtColumnMarks.h"
#include "../Core/ArtSize.h"
#import "../Core/DecorationStore.h"
#include "../Core/DisplayStyle.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <cmath>

namespace {

using simplaylist::art::kArtColumnGap;

// Where track text starts and ends without a cover: 8 points in from either side.
constexpr CGFloat kRowsTextInset = 8;
// From the cell column's right edge to the track text.
constexpr CGFloat kRowsCellTextGap = 4;
// From the length's left edge to where the title and artist are cut.
constexpr CGFloat kRowsLengthGap = 12;
// Between the title's line and the artist's.
constexpr CGFloat kRowsLineGap = 1;
// A decorator's row icon (G1): taken from the text band's right end, as wide as List's gutter column.
constexpr CGFloat kRowsIconSlot = 16;

// The covers' cell: the cover with kArtColumnGap on either side. ArtColumnMarks.h's column width.
constexpr CGFloat rowsCellWidth(CGFloat side) {
    return side + 2 * kArtColumnGap;
}

// Where track text starts: right of the cell column, or kRowsTextInset in for an ungrouped playlist, which has no cell.
constexpr CGFloat rowsTextX(bool grouped, CGFloat side) {
    return grouped ? rowsCellWidth(side) + kRowsCellTextGap : kRowsTextInset;
}

// Immutable, one each for the process: the title, artist and header text cut at the end, the length right-aligned.
NSParagraphStyle *rowsParagraphStyle(NSTextAlignment alignment) {
    static NSParagraphStyle *left, *right;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        style.alignment = NSTextAlignmentLeft;
        left = [style copy];
        style.alignment = NSTextAlignmentRight;
        right = [style copy];
    });
    return alignment == NSTextAlignmentRight ? right : left;
}

NSDictionary *struck(NSDictionary *attrs) {
    NSMutableDictionary *with = [attrs mutableCopy];
    with[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    return with;
}

// What one draw's track text needs, made once a draw rather than once a row: fonts and colours for the display size,
// and each line's attributes unselected [0] and selected [1].
struct RowsText {
    CGFloat textX = 0;
    CGFloat titleHeight = 0;
    CGFloat artistHeight = 0;
    CGFloat lengthHeight = 0;
    NSFont *titleFont = nil;
    NSColor *textColor[2] = {nil, nil};
    NSColor *dimmedColor[2] = {nil, nil};  // dimParentheses only
    NSDictionary *title[2] = {nil, nil};
    NSDictionary *artist[2] = {nil, nil};
    NSDictionary *length[2] = {nil, nil};
    BOOL dimParentheses = NO;
    // A decorator's row icon (G1), only while a provider exists: List's font for it, and its colour when the decoration
    // gives none, unselected [0] and selected [1].
    BOOL iconSlot = NO;
    NSFont *iconFont = nil;
    NSColor *iconColor[2] = {nil, nil};
};

CGFloat lineHeight(NSFont *font) {
    return font.ascender - font.descender;
}

RowsText makeRowsText(NSInteger displaySize, BOOL dimParentheses, CGFloat textX, BOOL iconSlot, NSWindow *window) {
    RowsText text;
    text.textX = textX;
    text.dimParentheses = dimParentheses;
    text.iconSlot = iconSlot;
    const fb2k_ui::SizeVariant size = static_cast<fb2k_ui::SizeVariant>(displaySize);
    text.titleFont = simplaylist::drawing::titleFont(size);
    NSFont *artistFont = [NSFont systemFontOfSize:text.titleFont.pointSize - 1];
    NSFont *lengthFont = fb2k_ui::monospacedDigitFont(size);
    text.titleHeight = lineHeight(text.titleFont);
    text.artistHeight = lineHeight(artistFont);
    text.lengthHeight = lineHeight(lengthFont);

    NSColor *selectedText = simplaylist::drawing::selectionText(window);
    text.textColor[0] = fb2k_ui::textColor();
    text.textColor[1] = selectedText;
    NSColor *secondary[2] = {simplaylist::drawing::supportingText(), selectedText};
    if (dimParentheses) {
        text.dimmedColor[0] = fb2k_ui::secondaryTextColor();
        text.dimmedColor[1] = [selectedText colorWithAlphaComponent:0.78];
    }
    NSParagraphStyle *left = rowsParagraphStyle(NSTextAlignmentLeft);
    NSParagraphStyle *right = rowsParagraphStyle(NSTextAlignmentRight);
    for (int s = 0; s < 2; s++) {
        text.title[s] = @{NSFontAttributeName: text.titleFont, NSForegroundColorAttributeName: text.textColor[s],
                          NSParagraphStyleAttributeName: left};
        text.artist[s] = @{NSFontAttributeName: artistFont, NSForegroundColorAttributeName: secondary[s],
                           NSParagraphStyleAttributeName: left};
        text.length[s] = @{NSFontAttributeName: lengthFont, NSForegroundColorAttributeName: secondary[s],
                           NSParagraphStyleAttributeName: right};
    }
    if (iconSlot) {
        // List's gutter rule (SimPlaylistView.mm's -drawSparseTrackRow:): the system font at the row font's size, the
        // secondary text colour, or the selected text colour on a selected row.
        text.iconFont = [NSFont systemFontOfSize:text.titleFont.pointSize];
        text.iconColor[0] = fb2k_ui::secondaryTextColor();
        text.iconColor[1] = selectedText;
    }
    return text;
}

// Where a track row's length goes, right-aligned kRowsTextInset in from the row's right edge, and where its title and
// artist end: kRowsLengthGap short of the length, or at that inset with no length. Before any icon slot is taken.
struct RowsTrailing {
    NSRect length = NSZeroRect;
    CGFloat textRight = 0;
};

RowsTrailing rowsTrailing(NSRect rect, NSString *length, NSDictionary *lengthAttrs, CGFloat lengthHeight) {
    RowsTrailing trailing;
    const CGFloat right = NSMaxX(rect) - kRowsTextInset;
    trailing.textRight = right;
    if (length.length > 0) {
        const CGFloat width = std::ceil([length sizeWithAttributes:lengthAttrs].width);
        const CGFloat y = NSMinY(rect) + std::round((NSHeight(rect) - lengthHeight) / 2);
        trailing.length = NSMakeRect(right - width, y, width, lengthHeight);
        trailing.textRight = right - width - kRowsLengthGap;
    }
    return trailing;
}

// The icon slot (G1): the last kRowsIconSlot points of a text band that ends at textRight, the row's full height.
NSRect rowsIconSlot(NSRect rect, CGFloat textRight) {
    return NSMakeRect(textRight - kRowsIconSlot, NSMinY(rect), kRowsIconSlot, NSHeight(rect));
}

// A decoration's icon centred in its slot, in List's font and colour: the decoration's own colour, else the text's
// (RowsText's iconColor). Nothing for no decoration, no icon, or an id IconGlyphs.h doesn't know.
void drawRowIcon(RowDecoration *decoration, NSRect slot, BOOL selected, const RowsText &text) {
    if (decoration.iconId == 0) return;
    NSString *glyph = glyphForIconId(decoration.iconId);
    if (!glyph) return;
    NSColor *color = simplaylist::drawing::colorFromRGBA(decoration.iconRGBA) ?: text.iconColor[selected ? 1 : 0];
    NSDictionary *attrs = @{NSFontAttributeName: text.iconFont, NSForegroundColorAttributeName: color};
    const NSSize size = [glyph sizeWithAttributes:attrs];
    [glyph drawAtPoint:NSMakePoint(NSMinX(slot) + std::round((NSWidth(slot) - size.width) / 2),
                                   NSMinY(slot) + std::round((NSHeight(slot) - size.height) / 2))
        withAttributes:attrs];
}

// The track's title, artist and length, from the view's cache or else the data source, which may answer nil (no text
// now, asked again at the next draw).
NSArray<NSString *> *rowsTextForIndex(SimPlaylistView *view, NSInteger playlistIndex) {
    NSNumber *key = @(playlistIndex);
    NSArray<NSString *> *values = [view.rowsTextCache objectForKey:key];
    if (!values) {
        id<SimPlaylistViewDataSource> dataSource = view.dataSource;
        if (!dataSource) return nil;
        values = [dataSource playlistView:view rowsTextForIndex:playlistIndex];
        if (values) [view.rowsTextCache setObject:values forKey:key];
    }
    return values;
}

// Where the two text lines of a track row go, given where they end on the right: the title over the artist, or alone and
// centred. Empty rects with no room. The draw's, and the artist link's hit test's (K6).
struct RowsLines {
    NSRect title = NSZeroRect;
    NSRect artist = NSZeroRect;
};

RowsLines rowsLines(NSRect rect, CGFloat textRight, BOOL hasArtist, const RowsText &text) {
    RowsLines lines;
    const CGFloat width = textRight - text.textX;
    if (width <= 0) return lines;
    const CGFloat block = hasArtist ? text.titleHeight + kRowsLineGap + text.artistHeight : text.titleHeight;
    const CGFloat top = NSMinY(rect) + std::round((NSHeight(rect) - block) / 2);
    lines.title = NSMakeRect(text.textX, top, width, text.titleHeight);
    if (hasArtist) lines.artist = NSMakeRect(text.textX, top + text.titleHeight + kRowsLineGap, width, text.artistHeight);
    return lines;
}

// Title over artist from text.textX, the length right-aligned 8 points in from the right, each line cut where the next
// thing starts. The title carries the playing mark, or the echo's (W17), and List's dimmed parentheses; a decoration's
// strikethrough strikes all three, as List's strikes every cell. With no artist the title is centred alone. With an icon
// slot (G1) the decoration's icon sits just left of the length's gap, and the title and artist end where the slot starts.
// The artist is underlined as the link under the mouse (K6).
void drawTrackText(SimPlaylistView *view, NSArray<NSString *> *values, NSRect rect, BOOL selected, BOOL playing,
                   BOOL echo, BOOL artistHovered, RowDecoration *decoration, const RowsText &text) {
    const int s = selected ? 1 : 0;
    NSString *title = values.count > 0 ? values[0] : @"";
    NSString *artist = values.count > 1 ? values[1] : @"";
    NSString *length = values.count > 2 ? values[2] : @"";
    if (playing) {
        title = [@"▶ " stringByAppendingString:title];  // Play triangle, as List's first column
    } else if (echo) {
        title = [simplaylist::drawing::echoMark() stringByAppendingString:title];  // and the echo's, as List's
    }
    const BOOL strike = decoration.strikethrough;

    NSDictionary *lengthAttrs = nil;
    if (length.length > 0) lengthAttrs = strike ? struck(text.length[s]) : text.length[s];
    const RowsTrailing trailing = rowsTrailing(rect, length, lengthAttrs, text.lengthHeight);
    if (length.length > 0) [length drawInRect:trailing.length withAttributes:lengthAttrs];
    CGFloat textRight = trailing.textRight;
    if (text.iconSlot) {
        const NSRect slot = rowsIconSlot(rect, textRight);
        if (NSMinX(slot) >= text.textX) drawRowIcon(decoration, slot, selected, text);
        textRight = NSMinX(slot);
    }
    const BOOL hasArtist = artist.length > 0;
    const RowsLines lines = rowsLines(rect, textRight, hasArtist, text);
    if (NSIsEmptyRect(lines.title)) return;
    const NSRect titleRect = lines.title;
    if (text.dimParentheses) {
        NSAttributedString *dimmed = [view attributedString:title
                                                       font:text.titleFont
                                                  textColor:text.textColor[s]
                                                dimmedColor:text.dimmedColor[s]
                                             paragraphStyle:rowsParagraphStyle(NSTextAlignmentLeft)];
        if (strike) {
            NSMutableAttributedString *withStrike = [dimmed mutableCopy];
            [withStrike addAttribute:NSStrikethroughStyleAttributeName
                               value:@(NSUnderlineStyleSingle)
                               range:NSMakeRange(0, withStrike.length)];
            dimmed = withStrike;
        }
        [dimmed drawInRect:titleRect];
    } else {
        [title drawInRect:titleRect withAttributes:strike ? struck(text.title[s]) : text.title[s]];
    }
    if (hasArtist) {
        NSDictionary *attrs = strike ? struck(text.artist[s]) : text.artist[s];
        if (artistHovered) attrs = simplaylist::drawing::underlined(attrs);
        [artist drawInRect:lines.artist withAttributes:attrs];
    }
}

}  // namespace

@implementation SimPlaylistView (Rows)

- (void)rows_drawModelInRect:(NSRect)dirtyRect {
    // The rows the rect meets, as List takes them: AppKit's dirty rect is only the strip a scroll exposes.
    NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, NSMinY(dirtyRect))];
    NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, NSMaxY(dirtyRect))];
    const NSInteger totalRows = [self rowCount];
    if (firstRow < 0) firstRow = 0;
    if (lastRow < 0 || lastRow >= totalRows) lastRow = totalRows - 1;

    // Decorations prepared as List prepares them: the rows in the rect and 32 each way.
    if (self.decorationsEnabled) {
        const NSInteger overscan = 32;
        const NSInteger prepFirst = MAX((NSInteger)0, firstRow - overscan);
        const NSInteger prepLast = MIN(totalRows - 1, lastRow + overscan);
        [self.dataSource playlistView:self
            prepareDecorationsForRowRange:NSMakeRange(prepFirst, prepLast - prepFirst + 1)];
    }

    PlaylistLayoutModel *layout = self.layout;
    const BOOL grouped = layout.groupStarts.count > 0;
    const CGFloat side = simplaylist::rowsArtSide(self.displaySize);
    const CGFloat cellWidth = grouped ? rowsCellWidth(side) : 0;
    // A cover's arrival asks for the cell column alone. Its rows' backgrounds, the headers and the covers are drawn
    // again; no track text, which is all right of it.
    const BOOL onlyCell =
        grouped && NSMaxX(dirtyRect) <= simplaylist::art::artColumnRightEdge(cellWidth, side, [self artScale]);
    // The icon slot only while a provider exists (G1), so with none every row draws as before.
    const RowsText text = onlyCell ? RowsText{}
                                   : makeRowsText(self.displaySize, self.dimParentheses, rowsTextX(grouped, side),
                                                  self.decorationGutterWidth > 0, self.window);
    NSIndexSet *selected = self.selectedIndices;
    const NSInteger playingIndex = self.playingIndex;
    const NSInteger echoIndex = self.echoIndex;
    NSIndexSet *findMatches = self.findMatches;
    const NSInteger findCurrent = self.findCurrentIndex;
    const BOOL shading = self.showNowPlayingShading;
    const BOOL decorations = self.decorationsEnabled;

    // Album colors (experimental), under the rows: each group's wash across the full width, from its light header's top,
    // or its first track's without headers, to its last track's bottom. Its covers are looked up here, once a group, and
    // the covers pass draws those. With album colors off, nothing here.
    const BOOL albumColors = self.albumColors;
    simplaylist::GroupCovers covers;
    if (albumColors && grouped) [self rows_drawWashesFromRow:firstRow toRow:lastRow inRect:dirtyRect covers:&covers];

    // Each row across the full width: no group column.
    for (NSInteger row = firstRow; row <= lastRow; row++) {
        const NSRect rect = [self rectForRow:row];
        if ([self isRowGroupHeader:row]) {
            [self rows_drawHeaderForGroup:[self groupIndexForRow:row] inRect:rect];
            continue;
        }
        const NSInteger index = [self playlistIndexForRow:row];
        if (index < 0) continue;  // Rows has no subgroup or padding rows, so nothing else is drawn

        const BOOL isSelected = [selected containsIndex:index];
        const BOOL isPlaying = index == playingIndex;
        // The echo (W17, D225): as List's, never at -1, and the playing row wins on the same row.
        const BOOL isEcho = !isPlaying && index == echoIndex;
        // A decoration's tint goes under the selection and the playing row's, as in List.
        RowDecoration *decoration = nil;
        if (decorations) {
            decoration = [self.dataSource playlistView:self rowDecorationForIndex:index];
            NSColor *tint = simplaylist::drawing::colorFromRGBA(decoration.tintRGBA);
            if (tint) {
                [tint setFill];
                NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
            }
        }
        // Without headers a short rule separates albums while preserving the thumbnail rhythm.
        if (!onlyCell && grouped && layout.headerDisplayStyle == 3 && !isSelected && NSWidth(rect) > text.textX + 8) {
            const NSInteger group = [self groupIndexForRow:row];
            if (group > 0 && [layout isGroupDetected:group] && [layout.groupStarts[group] integerValue] == index) {
                [fb2k_ui::separatorColor() setFill];
                NSRectFillUsingOperation(NSMakeRect(text.textX, NSMinY(rect), NSWidth(rect) - text.textX - 8,
                                                     1 / MAX([self artScale], 1.0)), NSCompositingOperationSourceOver);
            }
        }
        // Find's mark (H4), under the selection's and the playing row's fills, as in List.
        const BOOL isFindMatch = findMatches && [findMatches containsIndex:index];
        if (isFindMatch) simplaylist::drawing::fillFindMatch(rect, index == findCurrent);
        if (isSelected || (shading && (isPlaying || isEcho))) {
            [self drawTrackBackground:rect row:row index:index selected:isSelected echo:isEcho];
        }
        if (onlyCell) continue;
        NSArray<NSString *> *values = rowsTextForIndex(self, index);
        const BOOL artistHovered = [self links_hoveredPlaceAtIndex:index] == BrowserLinks::kArtistLinePlace;
        if (values) drawTrackText(self, values, rect, isSelected, isPlaying, isEcho, artistHovered, decoration, text);
        if (isFindMatch && index == findCurrent) simplaylist::drawing::outlineFindCurrent(rect);
    }

    // The covers, over the rows' backgrounds: each track row of a detected group shows its group's, looked up once.
    if (grouped) {
        SPL_BEGIN(draw_art);
        NSInteger lookedUp = -1;
        NSImage *cover = nil;
        for (NSInteger row = firstRow; row <= lastRow; row++) {
            if ([self playlistIndexForRow:row] < 0) continue;
            const NSInteger group = [self groupIndexForRow:row];
            // An estimated group's first track is whichever comes at that number: a blank cell, and nothing looked up.
            if (![layout isGroupDetected:group]) continue;
            if (group != lookedUp) {
                lookedUp = group;
                if (albumColors && covers.holds(group)) {
                    cover = covers.at(group);
                } else {
                    cover = [self.dataSource playlistView:self
                                  albumArtForGroupAtIndex:[layout.groupStarts[(NSUInteger)group] integerValue]];
                }
                SPL_NOTE_ART(cover);
            }
            const NSRect rect = [self rectForRow:row];
            const NSRect artRect =
                [self artRectAtX:kArtColumnGap y:NSMinY(rect) + (NSHeight(rect) - side) / 2 points:side];
            SPL_NOTE_ART_RECT(self, group, artRect, cover);
            if (cover) {
                simplaylist::drawing::drawCover(cover, artRect, [self artScale], false);
            } else {
                [self drawAlbumArtPlaceholderInRect:artRect];
            }
        }
        SPL_END(draw_art);
    }

    // The focus ring on the focused track's row, full width, as List draws it: not while dragging or over a drop.
    const NSInteger focus = self.focusIndex;
    if (!self.isDragging && self.dropTargetRow < 0 && !self.suppressFocusRing && self.window.firstResponder == self &&
        focus >= 0 && focus < self.itemCount) {
        const NSInteger focusRow = [self rowForPlaylistIndex:focus];
        if (focusRow >= 0 && focusRow >= firstRow && focusRow <= lastRow && [self playlistIndexForRow:focusRow] == focus) {
            [self drawFocusRingForRect:[self rectForRow:focusRow]];
        }
    }

    // List's drop indicator, from x 0 with no group column.
    if (self.dropTargetRow >= 0) {
        [self drawDropIndicatorAtRow:self.dropTargetRow];
    }
}

// Album colors' pass (experimental): each group the rows meet, its cover looked up once into covers, which the covers pass
// draws, and its band washed, from the group's first row (its light header, or its first track without headers) to its
// last track's bottom, across the full width, glowing around the cover's cell in its first track row. Rows has no padding
// rows.
- (void)rows_drawWashesFromRow:(NSInteger)firstRow
                         toRow:(NSInteger)lastRow
                        inRect:(NSRect)dirtyRect
                        covers:(simplaylist::GroupCovers *)covers {
    PlaylistLayoutModel *layout = self.layout;
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    const NSInteger firstGroup = [self groupIndexForRow:firstRow];
    const NSInteger lastGroup = MIN([self groupIndexForRow:lastRow], (NSInteger)layout.groupStarts.count - 1);
    if (firstGroup < 0 || lastGroup < firstGroup) return;
    covers->first = firstGroup;
    covers->images.assign((size_t)(lastGroup - firstGroup + 1), nil);
    const BOOL dark = [self drawsDarkAppearance];
    const CGFloat width = NSWidth(self.bounds);
    const CGFloat side = simplaylist::rowsArtSide(self.displaySize);
    for (NSInteger g = firstGroup; g <= lastGroup; g++) {
        // An estimated group's first track is whichever comes at that number: nothing looked up, as in the covers pass.
        if (![layout isGroupDetected:g] || !dataSource) continue;
        NSImage *cover = [dataSource playlistView:self
                          albumArtForGroupAtIndex:[layout.groupStarts[(NSUInteger)g] integerValue]];
        covers->images[(size_t)(g - firstGroup)] = cover;
        const CGFloat top = [self yOffsetForRow:[self rowForGroupHeader:g]];
        const NSRect band = NSMakeRect(0, top, width, [layout pixelHeightForGroup:g]);
        // The cell in the group's first track row, where the covers pass draws it.
        const NSInteger firstTrackRow = [self rowForPlaylistIndex:[layout.groupStarts[(NSUInteger)g] integerValue]];
        NSRect cell = NSZeroRect;
        if (firstTrackRow >= 0) {
            const NSRect rect = [self rectForRow:firstTrackRow];
            cell = [self artRectAtX:kArtColumnGap y:NSMinY(rect) + (NSHeight(rect) - side) / 2 points:side];
        }
        [self fillWashOfCover:cover band:band coverRect:cell dirtyRect:dirtyRect dark:dark];
    }
}

// The light group header: the album name, quieter duration and badge, from the covers' left edge,
// with a 1 px rule along its top (none at the document's top). An estimated group's is a blank band, as in List.
- (void)rows_drawHeaderForGroup:(NSInteger)groupIndex inRect:(NSRect)rect {
    if (groupIndex < 0 || groupIndex >= (NSInteger)self.groupHeaders.count) return;
    if (![self.layout isGroupDetected:groupIndex]) return;

    const CGFloat left = kArtColumnGap;
    const CGFloat width = NSWidth(rect) - 2 * kArtColumnGap;
    if (NSMinY(rect) > 0) {
        [fb2k_ui::separatorColor() setFill];
        NSRectFillUsingOperation(NSMakeRect(left, NSMinY(rect), width, 1.0 / [self artScale]),
                                 NSCompositingOperationSourceOver);
    }

    [[self rows_headingForGroup:groupIndex] drawInRect:[self rows_headingLineInRect:rect]];
}

// The heading's text, and its line in the header's row: what the draw and the link's hit test (K6) share.
- (NSAttributedString *)rows_headingForGroup:(NSInteger)groupIndex {
    NSDictionary *attrs = @{
        NSFontAttributeName: simplaylist::drawing::albumFont(self.displaySize),
        NSForegroundColorAttributeName: fb2k_ui::textColor(),
        NSParagraphStyleAttributeName: rowsParagraphStyle(NSTextAlignmentLeft)
    };
    return [self headerAttributedStringForGroup:groupIndex titleAttrs:attrs];
}

- (NSRect)rows_headingLineInRect:(NSRect)rect {
    const CGFloat height = lineHeight(simplaylist::drawing::albumFont(self.displaySize));
    return NSMakeRect(kArtColumnGap, NSMinY(rect) + std::round((NSHeight(rect) - height) / 2),
                      NSWidth(rect) - 2 * kArtColumnGap, height);
}

- (NSRect)rows_headingTextRectForGroup:(NSInteger)groupIndex {
    if (groupIndex < 0 || groupIndex >= (NSInteger)self.groupHeaders.count) return NSZeroRect;
    const NSInteger row = [self rowForGroupHeader:groupIndex];
    if (![self.layout isGroupDetected:groupIndex] || ![self isRowGroupHeader:row]) return NSZeroRect;
    return simplaylist::drawing::textRectInCell([self rows_headingForGroup:groupIndex].size,
                                                [self rows_headingLineInRect:[self rectForRow:row]], NSTextAlignmentLeft);
}

- (NSRect)rows_artistTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)artist {
    const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    NSArray<NSString *> *values = row >= 0 ? rowsTextForIndex(self, playlistIndex) : nil;
    NSString *line = values.count > 1 ? values[1] : @"";
    if (artist) *artist = line;
    if (line.length == 0) return NSZeroRect;
    const RowsText text = makeRowsText(self.displaySize, NO,
                                       rowsTextX(self.layout.groupStarts.count > 0, simplaylist::rowsArtSide(self.displaySize)),
                                       self.decorationGutterWidth > 0, self.window);
    const NSRect rect = [self rectForRow:row];
    CGFloat right = rowsTrailing(rect, values.count > 2 ? values[2] : @"", text.length[0], text.lengthHeight).textRight;
    if (text.iconSlot) right = NSMinX(rowsIconSlot(rect, right));
    const NSRect cell = rowsLines(rect, right, YES, text).artist;
    if (NSIsEmptyRect(cell)) return NSZeroRect;
    return simplaylist::drawing::textRectInCell([line sizeWithAttributes:text.artist[0]], cell, NSTextAlignmentLeft);
}

// List's plan, without its group-column gate: the detected groups in view, and in view and a screen each way.
- (void)rows_prepareArtForDraw {
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    if (!dataSource) return;
    PlaylistLayoutModel *layout = self.layout;
    NSRange groups = NSMakeRange(0, 0);
    NSRange visibleGroups = NSMakeRange(0, 0);
    if (layout.groupStarts.count > 0 && [self rowCount] > 0) {
        const NSRect visible = [self visibleRect];
        if (NSIsEmptyRect(visible)) return;
        const CGFloat screen = NSHeight(visible);
        visibleGroups = [layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)]];
        groups = [layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) - screen
                                                                     toY:NSMaxY(visible) + screen]];
    }
    [dataSource playlistView:self
        prepareArtForGroupRange:groups
              visibleGroupRange:visibleGroups
               layoutGeneration:self.layoutGeneration];
}

- (NSRect)rows_artColumnRectInView {
    if (self.layout.groupStarts.count == 0) return NSZeroRect;
    // Album colors: a cover brings its group's wash across the full width.
    if (self.albumColors) return [self albumColorsRedrawRect];
    const CGFloat side = simplaylist::rowsArtSide(self.displaySize);
    const NSRect visible = [self visibleRect];
    const simplaylist::art::ArtMarkRect column =
        simplaylist::art::artColumnInView(rowsCellWidth(side), side, [self artScale], NSMinX(visible), NSMinY(visible),
                                          NSWidth(visible), NSHeight(visible));
    return NSMakeRect(column.x, column.y, column.width, column.height);
}

- (void)rows_markArtColumnOutsideView {
    if (self.layout.groupStarts.count == 0) return;
    if (self.albumColors) {
        [self albumColorsMarkOutsideView];
        return;
    }
    SPL_BEGIN(art_mark);
    const CGFloat side = simplaylist::rowsArtSide(self.displaySize);
    const NSRect visible = [self visibleRect];
    const simplaylist::art::ArtColumnOutside outside =
        simplaylist::art::artColumnOutsideView(rowsCellWidth(side), side, [self artScale], NSHeight(self.bounds),
                                               NSMinX(visible), NSMinY(visible), NSWidth(visible), NSHeight(visible));
    for (int i = 0; i < outside.count; i++) {
        const simplaylist::art::ArtMarkRect &rect = outside.rects[i];
        [self setNeedsDisplayInRect:NSMakeRect(rect.x, rect.y, rect.width, rect.height)];
    }
    SPL_END(art_mark, outside.count);
}

#if SIMPLAYLIST_PROBE
// A track row's cover cell, where the draw puts it.
static NSRect probeCellInRow(SimPlaylistView *view, NSInteger row, CGFloat side) {
    const NSRect rect = [view rectForRow:row];
    return [view artRectAtX:kArtColumnGap y:NSMinY(rect) + (NSHeight(rect) - side) / 2 points:side];
}

// Each detected group with rows in view, and its cover's cell in the first of its track rows whose cell reaches below the
// view's top, where the draw puts it (simplaylist::rowsFirstCellRowInView): a light header above that row, the group's
// rows above the view, or the 4 points under the cell of the row that holds the view's top, have no cell in view. With
// only its header in view, the cell is in the row below, out of view, and whoever asks leaves it out, as List's art rect
// beside a header at the bottom of the view is; so is the cell of a group whose last track row holds the view's top
// under its cell.
- (void)rows_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    PlaylistLayoutModel *layout = self.layout;
    if (layout.groupStarts.count == 0 || [self rowCount] == 0) return;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return;
    const CGFloat side = simplaylist::rowsArtSide(self.displaySize);
    const NSInteger topRow = MAX([self rowAtPoint:NSMakePoint(0, NSMinY(visible))], (NSInteger)0);
    const CGFloat topCellBottom = NSMaxY(probeCellInRow(self, topRow, side));
    const NSInteger nextRow = topRow + 1;
    const NSInteger nextRowGroup =
        nextRow < [self rowCount] && [self playlistIndexForRow:nextRow] >= 0 ? [self groupIndexForRow:nextRow] : -1;
    const NSRange groups = [layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)]];
    for (NSUInteger g = groups.location; g < NSMaxRange(groups) && g < layout.groupStarts.count; g++) {
        const NSInteger startRow = [self rowForPlaylistIndex:[layout.groupStarts[g] integerValue]];
        if (startRow < 0) continue;
        const NSInteger row = simplaylist::rowsFirstCellRowInView(startRow, topRow, topCellBottom, NSMinY(visible),
                                                                  nextRowGroup == (NSInteger)g);
        visit((NSInteger)g, probeCellInRow(self, row, side));
    }
}

// The cell's x, as the draw noted it, across the full height of the row it was drawn in.
- (NSRect)rows_probeShownRectOfDrawnArt:(NSRect)rect {
    const NSInteger row = [self rowAtPoint:NSMakePoint(0, NSMidY(rect))];
    if (row < 0) return rect;
    const NSRect band = [self rectForRow:row];
    return NSMakeRect(NSMinX(rect), NSMinY(band), NSWidth(rect), NSHeight(band));
}

// The slot as drawTrackText takes it, from the same helpers: the length's width doesn't change with the selection or a
// strikethrough, so the unselected attributes give it.
- (NSRect)rows_spl_probeIconSlotForRow:(NSInteger)row {
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0 || self.decorationGutterWidth <= 0) return NSZeroRect;
    NSArray<NSString *> *values = [self.rowsTextCache objectForKey:@(index)];
    if (!values) return NSZeroRect;
    const BOOL grouped = self.layout.groupStarts.count > 0;
    const RowsText text = makeRowsText(self.displaySize, self.dimParentheses,
                                       rowsTextX(grouped, simplaylist::rowsArtSide(self.displaySize)), YES, self.window);
    const NSRect rect = [self rectForRow:row];
    NSString *length = values.count > 2 ? values[2] : @"";
    const NSRect slot = rowsIconSlot(rect, rowsTrailing(rect, length, text.length[0], text.lengthHeight).textRight);
    return NSMinX(slot) >= text.textX ? slot : NSZeroRect;
}
#endif

@end
