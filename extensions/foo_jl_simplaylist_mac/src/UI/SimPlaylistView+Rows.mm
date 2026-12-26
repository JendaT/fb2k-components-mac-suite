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
using simplaylist::RowsViewModel;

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

- (NSRect)rows_headingTextRectForGroup:(NSInteger)groupIndex {
    return [self headingTextRectForGroup:groupIndex];
}

- (simplaylist::TextCell)rows_cellForIndex:(NSInteger)playlistIndex
                                     place:(int)place
                                      text:(NSString *_Nullable *_Nullable)value {
    return simplaylist::textCellOf(self, {playlistIndex, place}, value);
}

- (NSRect)rows_titleTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)title {
    return [self rows_cellForIndex:playlistIndex place:BrowserLinks::kTitleLinePlace text:title].text;
}

- (NSRect)rows_artistTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)artist {
    return [self rows_cellForIndex:playlistIndex place:BrowserLinks::kArtistLinePlace text:artist].text;
}

- (NSInteger)rows_columnAtX:(CGFloat)x index:(NSInteger)playlistIndex {
    return (NSInteger)simplaylist::ViewTexts(self).places.columnAt({x, 0}, playlistIndex);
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
    return simplaylist::partRectsOf(self, {playlistIndex, (int)column}, ranges);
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
    simplaylist::ViewPaintSource source(self);
    const simplaylist::PaintState state = [self paintState];
    return (NSInteger)simplaylist::rowsTracks(simplaylist::rowsModel(self.layout.model, state), simplaylist::shownColumnsOf(self),
                                              state, source).columnsShown();
}

// The slot as the plan has it.
- (NSRect)rows_spl_probeIconSlotForRow:(NSInteger)row {
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return NSZeroRect;
    if (![self.rowsTextCache objectForKey:@(index)]) return NSZeroRect;
    simplaylist::ViewPaintSource source(self);
    source.hasTexts(index);
    const simplaylist::PaintState state = [self paintState];
    const simplaylist::RowsTracks tracks = simplaylist::rowsTracks(simplaylist::rowsModel(self.layout.model, state),
                                                                   simplaylist::shownColumnsOf(self), state, source);
    return jl::cg(simplaylist::rowsTrack(tracks, state, jl::rect([self rectForRow:row]), index, source).icon.value_or(jl::Rect{}));
}
#endif

@end
