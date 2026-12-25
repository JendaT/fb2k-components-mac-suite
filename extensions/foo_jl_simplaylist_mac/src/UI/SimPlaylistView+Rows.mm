//
//  SimPlaylistView+Rows.mm
//  foo_simplaylist_mac
//
//  The Rows style (p6-design Y6 with sections 2.2, 2.3 and 2.5, D171-D174). core/simplaylist/RowsViewModel.h says what is
//  drawn where, what a point is on, and which covers are wanted; here it is drawn, over List's rows, hit testing, keys,
//  selection, focus and drops. SimPlaylistView.mm hands the draw, the art plan and the column a cover's arrival redraws here
//  with a one-line guard each, while displayStyle is Rows.
//
//  - Covers (D174): the group's, through albumArtForGroupAtIndex: with the group's first index, looked up once per group a
//    draw.
//  - Text: the data source's rowsTextForIndex: (title, artist, a string for each of rowsColumns), cached in rowsTextCache;
//    never the column values.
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
#import "../Core/ColumnDefinition.h"
#import "../Core/DecorationStore.h"
#import "../Core/GroupLists.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#include "simplaylist/RowsViewModel.h"
#include "../Core/CoreNames.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <optional>
#include <vector>

namespace {

namespace drawing = simplaylist::drawing;
using simplaylist::RowMark;
using simplaylist::RowsFace;
using simplaylist::RowsTrack;
using simplaylist::RowsTracks;
using simplaylist::RowsViewModel;

// Immutable, one each for the process, all cut at the end.
NSParagraphStyle *rowsParagraphStyle(jl::Align align) {
    static NSParagraphStyle *left, *center, *right;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        style.alignment = NSTextAlignmentLeft;
        left = [style copy];
        style.alignment = NSTextAlignmentCenter;
        center = [style copy];
        style.alignment = NSTextAlignmentRight;
        right = [style copy];
    });
    return align == jl::Align::Centre ? center : align == jl::Align::Right ? right : left;
}

