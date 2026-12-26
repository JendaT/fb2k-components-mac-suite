//
//  HostedView.h
//  foo_simplaylist_mac
//
//  The panel's list with a layout, settings and texts made by hand, and no window: a real panel over Tests/FakeSdkHost whose
//  header is off, taken from its playlist and the settings (PanelAccess::detach), so that nothing but the suite changes it.
//  Its tracks, covers and decorations are a FakeViewDataSource's. Include it once, with "TEST_LIBS: panel" in the suite,
//  and start with startHostedViews().
//

#pragma once

#import "PanelFixture.h"
#import "ViewFixtures.h"
#include "simplaylist/GridLayout.h"
#include "simplaylist/GroupColumnShown.h"

// 0xRRGGBBAA, 0 for the default colour.
@interface RowDecoration : NSObject
@property (nonatomic) uint32_t tintRGBA, iconId, iconRGBA;
@property (nonatomic, copy) NSString *tooltip;
@property (nonatomic) BOOL strikethrough;
@end
@implementation RowDecoration
@end
@interface GroupDecoration : NSObject
@property (nonatomic, copy) NSString *badgeText;
@property (nonatomic) uint32_t badgeRGBA, iconId;
@end
@implementation GroupDecoration
@end

// T<i> in every column for playlist index i, Rows' text T<i> and A<i>, D<i> for its first column, artImage (nil unless a test sets it) for every
// group's cover, no decorations, and a log of what it's asked.
@interface FakeViewDataSource : NSObject
@property (nonatomic, strong) NSImage *artImage;                          // every group's cover; nil: none
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *valuesAsked;  // playlist indices, one for each track asked for
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *rowsAsked;    // Rows' text
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *artAsked;     // each group's first playlist index, in order
- (NSArray<NSString *> *)columnValuesForIndex:(NSInteger)index count:(NSUInteger)count;
- (NSArray<NSString *> *)rowsTextForIndex:(NSInteger)index;               // title, artist, then its columns'
- (NSImage *)albumArtForGroupAtIndex:(NSInteger)index;
- (RowDecoration *)rowDecorationForIndex:(NSInteger)index;
- (GroupDecoration *)groupDecorationForGroup:(NSInteger)group;
@end
@implementation FakeViewDataSource
- (instancetype)init {
    self = [super init];
    _valuesAsked = [NSMutableArray array];
    _rowsAsked = [NSMutableArray array];
    _artAsked = [NSMutableArray array];
    return self;
}
- (NSArray<NSString *> *)columnValuesForIndex:(NSInteger)index count:(NSUInteger)count {
    NSMutableArray<NSString *> *values = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [values addObject:[NSString stringWithFormat:@"T%ld", (long)index]];
    return values;
}
- (NSArray<NSString *> *)rowsTextForIndex:(NSInteger)index {
    const long i = (long)index;
    return @[[NSString stringWithFormat:@"T%ld", i], [NSString stringWithFormat:@"A%ld", i], [NSString stringWithFormat:@"D%ld", i]];
}
- (NSImage *)albumArtForGroupAtIndex:(NSInteger)index { return _artImage; }
- (RowDecoration *)rowDecorationForIndex:(NSInteger)index { return nil; }
- (GroupDecoration *)groupDecorationForGroup:(NSInteger)group { return nil; }
@end

