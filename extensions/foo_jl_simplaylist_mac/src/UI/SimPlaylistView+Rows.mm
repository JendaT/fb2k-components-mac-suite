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
//  - Text: the data source's rowsTextForIndex: (title, artist, length, album, rating, last played), cached in
//    rowsTextCache; never the column values.
//  - Three Lines (rows_group_headers 2, no group headers): three lines of text on each side of every row, title, album and
//    artist on the left, and on the right the length, the rating as five stars and the last played date, each beside the
//    left line it shares a row with. The stars are clickable (-rows_mouseDown:): a click on the nth sets that rating, and on
//    the track's own rating clears it, and the pointer on one shows the rating a click would set, filled up to that star
//    (-rows_mouseMoved:). rows_show_rating hides them, and their line stays empty.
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
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistViewDrawing.h"
#import "IconGlyphs.h"
#include "../Core/ArtColumnMarks.h"
#include "../Core/ArtSize.h"
#import "../Core/DecorationStore.h"
#include "../Core/DisplayStyle.h"
#include "../Core/RowsRating.h"
#include "../Core/RowsStats.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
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

// The cover's side: the style's, taller for Three Lines.
CGFloat rowsSideOf(SimPlaylistView *view) {
    return simplaylist::rowsArtSide(view.displaySize, simplaylist::rowsThreeLines(view.rowsGroupHeaders));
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
    // Three Lines: the album and artist lines' height, the last played date's attributes, the stars (filled and hollow,
    // unselected [0] and selected [1]) and their cell: the width of one star and a point either side.
    CGFloat starHeight = 0;
    CGFloat starCell = 0;
    NSDictionary *date[2] = {nil, nil};
    NSDictionary *starFilled[2] = {nil, nil};
    NSDictionary *starHollow[2] = {nil, nil};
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

RowsText makeRowsText(NSInteger displaySize, BOOL dimParentheses, CGFloat textX, BOOL iconSlot) {
    RowsText text;
    text.textX = textX;
    text.dimParentheses = dimParentheses;
    text.iconSlot = iconSlot;
    const fb2k_ui::SizeVariant size = static_cast<fb2k_ui::SizeVariant>(displaySize);
    text.titleFont = simplaylist_ui::rowFont(size);
    NSFont *artistFont = [NSFont systemFontOfSize:text.titleFont.pointSize - 1];
    NSFont *lengthFont = simplaylist_ui::detailsMonospacedDigitFont(size);
    NSFont *starFont = [NSFont systemFontOfSize:artistFont.pointSize];  // on the album line's row: as tall as it
    text.titleHeight = lineHeight(text.titleFont);
    text.artistHeight = lineHeight(artistFont);
    text.lengthHeight = lineHeight(lengthFont);

    NSColor *selectedText = simplaylist_ui::selectedTextColor();
    text.textColor[0] = simplaylist_ui::textColor();
    text.textColor[1] = selectedText;
    NSColor *secondary[2] = {simplaylist_ui::secondaryTextColor(), [selectedText colorWithAlphaComponent:0.75]};
    if (dimParentheses) {
        text.dimmedColor[0] = simplaylist_ui::secondaryTextColor();
        text.dimmedColor[1] = [selectedText colorWithAlphaComponent:0.5];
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
        text.date[s] = @{NSFontAttributeName: artistFont, NSForegroundColorAttributeName: secondary[s],
                         NSParagraphStyleAttributeName: right};
        text.starFilled[s] = @{NSFontAttributeName: starFont, NSForegroundColorAttributeName: text.textColor[s],
                               NSParagraphStyleAttributeName: left};
        text.starHollow[s] = @{NSFontAttributeName: starFont, NSForegroundColorAttributeName: secondary[s],
                               NSParagraphStyleAttributeName: left};
    }
    text.starHeight = lineHeight(starFont);
    text.starCell = std::ceil([@"\u2605" sizeWithAttributes:text.starFilled[0]].width) + 2;
    if (iconSlot) {
        // List's gutter rule (SimPlaylistView.mm's -drawSparseTrackRow:): the system font at the row font's size, the
        // secondary text colour, or the selected text colour on a selected row.
        text.iconFont = [NSFont systemFontOfSize:text.titleFont.pointSize];
        text.iconColor[0] = simplaylist_ui::secondaryTextColor();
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

// Title over artist from text.textX, the length right-aligned 8 points in from the right, each line cut where the next
// thing starts. The title carries the playing mark, or the echo's (W17), and List's dimmed parentheses; a decoration's
// strikethrough strikes all three, as List's strikes every cell. With no artist the title is centred alone. With an icon
// slot (G1) the decoration's icon sits just left of the length's gap, and the title and artist end where the slot starts.
void drawTrackText(SimPlaylistView *view, NSArray<NSString *> *values, NSRect rect, BOOL selected, BOOL playing,
                   BOOL echo, RowDecoration *decoration, const RowsText &text) {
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
    const CGFloat width = textRight - text.textX;
    if (width <= 0) return;

    const BOOL hasArtist = artist.length > 0;
    const CGFloat block = hasArtist ? text.titleHeight + kRowsLineGap + text.artistHeight : text.titleHeight;
    const CGFloat top = NSMinY(rect) + std::round((NSHeight(rect) - block) / 2);
    const NSRect titleRect = NSMakeRect(text.textX, top, width, text.titleHeight);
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
        [artist drawInRect:NSMakeRect(text.textX, top + text.titleHeight + kRowsLineGap, width, text.artistHeight)
            withAttributes:strike ? struck(text.artist[s]) : text.artist[s]];
    }
}

// Three Lines' geometry (a row's rect and the text): the left lines' tops, which the right lines share, and the right
// column's edge. The text block is centred in the row; its lines are title, then album, then artist, kRowsLineGap apart.
struct RowsThreeLines {
    CGFloat top[3] = {0, 0, 0};
    CGFloat right = 0;      // the right column's right edge
    NSRect stars = NSZeroRect;  // the five stars' cell row, on the second line
};

RowsThreeLines rowsThreeLines(NSRect rect, const RowsText &text) {
    RowsThreeLines g;
    const CGFloat block = text.titleHeight + 2 * text.artistHeight + 2 * kRowsLineGap;
    const CGFloat y = NSMinY(rect) + std::round((NSHeight(rect) - block) / 2);
    g.top[0] = y;
    g.top[1] = y + text.titleHeight + kRowsLineGap;
    g.top[2] = g.top[1] + text.artistHeight + kRowsLineGap;
    g.right = NSMaxX(rect) - kRowsTextInset;
    const CGFloat width = text.starCell * simplaylist::kMaxRating;
    g.stars = NSMakeRect(g.right - width, g.top[1], width, text.artistHeight);
    return g;
}

// Three Lines' text: the title, album and artist from text.textX, each line cut where the right column starts, and in the
// right column the length, the stars (with rows_show_rating) and the last played date, right-aligned 8 points in from the
// right. The title carries the playing mark, or the echo's, and List's dimmed parentheses; a decoration's strikethrough
// strikes every line. With an icon slot (G1) the icon sits just left of the right column's gap, as in the other layout.
void drawThreeLineText(SimPlaylistView *view, NSArray<NSString *> *values, NSRect rect, BOOL selected, BOOL playing,
                       BOOL echo, RowDecoration *decoration, const RowsText &text, int hoverStar) {
    const int s = selected ? 1 : 0;
    NSString *title = values.count > 0 ? values[0] : @"";
    NSString *artist = values.count > 1 ? values[1] : @"";
    NSString *length = values.count > 2 ? values[2] : @"";
    NSString *album = values.count > simplaylist::kRowsTextAlbum ? values[simplaylist::kRowsTextAlbum] : @"";
    // The pointer on the nth star shows the rating a click would set, filled up to that star.
    const int rating = hoverStar > 0 ? hoverStar : simplaylist::parseRating(values.count > simplaylist::kRowsTextRating ? values[simplaylist::kRowsTextRating].UTF8String : "");
    NSString *played = values.count > simplaylist::kRowsTextLastPlayed ? values[simplaylist::kRowsTextLastPlayed] : @"";
    if (playing) {
        title = [@"▶ " stringByAppendingString:title];
    } else if (echo) {
        title = [simplaylist::drawing::echoMark() stringByAppendingString:title];
    }
    const BOOL strike = decoration.strikethrough;
    const RowsThreeLines g = rowsThreeLines(rect, text);

    // The right column: as wide as its widest line.
    NSDictionary *lengthAttrs = strike ? struck(text.length[s]) : text.length[s];
    NSDictionary *dateAttrs = strike ? struck(text.date[s]) : text.date[s];
    CGFloat columnWidth = 0;
    if (length.length > 0) columnWidth = MAX(columnWidth, std::ceil([length sizeWithAttributes:lengthAttrs].width));
    if (played.length > 0) columnWidth = MAX(columnWidth, std::ceil([played sizeWithAttributes:dateAttrs].width));
    if (view.rowsShowRating) columnWidth = MAX(columnWidth, NSWidth(g.stars));
    if (length.length > 0) {
        [length drawInRect:NSMakeRect(g.right - columnWidth, g.top[0], columnWidth, text.lengthHeight)
            withAttributes:lengthAttrs];
    }
    if (played.length > 0) {
        [played drawInRect:NSMakeRect(g.right - columnWidth, g.top[2], columnWidth, text.artistHeight)
            withAttributes:dateAttrs];
    }
    if (view.rowsShowRating) {
        // Right-aligned like the lines under it; the stars are cells of text.starCell, so a click maps to a star by x.
        const CGFloat left = g.right - NSWidth(g.stars);
        for (int star = 0; star < simplaylist::kMaxRating; star++) {
            NSDictionary *attrs = star < rating ? text.starFilled[s] : text.starHollow[s];
            [(star < rating ? @"\u2605" : @"\u2606") drawAtPoint:NSMakePoint(left + star * text.starCell + 1, g.top[1])
                                                  withAttributes:strike ? struck(attrs) : attrs];
        }
    }

    CGFloat textRight = g.right - (columnWidth > 0 ? columnWidth + kRowsLengthGap : 0);
    if (text.iconSlot) {
        const NSRect slot = rowsIconSlot(rect, textRight);
        if (NSMinX(slot) >= text.textX) drawRowIcon(decoration, slot, selected, text);
        textRight = NSMinX(slot);
    }
    const CGFloat width = textRight - text.textX;
    if (width <= 0) return;

    const NSRect titleRect = NSMakeRect(text.textX, g.top[0], width, text.titleHeight);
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
    NSDictionary *lineAttrs = strike ? struck(text.artist[s]) : text.artist[s];
    if (album.length > 0) [album drawInRect:NSMakeRect(text.textX, g.top[1], width, text.artistHeight) withAttributes:lineAttrs];
    if (artist.length > 0) [artist drawInRect:NSMakeRect(text.textX, g.top[2], width, text.artistHeight) withAttributes:lineAttrs];
}

}  // namespace

@implementation SimPlaylistView (Rows)

// Whether the stars are live: Three Lines with its stars shown, and a delegate that sets ratings. A click always tries, and
// the console says what was found when no component took the rating, so a missing menu is never a silent click.
- (BOOL)rows_ratingEditable {
    if (!simplaylist::rowsThreeLines(self.rowsGroupHeaders) || !self.rowsShowRating) return NO;
    return [self.delegate respondsToSelector:@selector(playlistView:setRating:forIndex:)];
}

// The star, 1-5, under a point in the stars' line of a track row, or 0, with that row and its playlist index.
- (int)rows_starAtPoint:(NSPoint)point row:(NSInteger *)outRow playlistIndex:(NSInteger *)outIndex {
    if (!simplaylist::rowsThreeLines(self.rowsGroupHeaders) || !self.rowsShowRating) return 0;
    const NSInteger row = [self rowAtPoint:point];
    if (row < 0) return 0;
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return 0;
    const NSRect rect = [self rectForRow:row];
    const BOOL grouped = self.layout.groupStarts.count > 0;
    const RowsText text = makeRowsText(self.displaySize, self.dimParentheses, rowsTextX(grouped, rowsSideOf(self)), NO);
    const RowsThreeLines g = rowsThreeLines(rect, text);
    // The stars' line, a little taller than the stars so a point just above or below one still lands.
    if (!NSPointInRect(point, NSInsetRect(g.stars, 0, -2))) return 0;
    const int star = simplaylist::starAtX(point.x, NSMinX(g.stars), text.starCell);
    if (star == 0) return 0;
    if (outRow) *outRow = row;
    if (outIndex) *outIndex = index;
    return star;
}

// A line for the console, through the delegate.
- (void)rows_note:(NSString *)note {
    if ([self.delegate respondsToSelector:@selector(playlistView:note:)]) [self.delegate playlistView:self note:note];
}

// A press on the stars: the delegate sets the rating the click means, and the press is spent. Anything else is List's.
// While Three Lines is on, each press says in the console what it found, so a press that does nothing says why.
- (BOOL)rows_mouseDown:(NSEvent *)event {
    const BOOL threeLines = simplaylist::rowsThreeLines(self.rowsGroupHeaders);
    if (!threeLines) return NO;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (![self rows_ratingEditable]) {
        [self rows_note:[NSString stringWithFormat:@"Click at (%.0f, %.0f): the stars aren't editable here (show stars %d, delegate sets ratings %d)",
                                                   point.x, point.y, (int)self.rowsShowRating,
                                                   (int)[self.delegate respondsToSelector:@selector(playlistView:setRating:forIndex:)]]];
        return NO;
    }
    NSInteger row = -1, index = -1;
    const int star = [self rows_starAtPoint:point row:&row playlistIndex:&index];
    if (star == 0) {
        // Where the stars are on the row under the press, to see whether it missed them.
        NSString *where = @"no row";
        const NSInteger under = [self rowAtPoint:point];
        if (under >= 0 && [self playlistIndexForRow:under] >= 0) {
            const NSRect rect = [self rectForRow:under];
            const BOOL grouped = self.layout.groupStarts.count > 0;
            const RowsText text = makeRowsText(self.displaySize, self.dimParentheses, rowsTextX(grouped, rowsSideOf(self)), NO);
            const RowsThreeLines g = rowsThreeLines(rect, text);
            where = [NSString stringWithFormat:@"row %ld, stars at x %.0f-%.0f, y %.0f-%.0f", (long)under, NSMinX(g.stars),
                                               NSMaxX(g.stars), NSMinY(g.stars), NSMaxY(g.stars)];
        }
        [self rows_note:[NSString stringWithFormat:@"Click at (%.0f, %.0f): not on a star (%@)", point.x, point.y, where]];
        return NO;
    }
    [self rows_note:[NSString stringWithFormat:@"Click at (%.0f, %.0f): star %d of track %ld", point.x, point.y, star, (long)(index + 1)]];
    [self rating_commitStar:star row:row playlistIndex:index];
    return YES;
}

// A press on star `star` of a track's rating, in Three Lines or in a List rating column: the delegate sets the rating the
// press means (the star's number, or none on the track's own rating), and the press is spent.
- (void)rating_commitStar:(int)star row:(NSInteger)row playlistIndex:(NSInteger)index {
    NSArray<NSString *> *values = rowsTextForIndex(self, index);
    const int current = simplaylist::parseRating(values.count > simplaylist::kRowsTextRating ? values[simplaylist::kRowsTextRating].UTF8String : "");
    const int next = simplaylist::ratingAfterClick(current, star);
    // The press is spent: no selection change, no drag, and no double-click from it.
    [self.selection dropPress];
    [self.delegate playlistView:self setRating:next forIndex:index];
    // The text is formatted again at the next draw, by then with the new rating where the host has stored it. The hover
    // stays, showing the star the click was on, until the pointer moves.
    [self.rowsTextCache removeObjectForKey:@(index)];
    [self setNeedsDisplayInRect:[self rectForRow:row]];
    // The component may store it a moment later than the command returns: read the rating again then.
    __weak SimPlaylistView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SimPlaylistView *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.rowsTextCache removeObjectForKey:@(index)];
        const NSInteger now = [strongSelf rowForPlaylistIndex:index];
        if (now >= 0) [strongSelf setNeedsDisplayInRect:[strongSelf rectForRow:now]];
    });
}