NSDictionary *struck(NSDictionary *attrs) {
    NSMutableDictionary *with = [attrs mutableCopy];
    with[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    return with;
}

CGFloat lineHeight(NSFont *font) {
    return simplaylist::cellTextHeight({.ascent = font.ascender, .descent = -font.descender});
}

// What one draw's track text needs, made once a draw rather than once a row: where it goes, and each line's attributes
// unselected [0] and selected [1].
struct RowsText {
    std::optional<RowsTracks> tracks;
    NSInteger displaySize = 0;
    NSDictionary *title[2] = {nil, nil};
    NSDictionary *artist[2] = {nil, nil};
    struct Column {
        NSDictionary *attrs[2] = {nil, nil};
        jl::Align align = jl::Align::Left;
    };
    std::vector<Column> columns;
    BOOL dimParentheses = NO;
    NSColor *dimmedColor[2] = {nil, nil};  // dimParentheses only
};

RowsText makeRowsText(SimPlaylistView *view) {
    RowsText text;
    NSWindow *window = view.window;
    text.displaySize = view.displaySize;
    NSFont *fonts[3];  // by RowsFace
    for (const RowsFace face : {RowsFace::Title, RowsFace::Artist, RowsFace::Digits}) {
        fonts[(size_t)face] = jl::font(simplaylist::rowsFont(face, text.displaySize));
    }
    const auto attrs = [&](RowsFace face, const simplaylist::Ink &ink, jl::Align align) {
        return @{NSFontAttributeName: fonts[(size_t)face], NSForegroundColorAttributeName: drawing::inkColor(ink, window),
                 NSParagraphStyleAttributeName: rowsParagraphStyle(align)};
    };
    const RowsViewModel model = [view rows_model];
    text.tracks.emplace(model.textLeft(), NSWidth(view.bounds), view.decorationGutterWidth > 0, coreColumns([view rows_shownColumns]),
                        view.queueDisplayStyle,
                        simplaylist::RowsLineHeights{lineHeight(fonts[(size_t)RowsFace::Title]),
                                                     lineHeight(fonts[(size_t)RowsFace::Artist]),
                                                     lineHeight(fonts[(size_t)RowsFace::Digits])});
    text.columns.resize(text.tracks->columns().size());
    text.dimParentheses = view.dimParentheses;
    for (const bool selected : {false, true}) {
        text.title[selected] = attrs(RowsFace::Title, simplaylist::rowsInk(RowsFace::Title, selected), jl::Align::Left);
        text.artist[selected] = attrs(RowsFace::Artist, simplaylist::rowsInk(RowsFace::Artist, selected), jl::Align::Left);
        if (text.dimParentheses) text.dimmedColor[selected] = drawing::inkColor(simplaylist::dimmedInk(selected), window);
        for (size_t i = 0; i < text.columns.size(); i++) {
            const simplaylist::RowsColumn &column = text.tracks->columns()[i];
            const simplaylist::Ink ink = column.accent && !selected
                                             ? simplaylist::cellInk(simplaylist::CellTone::Accent, false)
                                             : simplaylist::rowsInk(column.face, selected);
            text.columns[i].align = column.align;
            text.columns[i].attrs[selected] = attrs(column.face, ink, column.align);
        }
    }
    return text;
}

// A track's text for one shown column: empty where the data source gave none.
NSString *rowsColumnValue(NSArray<NSString *> *values, size_t column) {
    return 2 + column < values.count ? values[2 + column] : @"";
}

NSString *rowsArtist(NSArray<NSString *> *values) {
    return values.count > 1 ? values[1] : @"";
}

// The width of the length's text where the band goes by it. Neither the selection nor a strikethrough changes that.
CGFloat durationWidth(const RowsText &text, NSArray<NSString *> *values) {
    if (!text.tracks->sizedToText()) return 0;
    NSString *length = rowsColumnValue(values, 0);
    return length.length > 0 ? [length sizeWithAttributes:text.columns[0].attrs[0]].width : 0;
}

RowsTrack rowsTrack(const RowsText &text, NSRect rect, NSArray<NSString *> *values) {
    return text.tracks->place(jl::rect(rect), rowsArtist(values).length > 0, durationWidth(text, values));
}

NSString *marked(RowMark mark, NSString *title) {
    return mark == RowMark::None ? title : [jl::ns(simplaylist::markText(mark)) stringByAppendingString:title];
}

// A decoration's icon in its slot. Nothing for no decoration, no icon, or an id IconGlyphs.h doesn't know.
void drawRowIcon(RowDecoration *decoration, const jl::Rect &slot, BOOL selected, const RowsText &text, NSWindow *window) {
    if (decoration.iconId == 0) return;
    NSString *glyph = glyphForIconId(decoration.iconId);
    if (!glyph) return;
    NSDictionary *attrs = @{
        NSFontAttributeName: jl::font(simplaylist::rowsIconFont(text.displaySize)),
        NSForegroundColorAttributeName: drawing::inkColor(simplaylist::iconInk(decoration.iconRGBA, selected), window)
    };
    const NSSize size = [glyph sizeWithAttributes:attrs];
    [glyph drawAtPoint:jl::cg(simplaylist::iconPoint(size.width, size.height, slot)) withAttributes:attrs];
}

// The track's title, artist and column texts, from the view's cache or else the data source, which may answer nil (no text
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

// The artist or a column is underlined as the link under the mouse (K6), by its place, or the part of the column's text that
// is (S48). A decoration's strikethrough strikes every text of the row.
void drawTrackText(SimPlaylistView *view, NSArray<NSString *> *values, NSRect rect, BOOL selected, RowMark mark,
                   int hoveredPlace, NSRange hoveredPart, RowDecoration *decoration, const RowsText &text) {
    const int s = selected ? 1 : 0;
    const BOOL strike = decoration.strikethrough;
    const RowsTrack track = rowsTrack(text, rect, values);
    for (const RowsTrack::Cell &cell : track.columns) {
        NSString *value = rowsColumnValue(values, cell.column);
        if (value.length == 0) continue;
        NSDictionary *attrs = text.columns[cell.column].attrs[s];
        if (strike) attrs = struck(attrs);
        if (hoveredPlace == (int)cell.column && hoveredPart.location != NSNotFound) {
            NSAttributedString *whole = [[NSAttributedString alloc] initWithString:value attributes:attrs];
            [drawing::underlined(whole, hoveredPart) drawInRect:jl::cg(cell.line)];
            continue;
        }
        if (hoveredPlace == (int)cell.column) attrs = drawing::underlined(attrs);
        [value drawInRect:jl::cg(cell.line) withAttributes:attrs];
    }
    if (track.icon) drawRowIcon(decoration, *track.icon, selected, text, view.window);
    if (track.title.empty()) return;
    NSString *title = marked(mark, values.count > 0 ? values[0] : @"");
    if (text.dimParentheses) {
        NSAttributedString *dimmed = [view attributedString:title
                                                       font:text.title[s][NSFontAttributeName]
                                                  textColor:text.title[s][NSForegroundColorAttributeName]
                                                dimmedColor:text.dimmedColor[s]
                                             paragraphStyle:rowsParagraphStyle(jl::Align::Left)];
        if (strike) {
            NSMutableAttributedString *withStrike = [dimmed mutableCopy];
            [withStrike addAttribute:NSStrikethroughStyleAttributeName
                               value:@(NSUnderlineStyleSingle)
                               range:NSMakeRange(0, withStrike.length)];
            dimmed = withStrike;
        }
        [dimmed drawInRect:jl::cg(track.title)];
    } else {
        [title drawInRect:jl::cg(track.title) withAttributes:strike ? struck(text.title[s]) : text.title[s]];
    }
    if (!track.artist.empty()) {
        NSDictionary *attrs = strike ? struck(text.artist[s]) : text.artist[s];
        if (hoveredPlace == BrowserLinks::kArtistLinePlace) attrs = drawing::underlined(attrs);
        [rowsArtist(values) drawInRect:jl::cg(track.artist) withAttributes:attrs];
    }
}

}  // namespace