// What a panel's list is asked and told in a suite, by the panel's own numbers.
@interface SimPlaylistPanelList (Hosted)
@property (nonatomic, strong) FakeViewDataSource *dataSource;
@property (nonatomic, readonly) jl::simplaylist::PanelAccess at;
@property (nonatomic, copy) NSArray<ColumnDefinition *> *columns;
@property (nonatomic, copy) NSArray<ColumnDefinition *> *rowsColumns;
@property (nonatomic) CGFloat groupColumnWidth, decorationGutterWidth;
@property (nonatomic) BOOL decorationsEnabled;
@property (nonatomic) NSInteger playingIndex, echoIndex, focusIndex;
@property (nonatomic, readonly) NSIndexSet *selectedIndices;
@property (nonatomic, readonly) NSInteger itemCount, rowCount, dropTargetRow;
@property (nonatomic, readonly) CGFloat viewportHeight;
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings;
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout;
- (void)applySelection:(NSIndexSet *)indices;
- (void)setFindMatches:(NSIndexSet *)matches current:(NSInteger)index;
- (void)clearFormattedValuesCache;
- (void)queuePositionsChanged;
- (void)selectAndFocusPlaylistIndex:(NSInteger)index;
- (void)reloadData;
- (NSRect)rectForRow:(NSInteger)row;
- (NSInteger)rowForPlaylistIndex:(NSInteger)index;
- (NSInteger)playlistIndexForRow:(NSInteger)row;
- (NSInteger)rowForGroupHeader:(NSInteger)group;
- (NSInteger)groupIndexForRow:(NSInteger)row;
- (NSInteger)rowAtPoint:(NSPoint)point;
- (BOOL)isRowGroupHeader:(NSInteger)row;
- (BOOL)isGroupDetected:(NSInteger)group;
- (double)yOffsetForRow:(NSInteger)row;
- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
- (BOOL)offsetOfPlaylistIndex:(NSInteger)index offset:(double *)outOffset;
- (void)scrollToPlaylistIndex:(NSInteger)index pixelOffset:(double)offset;
- (void)scrollPlaylistIndexToCenter:(NSInteger)index;
- (void)scrollViewportToY:(double)top;
@property (nonatomic, readonly) const jl::simplaylist::GridLayout *grid_layout;
@property (nonatomic, copy) NSArray<NSNumber *> *groupDurations;
@property (nonatomic, readonly) NSRect artColumnRectInView;   // what a cover's arrival redraws
@property (nonatomic, readonly) NSInteger artPixels;
@property (nonatomic, readonly) double configuredArtSize;
- (void)markArtColumnOutsideView;
- (void)scrollRowToVisible:(NSInteger)row;
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)info;
- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row;
- (NSString *)artCaptionForRow:(NSInteger)row;
- (void)deselectAll;
// What it was asked to draw anew since the last resetCounts, and each size it was given
@property (nonatomic, readonly) NSInteger redrawRequests;
@property (nonatomic, readonly) NSRect lastRedrawRect;
@property (nonatomic, readonly) NSArray<NSValue *> *redrawRects, *frameSizes;
- (void)resetCounts;
@end

namespace hosted {

inline NSMapTable<SimPlaylistPanelList *, FakeViewDataSource *> *g_sources = [NSMapTable weakToStrongObjectsMapTable];
inline NSMapTable<SimPlaylistPanelList *, NSArray<ColumnDefinition *> *> *g_columns = [NSMapTable weakToStrongObjectsMapTable],
                 *g_rowsColumns = [NSMapTable weakToStrongObjectsMapTable];
inline __weak SimPlaylistPanelList *g_asking;   // whose tracks the host is asked for now: they all have the same

inline NSInteger indexOf(const std::string &path) { return atol(path.c_str() + path.rfind('/') + 1); }
inline std::string pathOf(NSInteger index) { return "/music/V/" + std::to_string(index); }

inline std::optional<std::string> text(const fake_host::Track &track, const std::string &pattern) {
    SimPlaylistPanelList *list = g_asking;
    FakeViewDataSource *source = list ? [g_sources objectForKey:list] : nil;
    if (!source || !track.path.starts_with("/music/V/")) return std::nullopt;
    const NSInteger index = indexOf(track.path);
    const bool rows = list.at.style() == simplaylist::kDisplayStyleRows;
    NSMutableArray<NSNumber *> *asked = rows ? source.rowsAsked : source.valuesAsked;
    if (asked.lastObject.integerValue != index || asked.count == 0) [asked addObject:@(index)];
    NSArray<ColumnDefinition *> *columns = [(rows ? g_rowsColumns : g_columns) objectForKey:list];
    NSArray<NSString *> *texts = rows ? [source rowsTextForIndex:index] : [source columnValuesForIndex:index count:columns.count];
    NSUInteger at = rows && pattern == "%title%" ? 0 : rows && pattern == "[%artist%]" ? 1 : NSNotFound;
    for (NSUInteger i = 0; i < columns.count && at == NSNotFound; i++) {
        if (pattern == columns[i].pattern.UTF8String) at = i + (rows ? 2 : 0);
    }
    return at < texts.count ? std::string(texts[at].UTF8String) : std::string();
}

struct Decorator final : jl_row_decorator_provider {
    void decorate(metadb_handle_list_cref tracks, pfc::list_t<jl_row_decoration> &out) override {
        for (size_t i = 0; i < tracks.get_count(); i++) {
            RowDecoration *made = [[g_sources objectForKey:g_asking] rowDecorationForIndex:indexOf(tracks[i]->get_path())];
            jl_row_decoration one;
            one.bg_tint = made.tintRGBA;
            one.icon = (jl_icon_id)made.iconId;
            one.icon_color = made.iconRGBA;
            one.tooltip = made.tooltip.UTF8String ?: "";
            one.strikethrough = made.strikethrough;
            out.add_item(one);
        }
    }
    bool decorate_group(const jl_group_key &key, metadb_handle_list_cref, jl_group_decoration &out) override {
        SimPlaylistPanelList *list = g_asking;
        const NSInteger group = list.at.rows().groupIndexForRow(list.at.rows().rowForPlaylistIndex(indexOf(key.first_member->get_path())));
        GroupDecoration *made = [[g_sources objectForKey:list] groupDecorationForGroup:group];
        if (!made) return false;
        out.badge_text = made.badgeText.UTF8String ?: "";
        out.badge_color = made.badgeRGBA;
        out.icon = (jl_icon_id)made.iconId;
        return true;
    }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &) override {}
    void execute_context_action(uint32_t, metadb_handle_list_cref) override {}
    void register_invalidate_callback(jl_decoration_invalidate_callback *) override {}
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override {}
};

