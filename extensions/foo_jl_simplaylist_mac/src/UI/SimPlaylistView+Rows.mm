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
#import "SimPlaylistRowPainter.h"
#import "SimPlaylistViewDrawing.h"
#import "../Core/ColumnDefinition.h"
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
using simplaylist::RowsFace;
using simplaylist::RowsTrack;
using simplaylist::RowsTracks;
using simplaylist::RowsViewModel;

// Where the texts of a row are, for the hit tests: the same RowsTracks as the draw's.
struct RowsText {
    NSFont *fonts[3];  // by RowsFace
    std::optional<RowsTracks> tracks;
};

RowsText rowsText(SimPlaylistView *view) {
    RowsText text;
    for (const RowsFace face : {RowsFace::Title, RowsFace::Artist, RowsFace::Digits}) {
        text.fonts[(size_t)face] = jl::font(simplaylist::rowsFont(face, view.displaySize));
    }
    const auto height = [&](RowsFace face) { return simplaylist::textHeightOf(text.fonts[(size_t)face]); };
    text.tracks.emplace([view rows_model].textLeft(), NSWidth(view.bounds), view.decorationGutterWidth > 0,
                        coreColumns([view rows_shownColumns]), view.queueDisplayStyle,
                        simplaylist::RowsLineHeights{height(RowsFace::Title), height(RowsFace::Artist), height(RowsFace::Digits)});
    return text;
}

// A track's text for one shown column: empty where the data source gave none.
NSString *rowsColumnValue(NSArray<NSString *> *values, size_t column) {
    return 2 + column < values.count ? values[2 + column] : @"";
}

NSString *rowsArtist(NSArray<NSString *> *values) {
    return values.count > 1 ? values[1] : @"";
}

// The width of the length's text where the band goes by it.
CGFloat durationWidth(const RowsText &text, NSArray<NSString *> *values) {
    if (!text.tracks->sizedToText()) return 0;
    NSString *length = rowsColumnValue(values, 0);
    return length.length > 0 ? [length sizeWithAttributes:@{NSFontAttributeName: text.fonts[(size_t)RowsFace::Digits]}].width : 0;
}

RowsTrack rowsTrack(const RowsText &text, NSRect rect, NSArray<NSString *> *values) {
    return text.tracks->place(jl::rect(rect), rowsArtist(values).length > 0, durationWidth(text, values));
}

}  // namespace

@implementation SimPlaylistView (Rows)

- (RowsViewModel)rows_model {
    return RowsViewModel(self.layout.model, {.displaySize = self.displaySize,
                                             .view = jl::size(self.bounds.size),
                                             .scale = [self artScale],
                                             .albumColors = static_cast<bool>(self.albumColors)});
}

- (NSArray<NSString *> *)rows_textForIndex:(NSInteger)playlistIndex {
    NSNumber *key = @(playlistIndex);
    NSArray<NSString *> *values = [self.rowsTextCache objectForKey:key];
    if (!values) {
        values = [self.dataSource playlistView:self rowsTextForIndex:playlistIndex];
        if (values) [self.rowsTextCache setObject:values forKey:key];
    }
    return values;
}

// The heading's text, and its line in the header's row: what the draw and the link's hit test (K6) share.
- (NSAttributedString *)rows_headingForGroup:(NSInteger)groupIndex {
    NSDictionary *attrs = @{
        NSFontAttributeName: drawing::albumFont(self.displaySize),
        NSForegroundColorAttributeName: fb2k_ui::textColor(),
        NSParagraphStyleAttributeName: simplaylist::lineStyle(jl::Align::Left)
    };
    return [self headerAttributedStringForGroup:groupIndex titleAttrs:attrs];
}

- (NSRect)rows_headingLineInRect:(NSRect)rect model:(const RowsViewModel &)model {
    return jl::cg(model.headingLine(jl::rect(rect), simplaylist::textHeightOf(drawing::albumFont(self.displaySize))));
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
    NSArray<NSString *> *values = row >= 0 ? [self rows_textForIndex:playlistIndex] : nil;
    if (!values) return out;
    const RowsText text = rowsText(self);
    const RowsTrack track = rowsTrack(text, [self rectForRow:row], values);
    NSString *drawn = @"";
    if (place >= 0) {
        drawn = rowsColumnValue(values, (size_t)place);
        if (value) *value = drawn;
        for (const RowsTrack::Cell &cell : track.columns) {
            if (cell.column != (size_t)place) continue;
            const simplaylist::RowsColumn &column = text.tracks->columns()[cell.column];
            out.font = text.fonts[(size_t)column.face];
            out.cell = jl::cg(cell.line);
            out.alignment = drawing::alignmentOf(column.align);
        }
    } else {
        const bool title = place == BrowserLinks::kTitleLinePlace;
        drawn = title ? values.firstObject ?: @"" : rowsArtist(values);
        if (value) *value = drawn;
        if (title && drawn.length > 0) {
            const char *mark = simplaylist::markText(simplaylist::rowMark(playlistIndex, self.playingIndex, self.echoIndex));
            drawn = [jl::ns(mark) stringByAppendingString:drawn];
        }
        out.font = text.fonts[(size_t)(title ? RowsFace::Title : RowsFace::Artist)];
        out.cell = jl::cg(title ? track.title : track.artist);
    }
    if (drawn.length == 0 || NSIsEmptyRect(out.cell)) return out;
    out.text = drawing::textRectInCell([drawn sizeWithAttributes:@{NSFontAttributeName: out.font}], out.cell, out.alignment);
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
    NSArray<NSString *> *values = row >= 0 ? [self rows_textForIndex:playlistIndex] : nil;
    if (!values) return -1;
    const RowsText text = rowsText(self);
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
    return (NSInteger)rowsText(self).tracks->columnsShown();
}

// The slot as the plan has it.
- (NSRect)rows_spl_probeIconSlotForRow:(NSInteger)row {
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return NSZeroRect;
    NSArray<NSString *> *values = [self.rowsTextCache objectForKey:@(index)];
    if (!values) return NSZeroRect;
    return jl::cg(rowsTrack(rowsText(self), [self rectForRow:row], values).icon.value_or(jl::Rect{}));
}
#endif

@end