@implementation SimPlaylistView (Rows)

- (RowsViewModel)rows_model {
    return RowsViewModel(self.layout.model, {.displaySize = self.displaySize,
                                             .view = jl::size(self.bounds.size),
                                             .scale = [self artScale],
                                             .albumColors = static_cast<bool>(self.albumColors)});
}

- (void)rows_drawModelInRect:(NSRect)dirtyRect {
    const RowsViewModel model = [self rows_model];
    const simplaylist::RowSpan rows = model.list().rowsIn(NSMinY(dirtyRect), NSMaxY(dirtyRect));
    if (self.decorationsEnabled) {
        const simplaylist::RowSpan ahead = model.list().withOverscan(rows);
        [self.dataSource playlistView:self
            prepareDecorationsForRowRange:NSMakeRange((NSUInteger)ahead.first, (NSUInteger)(ahead.last - ahead.first + 1))];
    }

    PlaylistLayoutModel *layout = self.layout;
    const BOOL onlyCovers = model.onlyCovers(jl::rect(dirtyRect));
    const RowsText text = onlyCovers ? RowsText{} : makeRowsText(self);
    NSIndexSet *selected = self.selectedIndices;
    NSIndexSet *findMatches = self.findMatches;
    const NSInteger findCurrent = self.findCurrentIndex;
    const BOOL shading = self.showNowPlayingShading;
    const BOOL decorations = self.decorationsEnabled;

    // With album colors the covers are looked up here, once a group, and the covers pass draws those. With them off, nothing
    // here.
    const BOOL albumColors = self.albumColors;
    simplaylist::GroupCovers covers;
    if (albumColors && model.grouped()) [self rows_drawWashesOf:model.groupsOf(rows) model:model inRect:dirtyRect covers:&covers];

    for (NSInteger row = rows.first; row <= rows.last; row++) {
        const NSRect rect = [self rectForRow:row];
        if ([self isRowGroupHeader:row]) {
            [self rows_drawHeaderForGroup:[self groupIndexForRow:row] inRect:rect model:model];
            continue;
        }
        const NSInteger index = [self playlistIndexForRow:row];
        if (index < 0) continue;

        const BOOL isSelected = [selected containsIndex:index];
        const RowMark mark = simplaylist::rowMark(index, self.playingIndex, self.echoIndex);
        // A decoration's tint goes under the selection and the playing row's, as in List.
        RowDecoration *decoration = nil;
        if (decorations) {
            decoration = [self.dataSource playlistView:self rowDecorationForIndex:index];
            NSColor *tint = drawing::colorFromRGBA(decoration.tintRGBA);
            if (tint) {
                [tint setFill];
                NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
            }
        }
        if (!onlyCovers) {
            if (const std::optional<jl::Rect> rule = model.albumRule(row, isSelected)) drawing::fillLine(*rule);
        }
        const BOOL isFindMatch = findMatches && [findMatches containsIndex:index];
        if (isFindMatch) drawing::fillFindMatch(rect, index == findCurrent);
        if (isSelected || (shading && mark != RowMark::None)) {
            [self drawTrackBackground:rect row:row index:index selected:isSelected echo:mark == RowMark::Echo];
        }
        if (onlyCovers) continue;
        NSArray<NSString *> *values = rowsTextForIndex(self, index);
        const int hoveredPlace = [self links_hoveredPlaceAtIndex:index];
        if (values) drawTrackText(self, values, rect, isSelected, mark, hoveredPlace, _links.hoverRange(), decoration, text);
        if (isFindMatch && index == findCurrent) drawing::outlineFindCurrent(rect);
    }

    // The covers, over the rows' backgrounds: each group's looked up once.
    if (model.grouped()) {
        SPL_BEGIN(draw_art);
        NSInteger lookedUp = -1;
        NSImage *cover = nil;
        for (NSInteger row = rows.first; row <= rows.last; row++) {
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
            const NSRect artRect = jl::cg(model.coverBox(jl::rect([self rectForRow:row])));
            SPL_NOTE_ART_RECT(self, group, artRect, cover);
            if (cover) {
                drawing::drawCover(cover, artRect, [self artScale], false);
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
        if (focusRow >= 0 && focusRow >= rows.first && focusRow <= rows.last && [self playlistIndexForRow:focusRow] == focus) {
            [self drawFocusRingForRect:[self rectForRow:focusRow]];
        }
    }

    // List's drop indicator, from x 0 with no group column.
    if (self.dropTargetRow >= 0) {
        [self drawDropIndicatorAtRow:self.dropTargetRow];
    }
}

// Album colors' pass (experimental): each group's cover looked up once into covers, and its band washed.
- (void)rows_drawWashesOf:(simplaylist::IndexRange)groups
                    model:(const RowsViewModel &)model
                   inRect:(NSRect)dirtyRect
                   covers:(simplaylist::GroupCovers *)covers {
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    if (groups.begin >= groups.end) return;
    covers->first = (NSInteger)groups.begin;
    covers->images.assign(groups.end - groups.begin, nil);
    const BOOL dark = [self drawsDarkAppearance];
    for (size_t g = groups.begin; g < groups.end; g++) {
        const std::optional<RowsViewModel::Wash> wash = model.wash((int64_t)g);
        if (!wash || !dataSource) continue;
        NSImage *cover = [dataSource playlistView:self albumArtForGroupAtIndex:[self.layout.groupStarts[g] integerValue]];
        covers->images[g - groups.begin] = cover;
        [self fillWashOfCover:cover band:jl::cg(wash->band) coverRect:jl::cg(wash->cover) dirtyRect:dirtyRect dark:dark];
    }
}

// The light group header: the album name, quieter duration and badge. An estimated group's is a blank band, as in List.
- (void)rows_drawHeaderForGroup:(NSInteger)groupIndex inRect:(NSRect)rect model:(const RowsViewModel &)model {
    if (groupIndex >= (NSInteger)self.groupHeaders.count || !model.hasHeading(groupIndex)) return;
    if (const std::optional<jl::Rect> rule = model.headingRule(jl::rect(rect))) drawing::fillLine(*rule);
    [[self rows_headingForGroup:groupIndex] drawInRect:[self rows_headingLineInRect:rect model:model]];
}

// The heading's text, and its line in the header's row: what the draw and the link's hit test (K6) share.
- (NSAttributedString *)rows_headingForGroup:(NSInteger)groupIndex {
    NSDictionary *attrs = @{
        NSFontAttributeName: drawing::albumFont(self.displaySize),
        NSForegroundColorAttributeName: fb2k_ui::textColor(),
        NSParagraphStyleAttributeName: rowsParagraphStyle(jl::Align::Left)
    };
    return [self headerAttributedStringForGroup:groupIndex titleAttrs:attrs];
}

- (NSRect)rows_headingLineInRect:(NSRect)rect model:(const RowsViewModel &)model {
    return jl::cg(model.headingLine(jl::rect(rect), lineHeight(drawing::albumFont(self.displaySize))));
}

- (NSRect)rows_headingTextRectForGroup:(NSInteger)groupIndex {
    const RowsViewModel model = [self rows_model];
    if (groupIndex >= (NSInteger)self.groupHeaders.count || !model.hasHeading(groupIndex)) return NSZeroRect;
    const NSRect row = [self rectForRow:[self rowForGroupHeader:groupIndex]];
    return drawing::textRectInCell([self rows_headingForGroup:groupIndex].size, [self rows_headingLineInRect:row model:model],
                                   NSTextAlignmentLeft);
}

- (simplaylist::TextCell)rows_cellForIndex:(NSInteger)playlistIndex
                                     place:(int)place
                                      text:(NSString *_Nullable *_Nullable)value {
    simplaylist::TextCell out;
    if (value) *value = @"";
    const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    NSArray<NSString *> *values = row >= 0 ? rowsTextForIndex(self, playlistIndex) : nil;
    if (!values) return out;
    const RowsText text = makeRowsText(self);
    const RowsTrack track = rowsTrack(text, [self rectForRow:row], values);
    NSString *drawn = @"";
    NSDictionary *attrs = nil;
    if (place >= 0) {
        drawn = rowsColumnValue(values, (size_t)place);
        if (value) *value = drawn;
        for (const RowsTrack::Cell &cell : track.columns) {
            if (cell.column != (size_t)place) continue;
            attrs = text.columns[cell.column].attrs[0];
            out.cell = jl::cg(cell.line);
            out.alignment = drawing::alignmentOf(text.columns[cell.column].align);
        }
    } else {
        const bool title = place == BrowserLinks::kTitleLinePlace;
        drawn = title ? values.firstObject ?: @"" : rowsArtist(values);
        if (value) *value = drawn;
        if (title && drawn.length > 0) {
            drawn = marked(simplaylist::rowMark(playlistIndex, self.playingIndex, self.echoIndex), drawn);
        }
        attrs = title ? text.title[0] : text.artist[0];
        out.cell = jl::cg(title ? track.title : track.artist);
    }
    out.font = attrs[NSFontAttributeName];
    if (drawn.length == 0 || NSIsEmptyRect(out.cell)) return out;
    out.text = drawing::textRectInCell([drawn sizeWithAttributes:attrs], out.cell, out.alignment);
    return out;
}

- (NSRect)rows_titleTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)title {
    return [self rows_cellForIndex:playlistIndex place:BrowserLinks::kTitleLinePlace text:title].text;
}

- (NSRect)rows_artistTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)artist {
    return [self rows_cellForIndex:playlistIndex place:BrowserLinks::kArtistLinePlace text:artist].text;
}