// The host's playlist has at least that many tracks.
inline void haveTracks(size_t count) {
    fake_host::Playlist &list = panel_fixture::state().playlists.at(0);
    list.items.reserve(count);
    while (list.items.size() < count) {
        fake_host::Track track;
        track.path = pathOf((NSInteger)list.items.size());
        list.items.push_back(std::make_shared<metadb_handle>(track));
    }
    list.selected.resize(list.items.size());
}
inline jl::simplaylist::columns::Columns core(NSArray<ColumnDefinition *> *columns) {
    jl::simplaylist::columns::Columns out;
    for (ColumnDefinition *column in columns) out.push_back(coreColumn(column));
    return out;
}
inline jl::IndexSet core(NSIndexSet *indices) {
    __block jl::IndexSet out;
    [indices enumerateRangesUsingBlock:^(NSRange range, BOOL *) { out.add({(int64_t)range.location, (int64_t)NSMaxRange(range)}); }];
    return out;
}

}  // namespace hosted

@implementation SimPlaylistPanelList (Hosted)
@dynamic decorationsEnabled;
- (jl::simplaylist::PanelAccess)at { return jl::simplaylist::PanelAccess(*self.input); }
- (FakeViewDataSource *)dataSource { return [hosted::g_sources objectForKey:self]; }
- (void)setDataSource:(FakeViewDataSource *)source {
    [hosted::g_sources setObject:source forKey:self];
    hosted::g_asking = self;
    self.at.forgetTexts();
}
- (NSArray<ColumnDefinition *> *)columns { return [hosted::g_columns objectForKey:self]; }
- (void)setColumns:(NSArray<ColumnDefinition *> *)columns {
    [hosted::g_columns setObject:columns forKey:self];
    self.at.setColumns(hosted::core(columns));
}
- (NSArray<ColumnDefinition *> *)rowsColumns { return [hosted::g_rowsColumns objectForKey:self]; }
- (void)setRowsColumns:(NSArray<ColumnDefinition *> *)columns {
    [hosted::g_rowsColumns setObject:columns forKey:self];
    self.at.setRowsColumns(hosted::core(columns));
}
- (CGFloat)groupColumnWidth { return self.at.groupWidth(); }
- (void)setGroupColumnWidth:(CGFloat)width { self.at.setGroupWidth(width); }
- (CGFloat)decorationGutterWidth { return self.at.gutter(); }
- (void)setDecorationGutterWidth:(CGFloat)width { self.at.setGutter(width); }
- (BOOL)decorationsEnabled { return self.at.decorated(); }
- (void)setDecorationsEnabled:(BOOL)on {
    const double gutter = self.at.gutter();
    self.at.decorate(on);
    self.at.setGutter(gutter);   // the suites set it on its own
}
- (NSInteger)playingIndex { return self.at.playing(); }
- (void)setPlayingIndex:(NSInteger)index { self.at.setPlaying(index); }
- (NSInteger)echoIndex { return self.at.echo(); }
- (void)setEchoIndex:(NSInteger)index { self.at.setEcho(index); }
- (NSInteger)focusIndex { return self.at.selection().focus; }
- (void)setFocusIndex:(NSInteger)index { self.at.setFocus(index); }
- (NSIndexSet *)selectedIndices {
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (const auto &range : self.at.selection().selected().ranges()) [out addIndexesInRange:NSMakeRange(range.begin, range.end - range.begin)];
    return out;
}
- (NSInteger)itemCount { return self.at.rows().itemCount; }
- (NSInteger)rowCount { return self.at.rows().rowCount(); }
- (NSInteger)dropTargetRow { return self.at.dropRow(); }
- (CGFloat)viewportHeight { return NSHeight(self.enclosingScrollView.contentView.bounds); }
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings { self.at.takeSettings(settings); }
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout {
    hosted::haveTracks(layout.itemCount);
    hosted::g_asking = self;
    self.at.setLayout(layout);
}
- (void)applySelection:(NSIndexSet *)indices { self.at.setSelection(hosted::core(indices)); }
- (void)setFindMatches:(NSIndexSet *)matches current:(NSInteger)index { self.at.setMatches(hosted::core(matches), index); }
- (void)queuePositionsChanged { self.at.queueChanged(); }
- (void)selectAndFocusPlaylistIndex:(NSInteger)index {
    [self applySelection:[NSIndexSet indexSetWithIndex:(NSUInteger)index]];
    self.at.setFocus(index);
}
- (void)clearFormattedValuesCache { self.at.forgetTexts(); }
- (void)reloadData { self.at.reload(); }
- (NSRect)rectForRow:(NSInteger)row { return jl::cg(self.at.rowBox(row)); }
- (NSInteger)rowForPlaylistIndex:(NSInteger)index { return self.at.rows().rowForPlaylistIndex(index); }
- (NSInteger)playlistIndexForRow:(NSInteger)row { return self.at.rows().playlistIndexForRow(row); }
- (NSInteger)rowForGroupHeader:(NSInteger)group { return self.at.rows().rowForGroupHeader(group); }
- (NSInteger)groupIndexForRow:(NSInteger)row { return self.at.rows().groupIndexForRow(row); }
- (NSInteger)rowAtPoint:(NSPoint)point { return self.at.rowAt({point.x, point.y}); }
- (BOOL)isRowGroupHeader:(NSInteger)row { return self.at.rows().isRowGroupHeader(row); }
- (BOOL)isGroupDetected:(NSInteger)group { return self.at.rows().isGroupDetected(group); }
- (double)yOffsetForRow:(NSInteger)row { return self.at.rows().yOffsetForRow(row); }
- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    const auto anchor = self.at.anchor();
    if (anchor) *outIndex = (NSInteger)anchor->index, *outOffset = anchor->offset;
    return anchor.has_value();
}
- (BOOL)offsetOfPlaylistIndex:(NSInteger)index offset:(double *)outOffset {
    const auto offset = index < 0 ? std::nullopt : self.at.offsetOf((size_t)index);
    if (offset) *outOffset = *offset;
    return offset.has_value();
}
- (void)scrollToPlaylistIndex:(NSInteger)index pixelOffset:(double)offset { self.at.apply({(size_t)index, offset}); }
- (void)scrollPlaylistIndexToCenter:(NSInteger)index { self.at.center((size_t)index); }
- (void)scrollViewportToY:(double)top { self.at.scrollTo(top); }
- (const jl::simplaylist::GridLayout *)grid_layout { return self.at.grid(); }
- (NSArray<NSNumber *> *)groupDurations { return nil; }
- (void)setGroupDurations:(NSArray<NSNumber *> *)seconds {
    std::vector<double> list;
    for (NSNumber *one in seconds) list.push_back(one.doubleValue);
    self.at.setDurations(seconds ? std::optional(jl::simplaylist::SharedList<double>(std::move(list))) : std::nullopt);
}
- (NSRect)artColumnRectInView {
    const auto before = panel_fixture::g_redraws;
    self.at.redrawCovers();
    const NSRect asked = panel_fixture::g_redraws.size() > before.size() ? panel_fixture::g_redraws.back().area : NSZeroRect;
    panel_fixture::g_redraws = before;
    return asked;
}
- (NSInteger)artPixels { return self.at.coverPixels(); }
- (double)configuredArtSize {
    const auto &s = self.at.styled();
    return jl::simplaylist::configuredArtSide(self.at.style(), self.at.rows().headerDisplayStyle(), s.albumArtSize, self.at.rows().rowHeight, s.displaySize, s.gridTileSize);
}
- (void)scrollRowToVisible:(NSInteger)row { self.at.reveal(row); }
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)info {
    // From the visible part's corner.
    const NSPoint point = [self convertPoint:info.draggingLocation fromView:nil], seen = self.enclosingScrollView.contentView.bounds.origin;
    return self.at.dropRowAt({point.x - seen.x, point.y - seen.y});
}
- (void)markArtColumnOutsideView { self.at.markCoversOutside(); }
- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row { return self.at.rows().insertionPlaylistIndexForDropRow(row); }
- (NSString *)artCaptionForRow:(NSInteger)row { return @(self.at.artCaption(row).c_str()); }
- (void)deselectAll { self.at.deselectAll(); }
- (NSArray<NSValue *> *)redrawRects {
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    for (const panel_fixture::Redraw &one : panel_fixture::g_redraws) {
        if (one.view == self) [out addObject:[NSValue valueWithRect:one.whole ? self.bounds : one.area]];
    }
    return out;
}
- (NSInteger)redrawRequests { return (NSInteger)self.redrawRects.count; }
- (NSRect)lastRedrawRect { return self.redrawRects.lastObject.rectValue; }
- (NSArray<NSValue *> *)frameSizes {
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    for (const auto &[view, size] : panel_fixture::g_sizes) if (view == self) [out addObject:[NSValue valueWithSize:size]];
    return out;
}
- (void)resetCounts {
    std::erase_if(panel_fixture::g_redraws, [&](const auto &one) { return one.view == self; });
    std::erase_if(panel_fixture::g_sizes, [&](const auto &one) { return one.first == self; });
}
@end