#pragma mark - List's rating columns

// Which of List's columns show the rating (Core/RowsRating.h's isRatingColumn): drawn as five stars of their own, which a
// hover previews and a press sets, as Three Lines' are. Worked out when the columns change.
- (void)list_updateRatingColumns {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    NSArray<ColumnDefinition *> *columns = self.columns;
    for (NSUInteger i = 0; i < columns.count; i++) {
        if (simplaylist::isRatingColumn(columns[i].name.UTF8String ?: "", columns[i].pattern.UTF8String ?: "")) [set addIndex:i];
    }
    self.ratingColumns = set;
    [self rows_updateRatingTracking];
    [self setNeedsDisplay:YES];
}

// The five stars in a rating column's cell: where they start and how wide one is, for the column's alignment.
static void listStarsGeometry(SimPlaylistView *view, NSRect colRect, ColumnAlignment alignment, CGFloat *outLeft, CGFloat *outCell) {
    NSFont *font = simplaylist_ui::detailsFont(static_cast<fb2k_ui::SizeVariant>(view.displaySize));
    const CGFloat cell = std::ceil([@"\u2605" sizeWithAttributes:@{NSFontAttributeName: font}].width) + 2;
    const int align = alignment == ColumnAlignmentCenter ? 1 : alignment == ColumnAlignmentRight ? 2 : 0;
    *outCell = cell;
    *outLeft = simplaylist::starsLeft(NSMinX(colRect), NSWidth(colRect), cell * simplaylist::kMaxRating, align);
}