- (NSInteger)rows_columnAtX:(CGFloat)x index:(NSInteger)playlistIndex {
    const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    NSArray<NSString *> *values = row >= 0 ? rowsTextForIndex(self, playlistIndex) : nil;
    if (!values) return -1;
    const RowsText text = makeRowsText(self);
    return (NSInteger)text.tracks->columnAt(jl::rect([self rectForRow:row]), x, durationWidth(text, values));
}

- (NSRect)rows_columnTextRectForIndex:(NSInteger)playlistIndex
                               column:(NSInteger)column
                                 text:(NSString *_Nullable *_Nullable)text {
    if (column < 0) return NSZeroRect;
    return [self rows_cellForIndex:playlistIndex place:(int)column text:text].text;
}

- (std::vector<NSRect>)rows_columnPartRectsForIndex:(NSInteger)playlistIndex
                                             column:(NSInteger)column
                                             ranges:(const std::vector<NSRange> &)ranges {
    if (column < 0) return std::vector<NSRect>(ranges.size(), NSZeroRect);
    NSString *text = nil;
    const simplaylist::TextCell cell = [self rows_cellForIndex:playlistIndex place:(int)column text:&text];
    return drawing::partRects(text, cell.font, ranges, cell.cell, cell.alignment);
}

- (NSArray<ColumnDefinition *> *)rows_shownColumns {
    static NSArray<ColumnDefinition *> *duration;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        duration = [ColumnDefinition defaultRowsColumns];
    });
    return self.rowsColumns ?: duration;
}