// Once, at the top of main.
inline void startHostedViews() {
    panel_fixture::begin();
    panel_fixture::addPlaylist("V", 0);
    fake_host::services<jl_row_decorator_provider> = {std::make_shared<hosted::Decorator>()};
    fake_host::textOf = hosted::text;
    panel_fixture::g_artOf = [](const std::string &key) -> NSImage * {
        const size_t start = key.find('/');
        if (start == std::string::npos || !hosted::g_asking) return nil;
        FakeViewDataSource *source = [hosted::g_sources objectForKey:hosted::g_asking];
        const NSInteger index = hosted::indexOf(key.substr(start, key.find('#') - start));
        if (source.artAsked.count == 0 || source.artAsked.lastObject.integerValue != index) [source.artAsked addObject:@(index)];   // of any size
        return [source albumArtForGroupAtIndex:index];
    };
}

namespace fixtures {

struct HostedView {
    NSScrollView *scrollView = nil;
    SimPlaylistPanelList *view = nil;
    FakeViewDataSource *source = nil;
    SimPlaylistPanelController *panel = nil;

    simplaylist::PanelWindow &window() const { return [panel window]; }
};

// inShell: the shell behind it draws the background, so its own is clear with glass on or off.
// As wide and high as visible, whatever the system's scrollers take, and drawn at that scale.
inline HostedView hostedView(NSSize visible, const simplaylist::SimPlaylistSettings &viewSettings = settings(),
                             FakeViewDataSource *source = nil, double scale = 1, bool inShell = false) {
    HostedView host;
    // It opens its playlist empty, so that nothing is left to detect or to restore, and is then given its rows.
    fake_host::Playlist &list = panel_fixture::state().playlists.at(0);
    const auto items = std::exchange(list.items, {});
    const auto selected = std::exchange(list.selected, {});
    host.panel = [[SimPlaylistPanelController alloc] initWithParameters:inShell ? @{@"jl_chrome": @"none", @"jl_host": @"shell"} : @{@"jl_chrome": @"none"}];
    host.window().around.scale = scale;
    host.panel.view.frame = NSMakeRect(0, 0, visible.width, visible.height);
    host.view = host.window().list();
    host.scrollView = host.window().scroll();
    host.scrollView.hasVerticalScroller = NO;
    host.scrollView.hasHorizontalScroller = NO;
    host.view.at.detach();
    list.items = items;
    list.selected = selected;
    host.view.decorationsEnabled = NO;
    host.view.decorationGutterWidth = 0;
    host.source = source ?: [[FakeViewDataSource alloc] init];
    host.view.dataSource = host.source;
    host.view.columns = viewColumns();
    host.view.rowsColumns = [ColumnDefinition defaultRowsColumns];
    [host.view applySettings:viewSettings];
    host.view.groupColumnWidth = simplaylist::styleShowsGroupColumn(viewSettings.displayStyle) ? 80 : 0;
    host.view.at.setPlaying(-1);
    return host;
}

inline void scrollTo(const HostedView &host, CGFloat y) {
    NSClipView *clip = host.scrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, y)];
    [host.scrollView reflectScrolledClipView:clip];
}
inline CGFloat clipOriginY(const HostedView &host) { return host.scrollView.contentView.bounds.origin.y; }

// drawSlice of ViewFixtures.h, with this view's texts, covers and decorations.
inline Bitmap drawHosted(SimPlaylistPanelList *view, NSRect slice, NSAppearanceName appearance) {
    hosted::g_asking = view;
    return drawSlice(view, slice, appearance);
}

// The same once the providers have answered for what it shows.
inline Bitmap drawDecorated(SimPlaylistPanelList *view, NSRect slice, NSAppearanceName appearance) {
    drawHosted(view, slice, appearance);
    host_fakes::settle(0.02);
    return drawHosted(view, slice, appearance);
}

}  // namespace fixtures