// A rating column's cell: the track's rating as five stars, or the pointer's star and those before it while it is over
// them. The cell's rect is the one List draws its text in.
- (void)list_drawRatingInRect:(NSRect)colRect playlistIndex:(NSInteger)index alignment:(ColumnAlignment)alignment
                         font:(NSFont *)font selected:(BOOL)selected strikethrough:(BOOL)strike {
    NSArray<NSString *> *values = rowsTextForIndex(self, index);
    int rating = simplaylist::parseRating(values.count > simplaylist::kRowsTextRating ? values[simplaylist::kRowsTextRating].UTF8String : "");
    if (self.ratingHoverStar > 0 && index == self.ratingHoverIndex) rating = self.ratingHoverStar;
    CGFloat left = 0, cell = 0;
    listStarsGeometry(self, colRect, alignment, &left, &cell);
    NSColor *filled = selected ? simplaylist_ui::selectedTextColor() : simplaylist_ui::textColor();
    NSColor *hollow = selected ? [simplaylist_ui::selectedTextColor() colorWithAlphaComponent:0.55] : simplaylist_ui::secondaryTextColor();
    for (int star = 0; star < simplaylist::kMaxRating; star++) {
        NSMutableDictionary *attrs = [@{NSFontAttributeName: font,
                                        NSForegroundColorAttributeName: star < rating ? filled : hollow} mutableCopy];
        if (strike) attrs[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
        [(star < rating ? @"\u2605" : @"\u2606") drawAtPoint:NSMakePoint(left + star * cell + 1, NSMinY(colRect)) withAttributes:attrs];
    }
}

// The star, 1-5, under a point in a rating column of a track row, or 0, with the row and playlist index.
- (int)list_starAtPoint:(NSPoint)point row:(NSInteger *)outRow playlistIndex:(NSInteger *)outIndex {
    if (self.ratingColumns.count == 0) return 0;
    const NSInteger row = [self rowAtPoint:point];
    if (row < 0) return 0;
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return 0;
    CGFloat x = self.groupColumnWidth + self.decorationGutterWidth;
    NSArray<ColumnDefinition *> *columns = self.columns;
    for (NSUInteger i = 0; i < columns.count; i++) {
        ColumnDefinition *col = columns[i];
        if (point.x >= x && point.x < x + col.width) {
            if (![self.ratingColumns containsIndex:i]) return 0;
            CGFloat left = 0, cell = 0;
            listStarsGeometry(self, NSMakeRect(x + 4, 0, col.width - 8, 0), col.alignment, &left, &cell);
            const int star = simplaylist::starAtX(point.x, left, cell);
            if (star == 0) return 0;
            if (outRow) *outRow = row;
            if (outIndex) *outIndex = index;
            return star;
        }
        x += col.width;
    }
    return 0;
}

// A press on a rating column's stars in List: as on Three Lines' stars, the delegate sets the rating and the press is spent.
// Anything else is List's own.
- (BOOL)list_mouseDown:(NSEvent *)event {
    if (self.ratingColumns.count == 0) return NO;
    if (![self.delegate respondsToSelector:@selector(playlistView:setRating:forIndex:)]) return NO;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = -1, index = -1;
    const int star = [self list_starAtPoint:point row:&row playlistIndex:&index];
    if (star == 0) return NO;
    [self rows_note:[NSString stringWithFormat:@"Click at (%.0f, %.0f): star %d of track %ld in a rating column", point.x, point.y, star, (long)(index + 1)]];
    [self rating_commitStar:star row:row playlistIndex:index];
    return YES;
}

// The pointer over the stars: the star it is on is the rating drawn for that row, filled up to it, until it moves off.
- (void)rows_setRatingHoverStar:(int)star playlistIndex:(NSInteger)index {
    if (star == self.ratingHoverStar && (star == 0 || index == self.ratingHoverIndex)) return;
    if (self.ratingHoverStar > 0) {
        const NSInteger old = [self rowForPlaylistIndex:self.ratingHoverIndex];
        if (old >= 0) [self setNeedsDisplayInRect:[self rectForRow:old]];
    }
    self.ratingHoverStar = star;
    self.ratingHoverIndex = star > 0 ? index : -1;
    if (star > 0) {
        const NSInteger now = [self rowForPlaylistIndex:index];
        if (now >= 0) [self setNeedsDisplayInRect:[self rectForRow:now]];
    }
}

- (void)rows_mouseMoved:(NSEvent *)event {
    int star = 0;
    NSInteger index = -1;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.displayStyle == simplaylist::kDisplayStyleList) {
        if ([self.delegate respondsToSelector:@selector(playlistView:setRating:forIndex:)]) {
            star = [self list_starAtPoint:point row:NULL playlistIndex:&index];
        }
    } else if ([self rows_ratingEditable]) {
        star = [self rows_starAtPoint:point row:NULL playlistIndex:&index];
    }
    // Once, so the system log (Console.app, "SimPlaylist") says whether the pointer's moves arrive at all. The view is
    // SDK-free, so not foobar2000's console.
    static BOOL announced = NO;
    if (star > 0 && !announced) {
        announced = YES;
        NSLog(@"[SimPlaylist] The pointer is over rating star %d: hover works", star);
    }
    [self rows_setRatingHoverStar:star playlistIndex:index];
}