- (void)rows_prepareArtForDraw {
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    if (!dataSource) return;
    const std::optional<simplaylist::ArtWanted> wanted = [self rows_model].artWanted(jl::rect([self visibleRect]));
    if (!wanted) return;
    [dataSource playlistView:self
        prepareArtForGroupRange:simplaylist::nsRange(wanted->groups)
              visibleGroupRange:simplaylist::nsRange(wanted->visible)
               layoutGeneration:self.layoutGeneration];
}

- (NSRect)rows_artColumnRectInView {
    return jl::cg([self rows_model].artRedraw(jl::rect([self visibleRect])));
}

- (void)rows_markArtColumnOutsideView {
    if (self.layout.groupStarts.count == 0) return;
    [self markOutsideView:[self rows_model].artOutside(jl::rect([self visibleRect]))];
}

#if SIMPLAYLIST_PROBE
- (void)rows_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    for (const RowsViewModel::Cover &cover : [self rows_model].firstCovers(jl::rect([self visibleRect]))) {
        visit((NSInteger)cover.group, jl::cg(cover.box));
    }
}

// The cell's x, as the draw noted it, across the full height of the row it was drawn in.
- (NSRect)rows_probeShownRectOfDrawnArt:(NSRect)rect {
    const NSInteger row = [self rowAtPoint:NSMakePoint(0, NSMidY(rect))];
    if (row < 0) return rect;
    const NSRect band = [self rectForRow:row];
    return NSMakeRect(NSMinX(rect), NSMinY(band), NSWidth(rect), NSHeight(band));
}

- (NSInteger)rows_probeColumnsDrawn {
    return (NSInteger)makeRowsText(self).tracks->columnsShown();
}

// The slot as drawTrackText takes it.
- (NSRect)rows_spl_probeIconSlotForRow:(NSInteger)row {
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return NSZeroRect;
    NSArray<NSString *> *values = [self.rowsTextCache objectForKey:@(index)];
    if (!values) return NSZeroRect;
    return jl::cg(rowsTrack(makeRowsText(self), [self rectForRow:row], values).icon.value_or(jl::Rect{}));
}
#endif

@end