- (void)rows_mouseExited {
    [self rows_setRatingHoverStar:0 playlistIndex:-1];
}

// The tracking area that delivers the pointer's moves: only while the stars can be edited, so List and the rest of Rows
// take no extra events.
- (void)rows_updateRatingTracking {
    if (self.ratingTrackingArea) {
        [self removeTrackingArea:self.ratingTrackingArea];
        self.ratingTrackingArea = nil;
    }
    const BOOL threeLines = self.displayStyle == simplaylist::kDisplayStyleRows && simplaylist::rowsThreeLines(self.rowsGroupHeaders) &&
                            self.rowsShowRating;
    const BOOL listColumn = self.displayStyle == simplaylist::kDisplayStyleList && self.ratingColumns.count > 0;
    const BOOL on = threeLines || listColumn;
    if (!on) {
        [self rows_setRatingHoverStar:0 playlistIndex:-1];
        return;
    }
    // In the active app, not only in the key window: a panel in a window that isn't key yet still shows the hover. And the
    // window has to deliver mouse moves at all, which it doesn't by default.
    self.ratingTrackingArea = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:self.ratingTrackingArea];
    if (self.window && !self.window.acceptsMouseMovedEvents) self.window.acceptsMouseMovedEvents = YES;
}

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
    const CGFloat side = rowsSideOf(self);
    const CGFloat cellWidth = grouped ? rowsCellWidth(side) : 0;
    // A cover's arrival asks for the cell column alone. Its rows' backgrounds, the headers and the covers are drawn
    // again; no track text, which is all right of it.
    const BOOL onlyCell =
        grouped && NSMaxX(dirtyRect) <= simplaylist::art::artColumnRightEdge(cellWidth, side, [self artScale]);
    // The icon slot only while a provider exists (G1), so with none every row draws as before.
    const RowsText text = onlyCell ? RowsText{}
                                   : makeRowsText(self.displaySize, self.dimParentheses, rowsTextX(grouped, side),
                                                  self.decorationGutterWidth > 0);
    NSIndexSet *selected = self.selectedIndices;
    const NSInteger playingIndex = self.playingIndex;
    const NSInteger echoIndex = self.echoIndex;
    const BOOL shading = self.showNowPlayingShading;
    const BOOL decorations = self.decorationsEnabled;
    const BOOL threeLines = simplaylist::rowsThreeLines(self.rowsGroupHeaders);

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
        if (isSelected || (isPlaying && shading)) {
            [(isSelected ? simplaylist_ui::selectedBackgroundColor() : simplaylist_ui::nowPlayingBackgroundColor()) setFill];
            if (isSelected || !albumColors) {
                NSRectFill(rect);
            } else {
                // Album colors: the playing row's tint over its group's wash, which shows through.
                NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
            }
        } else if (isEcho && shading) {
            [simplaylist::drawing::echoBackgroundColor() setFill];
            if (albumColors) {
                NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
            } else {
                NSRectFill(rect);
            }
        }
        if (onlyCell) continue;
        NSArray<NSString *> *values = rowsTextForIndex(self, index);
        if (!values) continue;
        if (threeLines) {
            drawThreeLineText(self, values, rect, isSelected, isPlaying, isEcho, decoration, text,
                              index == self.ratingHoverIndex ? self.ratingHoverStar : 0);
        } else {
            drawTrackText(self, values, rect, isSelected, isPlaying, isEcho, decoration, text);
        }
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
                [cover drawInRect:artRect
                         fromRect:NSZeroRect
                        operation:NSCompositingOperationSourceOver
                         fraction:1.0
                   respectFlipped:YES
                            hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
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
    const CGFloat side = rowsSideOf(self);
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

// The light group header: the header's text, duration and badge in the secondary colour, from the covers' left edge,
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

    const fb2k_ui::SizeVariant size = static_cast<fb2k_ui::SizeVariant>(self.displaySize);
    NSFont *font = [NSFont systemFontOfSize:simplaylist_ui::albumHeaderFontSize(fb2k_ui::rowFontSize(size))
                                     weight:NSFontWeightSemibold];
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: simplaylist_ui::albumHeaderTextColor(simplaylist_ui::secondaryTextColor()),
        NSParagraphStyleAttributeName: rowsParagraphStyle(NSTextAlignmentLeft)
    };
    NSAttributedString *header = [self headerAttributedStringForGroup:groupIndex titleAttrs:attrs];
    const CGFloat height = lineHeight(font);
    [header drawInRect:NSMakeRect(left, NSMinY(rect) + std::round((NSHeight(rect) - height) / 2), width, height)];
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
    const CGFloat side = rowsSideOf(self);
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
    const CGFloat side = rowsSideOf(self);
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
    const CGFloat side = rowsSideOf(self);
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
                                       rowsTextX(grouped, rowsSideOf(self)), YES);
    const NSRect rect = [self rectForRow:row];
    NSString *length = values.count > 2 ? values[2] : @"";
    const NSRect slot = rowsIconSlot(rect, rowsTrailing(rect, length, text.length[0], text.lengthHeight).textRight);
    return NSMinX(slot) >= text.textX ? slot : NSZeroRect;
}
#endif

@end
