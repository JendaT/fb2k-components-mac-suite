//
//  PanelProbe.mm
//  foo_simplaylist_mac
//

#if SIMPLAYLIST_PROBE

#import "PanelProbe.h"
#import "../Core/ConfigHelper.h"
#import "../UI/SimPlaylistDragItem.h"
#import "../UI/SimPlaylistFindBar.h"
#import "../UI/SimPlaylistPanelMenu.h"
#import "../UI/SimPlaylistStatusPopover.h"
#import "../UI/SimPlaylistTagField.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/ColumnDocuments.h"
#include "simplaylist/ColumnMenu.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/RoleBandText.h"
#include "simplaylist/StyleMenu.h"
#include "simplaylist/TextPlaces.h"
#include "simplaylist/WelcomeSheetPolicy.h"
#include "../Core/CoreNames.h"

#import <objc/runtime.h>

using namespace jl::simplaylist;

NSArray<SimPlaylistPanelController *> *SimPlaylistProbePanels() {
    NSMutableArray<SimPlaylistPanelController *> *panels = [NSMutableArray array];
    for (SimPlaylistPanelViewController *panel in SimPlaylistPanelsNow()) {
        if ([panel isKindOfClass:SimPlaylistPanelController.class]) [panels addObject:(SimPlaylistPanelController *)panel];
    }
    return panels;
}

static size_t countOf(IndexRange range) { return range.end - range.begin; }

// The menu that made it, kept by the menu of AppKit's as long as that is.
static char kMadeBy;

int SimPlaylistProbeMenuId(NSMenuItem *item) {
    NSMenu *top = item.menu;
    while (top.supermenu) top = top.supermenu;
    SimPlaylistPanelMenu *made = objc_getAssociatedObject(item, &kMadeBy) ?: (top ? objc_getAssociatedObject(top, &kMadeBy) : nil);
    return [made idOf:item];
}

static NSMenu *unshown(PanelMenu menu) {
    if (menu.items.empty()) return nil;
    SimPlaylistPanelMenu *made = [[SimPlaylistPanelMenu alloc] initWithMenu:std::move(menu) layoutMenu:nil];
    made.unshown = YES;
    if (made.menu) objc_setAssociatedObject(made.menu, &kMadeBy, made, OBJC_ASSOCIATION_RETAIN);
    return made.menu;
}

static_assert((int32_t)simplaylist::Correction::Window == spl_probe::correction_window &&
                  (int32_t)simplaylist::Correction::Validation == spl_probe::correction_validation &&
                  (int32_t)simplaylist::Correction::Span == spl_probe::correction_span &&
                  (int32_t)simplaylist::Correction::InlineSpan == spl_probe::correction_span_inline,
              "anchor_drift's b is the session's Correction");

@implementation SimPlaylistProbeDrag {
    metadb_handle_list _tracks;
}
- (instancetype)initWithContent:(const PanelDragContent &)content {
    self = [super init];
    _source = simplaylist::PanelWindow::dragSource(content);
    _firstItem = [SimPlaylistDragItem firstItemForWriters:_source.fileWriters
                                             internalData:_source.internalData
                                            entitiesPlist:_source.entitiesPlist
                                                    reads:_source.reads];
    _captured = content.captured;
    _tracks = content.tracks;
    return self;
}
- (const metadb_handle_list &)tracks {
    return _tracks;
}
@end

@implementation SimPlaylistPanelList (OpenPathProbe)

- (std::optional<PanelAccess>)access {
    return self.input ? std::optional<PanelAccess>(std::in_place, *self.input) : std::nullopt;
}

- (simplaylist::PanelWindow *)panelWindow {
    for (SimPlaylistPanelController *panel in SimPlaylistProbePanels()) {
        if (panel.window.list() == self) return &panel.window;
    }
    return nullptr;
}

#pragma mark - The rows

- (NSInteger)itemCount {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().itemCount : 0;
}

- (NSInteger)rowCount {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().rowCount() : 0;
}

- (NSArray<NSNumber *> *)groupStarts {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    if (const auto panel = [self access]) {
        for (const int64_t start : panel->rows().groupStarts()) [starts addObject:@(start)];
    }
    return starts;
}

- (NSArray<NSString *> *)groupHeaders {
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    if (const auto panel = [self access]) {
        for (const std::string &heading : panel->headings()) [headers addObject:jl::ns(heading)];
    }
    return headers;
}

- (NSRange)detectedGroupRange {
    const auto panel = [self access];
    if (!panel) return NSMakeRange(0, 0);
    const IndexRange groups = panel->rows().detectedGroups;
    return NSMakeRange(groups.begin, countOf(groups));
}

- (NSInteger)headerDisplayStyle {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().headerDisplayStyle() : 0;
}

- (NSInteger)displayStyle {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->style() : 0;
}

- (double)groupColumnWidth {
    const auto panel = [self access];
    return panel ? panel->groupWidth() : 0;
}

- (double)decorationGutterWidth {
    const auto panel = [self access];
    return panel ? panel->gutter() : 0;
}

- (BOOL)decorationsEnabled {
    const auto panel = [self access];
    return panel && panel->decorated();
}

- (int)artPixels {
    const auto panel = [self access];
    return panel ? panel->coverPixels() : 0;
}

- (NSIndexSet *)selectedIndices {
    const auto panel = [self access];
    return panel ? jl::ns(panel->selection().selected()) : [NSIndexSet indexSet];
}

- (NSInteger)focusIndex {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->selection().focus : -1;
}

- (NSIndexSet *)findMatches {
    const auto panel = [self access];
    return panel && [self panelWindow]->findBar() ? jl::ns(panel->matches()) : nil;
}

- (NSInteger)findCurrentIndex {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->match() : -1;
}

- (columns::Columns)listColumns {
    const auto panel = [self access];
    return panel ? panel->columns().drawn() : columns::Columns{};
}

- (columns::Columns)styleColumns {
    const auto panel = [self access];
    return panel ? panel->shownColumns() : columns::Columns{};
}

- (BOOL)isGroupDetected:(NSInteger)group {
    const auto panel = [self access];
    return panel && panel->rows().isGroupDetected(group);
}

- (BOOL)isRowGroupHeader:(NSInteger)row {
    const auto panel = [self access];
    return panel && panel->rows().isRowGroupHeader(row);
}

- (NSInteger)groupIndexForRow:(NSInteger)row {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().groupIndexForRow(row) : -1;
}

- (NSInteger)rowForGroupHeader:(NSInteger)group {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().rowForGroupHeader(group) : -1;
}

- (NSInteger)playlistIndexForRow:(NSInteger)row {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().playlistIndexForRow(row) : -1;
}

- (NSInteger)rowForPlaylistIndex:(NSInteger)index {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().rowForPlaylistIndex(index) : -1;
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rowAt(jl::point(point)) : -1;
}

- (NSRect)rectForRow:(NSInteger)row {
    const auto panel = [self access];
    return panel ? jl::cg(panel->rowBox(row)) : NSZeroRect;
}

- (double)yOffsetForRow:(NSInteger)row {
    const auto panel = [self access];
    return panel ? panel->rows().yOffsetForRow(row) : 0;
}

- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    const auto panel = [self access];
    const std::optional<ScrollAnchor> anchor = panel ? panel->anchor() : std::nullopt;
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (void)selectAll {
    if (self.input) self.input->run(PanelCommand::SelectAll);
}

- (void)deselectAll {
    if (const auto panel = [self access]) panel->deselectAll();
}

- (void)probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    *outFirst = 0;
    *outLast = -1;
    const auto panel = [self access];
    if (!panel) return;
    const GridLayout *grid = panel->grid();
    const RowSpan rows = grid && grid->groupCount() > 0
                             ? gridTracksBetween(*grid, NSMinY(rect), NSMaxY(rect))
                             : ListGeometry(panel->rows(), panel->metrics()).rowsIn(NSMinY(rect), NSMaxY(rect));
    *outFirst = (NSInteger)rows.first;
    *outLast = (NSInteger)rows.last;
}

- (NSInteger)probeGroupCount {
    const auto panel = [self access];
    return panel ? (NSInteger)countOf(panel->rows().detectedPartOf({0, panel->rows().groupStarts().size()})) : 0;
}

// The tiles of the tile rows the visible rect crosses.
- (GridGroupRange)tilesInView:(const GridLayout &)grid {
    const NSRect visible = self.visibleRect;
    if (grid.groupCount() == 0 || NSIsEmptyRect(visible)) return {};
    return grid.groupsBetween(NSMinY(visible), NSMaxY(visible));
}

- (BOOL)probeEstimatedGroupInView {
    const auto panel = [self access];
    if (!panel) return NO;
    // The detected groups are one run, so all of them are detected exactly when the first and the last are.
    if (const GridLayout *grid = panel->grid()) {
        const GridGroupRange tiles = [self tilesInView:*grid];
        return !tiles.empty() && !(grid->isDetected(tiles.begin) && grid->isDetected(tiles.end - 1));
    }
    const LayoutModel &rows = panel->rows();
    const NSRect visible = self.visibleRect;
    if (rows.groupStarts().empty() || rows.rowCount() == 0 || NSIsEmptyRect(visible)) return NO;
    const IndexRange groups = ListGeometry(rows, panel->metrics()).groupsBetween(NSMinY(visible), NSMaxY(visible));
    return countOf(groups) > 0 && !(rows.detectedPartOf(groups) == groups);
}

- (NSInteger)probeSubgroupCount {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->rows().subgroupStarts().size() : 0;
}

- (NSInteger)probeFirstSubgroupPlaylistIndex {
    const auto panel = [self access];
    return panel && !panel->rows().subgroupStarts().empty() ? (NSInteger)panel->rows().subgroupStarts()[0] : -1;
}

- (NSUInteger)probeSelectedCount {
    return self.selectedIndices.count;
}

- (NSInteger)probePlayingIndex {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->playing() : -1;
}

- (void)probeSetPlayingIndex:(NSInteger)index {
    if (const auto panel = [self access]) panel->setPlaying(index);
}

- (NSInteger)probeEchoIndex {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->echo() : -1;
}

- (void)probeSetEchoIndex:(NSInteger)index {
    if (const auto panel = [self access]) panel->setEcho(index);
}

- (void)probeSetArtScale:(CGFloat)scale {
    if (simplaylist::PanelWindow *window = [self panelWindow]) window->around.scale = scale > 0 ? std::optional<double>(scale) : std::nullopt;
}

- (uint64_t)probeLayoutGeneration {
    const auto panel = [self access];
    return panel ? panel->generation() : 0;
}

- (NSInteger)probeDisplayStyle {
    return self.displayStyle;
}

- (NSInteger)probeRowsColumnsDrawn {
    const auto panel = [self access];
    if (!panel || panel->style() != kDisplayStyleRows) return -1;
    auto source = panel->source();
    const PaintState state = panel->paintState();
    return (NSInteger)rowsTracks(rowsModel(panel->rows(), state), panel->shownColumns(), state, source).columnsShown();
}

#pragma mark - Covers

- (void)probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    const auto panel = [self access];
    if (!panel) return;
    const NSRect visible = self.visibleRect;
    const LayoutModel &rows = panel->rows();
    if (const GridLayout *grid = panel->grid()) {
        const GridGroupRange tiles = [self tilesInView:*grid];
        const double scale = [self panelWindow] ? [self panelWindow]->scale() : 1;
        for (int64_t g = tiles.begin; g < tiles.end; g++) {
            if (grid->isDetected(g)) visit((NSInteger)g, jl::cg(gridCover(*grid, g, scale)));
        }
        return;
    }
    if (NSIsEmptyRect(visible) || rows.groupStarts().empty() || rows.rowCount() == 0) return;
    if (panel->style() == kDisplayStyleRows) {
        for (const RowsViewModel::Cover &cover : rowsModel(rows, panel->paintState()).firstCovers(jl::rect(visible))) {
            visit((NSInteger)cover.group, jl::cg(cover.box));
        }
        return;
    }
    if (panel->groupWidth() <= 0) return;
    const ListGeometry geometry(rows, panel->metrics());
    const IndexRange groups = rows.detectedPartOf(geometry.groupsBetween(NSMinY(visible), NSMaxY(visible)));
    for (size_t g = groups.begin; g < groups.end; g++) visit((NSInteger)g, jl::cg(geometry.artPlace((int64_t)g).art));
}

- (NSRect)probeShownRectOfDrawnArt:(NSRect)rect {
    if (self.displayStyle != kDisplayStyleRows) return rect;
    const NSInteger row = [self rowAtPoint:NSMakePoint(0, NSMidY(rect))];
    if (row < 0) return rect;
    const NSRect band = [self rectForRow:row];
    return NSMakeRect(NSMinX(rect), NSMinY(band), NSWidth(rect), NSHeight(band));
}

#pragma mark - Grid

- (NSInteger)probeGridColumns {
    const auto panel = [self access];
    const GridLayout *grid = panel ? panel->grid() : nullptr;
    return grid && grid->groupCount() > 0 ? (NSInteger)grid->columns() : 0;
}

- (NSRect)probeGridTileRect:(NSInteger)group {
    const auto panel = [self access];
    const GridLayout *grid = panel ? panel->grid() : nullptr;
    return grid ? jl::cg(jlRect(grid->tileRect((int64_t)group))) : NSZeroRect;
}

- (BOOL)probeGridArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes {
    const auto panel = [self access];
    const GridLayout *grid = panel ? panel->grid() : nullptr;
    if (!grid || grid->groupCount() == 0) return NO;
    const std::optional<GridArtWindow> window =
        gridArtWanted(*grid, jl::rect(self.visibleRect), panel->coverPixels(), panel->paintState().metrics.albumColors);
    if (!window) return NO;
    *outWanted = (NSInteger)window->wanted.length();
    *outVisible = (NSInteger)window->visible.length();
    *outBytes = window->wantedBytes;
    return YES;
}

- (BOOL)probeGridToggleGroupAt:(NSInteger)playlistIndex {
    const auto panel = [self access];
    const GridLayout *grid = panel ? panel->grid() : nullptr;
    const int64_t group = grid ? grid->groupOf(playlistIndex) : -1;
    if (group < 0 || !grid->isDetected(group)) return NO;
    panel->toggleGroup(group);
    return YES;
}

- (NSInteger)probeGridOpenStart {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->gridModel().openStart() : -1;
}

- (NSInteger)probeGridGroupStartBeside:(NSInteger)playlistIndex {
    const auto panel = [self access];
    const GridLayout *grid = panel ? panel->grid() : nullptr;
    const int64_t group = grid ? grid->groupOf(playlistIndex) : -1;
    if (group < 0) return -1;
    const int64_t column = group % grid->columns();
    int64_t beside = -1;
    if (column + 1 < grid->columns() && group + 1 < grid->groupCount()) {
        beside = group + 1;
    } else if (column > 0) {
        beside = group - 1;
    } else if (group + 1 < grid->groupCount()) {
        beside = group + 1;  // one column: the next row's
    }
    return beside >= 0 && grid->isDetected(beside) ? (NSInteger)grid->groupStart(beside) : -1;
}

#pragma mark - Decorations

- (BOOL)probeIsRowPadding:(NSInteger)row {
    const auto panel = [self access];
    return panel && panel->rows().isRowPaddingRow(row);
}

- (const RowDecorationData *)probeRowDecorationAt:(NSInteger)playlistIndex {
    const auto panel = [self access];
    return panel ? panel->decorations().row(playlistIndex) : nullptr;
}

- (const GroupDecorationData *)probeGroupDecorationAt:(NSInteger)group {
    const auto panel = [self access];
    return panel ? panel->decorations().group(group) : nullptr;
}

- (NSRect)spl_probeIconSlotForRow:(NSInteger)row {
    const auto panel = [self access];
    const int64_t index = panel ? panel->rows().playlistIndexForRow(row) : -1;
    if (index < 0 || panel->gutter() <= 0 || panel->style() == kDisplayStyleGrid) return NSZeroRect;
    const jl::Rect box = panel->rowBox(row);
    if (panel->style() == kDisplayStyleList) return jl::cg(ListGeometry(panel->rows(), panel->metrics()).iconSlot(box));
    auto source = panel->source();
    if (!source.hasTexts(index)) return NSZeroRect;
    const PaintState state = panel->paintState();
    const RowsTracks tracks = rowsTracks(rowsModel(panel->rows(), state), panel->shownColumns(), state, source);
    return jl::cg(rowsTrack(tracks, state, box, index, source).icon.value_or(jl::Rect{}));
}

#pragma mark - The wheel and drags

- (NSUInteger)probeStatusWheelScrolls {
    return self.probeWheels;
}

- (void)probeSetOptionHeld:(BOOL)held {
    self.optionHeld = @(held);
}

- (SimPlaylistProbeDrag *)probeBeginDrag:(NSIndexSet *)indices {
    const auto panel = [self access];
    if (!panel) return nil;
    const std::optional<PanelDragContent> content = panel->beginDrag(jl::indexSet(indices));
    if (!content) return nil;
    SimPlaylistProbeDrag *drag = [[SimPlaylistProbeDrag alloc] initWithContent:*content];
    if (!drag.firstItem) {
        panel->endDrag();
        return nil;
    }
    [self setValue:@YES forKey:@"dragging"];
    return drag;
}

- (void)probeEndDrag {
    [self setValue:@NO forKey:@"dragging"];
    self.optionHeld = nil;
    if (const auto panel = [self access]) panel->endDrag();
}

#pragma mark - Links and tags

- (const LinkSession &)links {
    static const LinkSession &none = *new LinkSession();
    const auto panel = [self access];
    return panel ? panel->links() : none;
}

- (LinkSession::Hit)linkAt:(NSPoint)point {
    const auto panel = [self access];
    return panel ? panel->links().linkAt(panel->list(), jl::point(point), true) : LinkSession::Hit{};
}

- (NSRange)linkHoverRange {
    const LinkSession &links = self.links;
    return links.hoverPart ? jl::utf16Range(links.hoverText, *links.hoverPart) : NSMakeRange(NSNotFound, 0);
}

- (BOOL)linksLive {
    const auto panel = [self access];
    return panel && panel->linksLive();
}

- (BOOL)linksWaiting {
    const auto panel = [self access];
    return panel && panel->links().waiting(panel->edit());
}

- (BOOL)buttonsDown {
    return NSEvent.pressedMouseButtons != 0;
}

- (void)mouseGone {
    if (const auto panel = [self access]) panel->links().mouseGone(panel->list());
}

- (void)sawPress:(NSEvent *)event {
    if (self.input) self.input->sawInput(InputSeen::Press, jl::modifiers(event.modifierFlags));
}

- (void)firePendingLinkAt:(NSTimeInterval)now {
    if (const auto panel = [self access]) panel->links().timerFired(panel->list(), panel->edit(), now);
}

- (TextPlace)tagPlaceAt:(NSPoint)point {
    const auto panel = [self access];
    return panel ? TagEditSession::placeAt(panel->list(), jl::point(point)) : TextPlace{};
}

- (TextCellPlace)textAt:(const TextPlace &)place {
    const auto panel = [self access];
    return panel ? panel->textAt(place) : TextCellPlace{};
}

- (SimPlaylistTagField *)tagField {
    simplaylist::PanelWindow *window = [self panelWindow];
    return window ? window->tagField() : nil;
}

- (void)closeTagField {
    if (const auto panel = [self access]) panel->closeTagEdit();
}

- (std::optional<std::vector<std::string>>)listTextsOf:(NSInteger)index {
    const auto panel = [self access];
    return panel ? panel->listTexts(index) : std::nullopt;
}

@end

@implementation SimPlaylistPanelController (OpenPathProbe)

- (SimPlaylistPanelList *)playlistView {
    return self.window.list();
}

- (std::optional<PanelAccess>)access {
    if (!self.playlistView.input) return std::nullopt;
    return std::optional<PanelAccess>(std::in_place, *self.input);
}

- (NSString *)probeHostParams {
    return jl::ns(describe(parsePanelHostParams(self.input->configuration())));
}

#pragma mark - The place

- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    return [self.playlistView anchorIndex:outIndex offset:outOffset];
}

- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset {
    const auto panel = [self access];
    const std::optional<PlaylistRef> ref = panel ? panel->playlists().refAt(playlist) : std::nullopt;
    const std::optional<ScrollAnchor> anchor = ref ? panel->session().anchorFor(*ref) : std::nullopt;
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (void)probeDetachFromHost {
    if (const auto panel = [self access]) panel->detach();
}

- (void)probeRemoveScrollers {
    self.window.scroll().hasVerticalScroller = NO;
    self.window.scroll().hasHorizontalScroller = NO;
}

- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset {
    const auto panel = [self access];
    if (panel && index >= 0) panel->apply({(size_t)index, offset});
}

- (void)probeScrollToTop {
    if (const auto panel = [self access]) panel->scrollTo(0);
}

- (void)probeScrollBy:(double)points {
    if (const auto panel = [self access]) panel->scrollTo([self probeScrollY] + points);
}

- (double)probeScrollY {
    return self.window.scroll().contentView.bounds.origin.y;
}

#pragma mark - Covers and work under way

- (BOOL)probeArtPlanStale {
    const auto panel = [self access];
    return panel && panel->covers() && panel->covers()->isPlanStale();
}

- (BOOL)probeArtSizeHolding {
    const auto panel = [self access];
    return panel && panel->covers() && panel->covers()->isSizeHolding();
}

- (BOOL)probeArtRedrawScheduled {
    const auto panel = [self access];
    return panel && panel->covers() && panel->covers()->isRedrawScheduled();
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    *outHeld = NO;
    *outNoArt = NO;
    const auto panel = [self access];
    if (!panel || !panel->covers() || group < 0 || group >= (NSInteger)panel->rows().groupStarts().size()) return;
    const art::PanelCovers::Known known = panel->covers()->known(panel->rows().groupStarts()[(size_t)group]);
    *outHeld = known.held;
    *outNoArt = known.none;
}

- (BOOL)probeEditWorkPending {
    const auto panel = [self access];
    return panel && panel->session().workPending();
}

- (void)probeSetKnobHeld:(BOOL)held {
    self.window.around.knobHeld = held ? std::optional<bool>(true) : std::nullopt;
    if (!held && self.playlistView.input) self.input->scrollHeldChanged(false);
}

- (BOOL)probeKnobWaiting {
    const auto panel = [self access];
    return panel && panel->session().knobWaiting();
}

#pragma mark - What the panel shows

- (NSInteger)fillIndex {
    const auto panel = [self access];
    return panel && panel->columns().locked() ? (NSInteger)*panel->columns().locked() : -1;
}

// From the stored document itself, through the config overlay when it's on, as a panel's next load would read it. Its
// entries are the layout's, hidden ones among them, in order, so the shown column's place in the layout is its entry.
- (double)storedWidthAt:(NSInteger)index {
    const auto panel = [self access];
    if (!panel || index < 0 || index >= (NSInteger)panel->columns().shown().size()) return -1;
    const columns::Columns &layout = panel->columns().layout();
    const size_t place = (size_t)(std::find(layout.begin(), layout.end(), panel->columns().shown()[(size_t)index]) - layout.begin());
    std::string json;
    if (simplaylist_config::readConfigString(simplaylist_config::kColumns, json) != simplaylist_config::ConfigRead::Value) return -1;
    const columns::Parsed stored = columns::parse(json);
    if (!stored.columns || stored.skipped != 0 || stored.columns->size() != layout.size()) return -1;
    return (*stored.columns)[place]->width;
}

- (NSDictionary<NSString *, id> *)probePanelSummary {
    const auto panel = [self access];
    if (!panel) return @{};
    const PanelHostParams &words = panel->words();
    const std::string described = describe(words);
    const size_t firstSpace = described.find(' ');
    const std::string params = std::string("host=") + (words.shell ? "1" : "0") +
                               (firstSpace == std::string::npos ? std::string() : described.substr(firstSpace));
    simplaylist::PanelWindow &window = self.window;
    NSView *root = window.root(), *header = window.part(PanelPart::Header), *band = window.part(PanelPart::Band);
    NSScrollView *scroll = window.scroll();
    BOOL blur = NO;
    for (NSView *subview in root.subviews) {
        if ([subview isKindOfClass:NSVisualEffectView.class]) blur = YES;
    }
    double contentWidth = panel->groupWidth() + panel->gutter();
    for (const columns::ColumnPtr &column : panel->columns().drawn()) contentWidth += column->width;
    const NSInteger fillIndex = [self fillIndex];
    const NSRect frame = scroll.frame;
    const std::optional<PlaylistRef> &current = panel->session().current();
    NSString *stylePin = @"-";
    if (words.style) {
        switch (*words.style) {
            case kDisplayStyleList: stylePin = @"list"; break;
            case kDisplayStyleRows: stylePin = @"rows"; break;
            case kDisplayStyleGrid: stylePin = @"grid"; break;
        }
    }
    const bool hasBand = panel->hasBand();
    const PanelLook look = self.input->look();
    return @{
        @"style_pin": stylePin,
        @"current": current ? jl::ns(current->toString()) : @"",
        @"opens": @(panel->session().counts().opens),
        @"bind_text": jl::ns(words.bindText),
        @"band": hasBand ? @(roleBandStateName(panel->band())) : @"-",
        @"band_h": @(hasBand && !band.hidden ? NSHeight(band.frame) : 0),
        @"band_button": @(hasBand && !band.hidden && !self.input->bandButton().title.empty()),
        @"header_h": @(header.hidden ? 0 : NSHeight(header.frame)),
        @"params": jl::ns(params),
        @"scroll_draws_background": @(scroll.drawsBackground),
        @"header_glass": @(!look.background.fill),
        @"view_glass": @(!window.list().fillsBackground),
        @"blur": @(blur),
        @"header_hidden": @(header.hidden),
        @"header_accent": @((NSInteger)panel->settings().accentMode),
        @"clip_w": @(scroll.contentView.bounds.size.width),
        @"content_w": @(contentWidth),
        @"fill_index": @(fillIndex),
        @"stored_fill_w": @(fillIndex >= 0 ? [self storedWidthAt:fillIndex] : -1),
        @"scroll_x": @(NSMinX(frame)),
        @"scroll_top": @(root.isFlipped ? NSMinY(frame) : NSHeight(root.bounds) - NSMaxY(frame)),
        @"scroll_w": @(NSWidth(frame)),
        @"scroll_h": @(NSHeight(frame)),
    };
}

- (NSDictionary<NSString *, NSNumber *> *)probeResizeColumnBy:(double)points steps:(NSInteger)steps {
    const auto panel = [self access];
    if (!panel) return @{@"column": @(-1)};
    PanelColumns &columns = panel->columns();
    NSInteger column = -1;
    for (NSInteger i = 0; i < (NSInteger)columns.drawn().size() && column < 0; i++) {
        if (i != [self fillIndex]) column = i;
    }
    if (column < 0 || steps <= 0) return @{@"column": @(-1)};
    const double storedBefore = [self storedWidthAt:column];
    const double before = columns.drawn()[(size_t)column]->width;
    HeaderEvents &header = panel->headerEvents();
    for (NSInteger tick = 1; tick <= steps; tick++) {
        header.columnResized((int)column, before + points * (double)tick / (double)steps);
        header.redraw();
    }
    header.columnResizeEnded((int)column);
    return @{
        @"column": @(column),
        @"width_before": @(before),
        @"width_after": @(columns.drawn()[(size_t)column]->width),
        @"stored_before": @(storedBefore),
        @"stored_after": @([self storedWidthAt:column]),
    };
}

- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap {
    NSMutableDictionary<NSNumber *, NSNumber *> *map = [NSMutableDictionary dictionary];
    if (const auto panel = [self access]) {
        for (const auto &[row, position] : panel->columnTexts().queuePositions()) map[@(row)] = @(position);
    }
    return map;
}

- (BOOL)probeFollowsActive {
    const auto panel = [self access];
    return panel && panel->session().followsActive();
}

- (NSInteger)probeShownPlaylistIndex {
    const auto panel = [self access];
    const std::optional<PlaylistRef> current = panel ? panel->session().current() : std::nullopt;
    const size_t index = current ? panel->playlists().indexOf(*current) : SIZE_MAX;
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

#pragma mark - Styles

- (void)probeStylePreviewBegin:(NSInteger)index {
    if (const auto panel = [self access]) panel->beginPreview(index);
}

- (void)probeStylePreviewChoice:(NSInteger)choice {
    if (const auto panel = [self access]) panel->showPreview(choice);
}

- (void)probeStylePreviewEnd:(NSInteger)commitChoice {
    if (const auto panel = [self access]) panel->endPreview(commitChoice >= 0 ? std::optional<int64_t>(commitChoice) : std::nullopt);
}

- (BOOL)probeStylePreviewActive {
    const auto panel = [self access];
    return panel && panel->preview().active();
}

- (NSDictionary<NSString *, NSNumber *> *)probeAppliedLook {
    const auto panel = [self access];
    if (!panel) return @{};
    const SimPlaylistSettings &applied = panel->settings();
    const long size = applied.displayStyle == kDisplayStyleGrid ? applied.gridTileSize : welcomeRowSize(applied.displaySize);
    const int welcome = !panel->preview().active() ? 0 : panel->preview().owner() == StylePreviewOwner::Welcome ? 1 : 2;
    return @{@"style": @((long)panel->style()), @"size": @(size), @"welcome": @(welcome)};
}

- (void)welcomePreviewShow:(const PreviewLook &)look {
    if (const auto panel = [self access]) static_cast<OpenPanel &>(panel->panel()).previewLook(look);
}

- (void)welcomePreviewEndKeeping:(BOOL)keep {
    if (const auto panel = [self access]) static_cast<OpenPanel &>(panel->panel()).endLook(keep);
}

- (NSDictionary<NSString *, id> *)probeKindPin {
    const auto panel = [self access];
    if (!panel) return @{};
    const KindPin &pin = panel->kind();
    return @{
        @"kind": @(kindName(pin.kind)),
        @"from": @(stylePinFromName(pin.from)),
        @"pinned": @(pin.style ? (long)*pin.style : -1L),
        @"style": @((long)panel->settings().displayStyle),
        @"view_style": @((long)panel->style()),
    };
}

#pragma mark - Menus

- (void)probePopTrackMenuAt:(NSInteger)index {
    if (const auto panel = [self access]) panel->showTrackMenu(index);
}

- (NSMenuItem *)styleItem:(NSInteger)choice in:(NSMenu *)menu {
    for (NSMenuItem *item in menu.itemArray) {
        if (NSMenuItem *found = item.submenu ? [self styleItem:choice in:item.submenu] : nil) return found;
        const std::optional<int64_t> is = styleChoiceOf([self.window.openMenu idOf:item]);
        if (is && (choice < 0 || *is == choice)) return item;
    }
    return nil;
}

- (NSInteger)probeStyleMenuHighlight:(NSInteger)choice {
    SimPlaylistPanelMenu *open = self.window.openMenu;
    NSMenu *menu = [self styleItem:-1 in:open.menu].menu;
    if (!menu) return 0;
    NSInteger result = 1;
    if (![self probeStylePreviewActive]) {
        [open menuWillOpen:menu];
        result = 3;
    }
    [open menu:menu willHighlightItem:choice >= 0 ? [self styleItem:choice in:menu] : nil];
    return result;
}

- (BOOL)probeStyleMenuCancelTracking {
    NSMenu *menu = self.window.openMenu.menu;
    [menu cancelTracking];
    return menu != nil;
}

- (BOOL)probeShowsShowInBrowser {
    const auto panel = [self access];
    return panel && panel->commands().mayShowInBrowser() && panel->browserVisible();
}

- (NSMenu *)probeTrackMenu {
    return [self probeTrackMenuAt:0];
}

- (NSMenu *)probeTrackMenuAt:(NSInteger)index {
    const auto panel = [self access];
    return panel ? unshown(panel->trackMenu(index)) : nil;
}

- (void)goToLink:(BrowserLinks::LinkKind)kind value:(NSString *)value atIndex:(NSInteger)index {
    BrowserLinks::Link link;
    link.kind = kind;
    link.value = jl::str(value);
    link.index = index;
    if (const auto panel = [self access]) panel->goTo(link);
}

#pragma mark - Band

- (BOOL)probeSetBandText:(NSString *)text state:(NSString *)state {
    const auto panel = [self access];
    if (!panel || !panel->hasBand()) return NO;
    if (!state) {
        panel->refreshBand();
        return YES;
    }
    const std::optional<RoleBandState> named = roleBandStateNamed(jl::str(state));
    if (!named) return NO;
    panel->showBand(*named, jl::str(text ?: @""));
    return YES;
}

- (BOOL)probeBandShows:(NSString *)text {
    const auto panel = [self access];
    return panel && panel->hasBand() && !self.window.part(PanelPart::Band).hidden && text != nil && panel->bandText() == jl::str(text);
}

#pragma mark - Status

- (SimPlaylistPanelPart *)probeStatusPill {
    const auto panel = [self access];
    return panel && panel->pill().hasContent() ? self.window.part(PanelPart::StatusPill) : nil;
}

- (SimPlaylistStatusPopover *)probeStatusList {
    const auto panel = [self access];
    if (!panel || !panel->statusListOpen()) return nil;
    SimPlaylistStatusPopover *list = self.window.statusList();
    return list.shown ? list : nil;
}

- (status::PanelFacts)probeStatusFacts {
    const auto panel = [self access];
    return panel ? static_cast<OpenPanel &>(panel->panel()).statusFacts(std::nullopt) : status::PanelFacts{};
}

- (NSDictionary<NSString *, id> *)probeStatusSummary {
    NSView *root = self.view;
    SimPlaylistPanelPart *pill = [self probeStatusPill];
    NSScrollView *scroll = self.window.scroll();
    NSClipView *clip = scroll.contentView;
    const NSUInteger pillIndex = pill ? [root.subviews indexOfObject:pill] : NSNotFound;
    const NSUInteger scrollIndex = [root.subviews indexOfObject:scroll];
    const NSRect clipFrame = [root convertRect:clip.frame fromView:scroll];
    const NSRect pillFrame = pill ? pill.frame : NSZeroRect;
    double rightMargin = 0, bottomMargin = 0;
    if (pill) {
        rightMargin = NSMaxX(clipFrame) - NSMaxX(pillFrame);
        bottomMargin = root.isFlipped ? NSMaxY(clipFrame) - NSMaxY(pillFrame) : NSMinY(pillFrame) - NSMinY(clipFrame);
    }
    SimPlaylistStatusPopover *list = [self probeStatusList];
    NSString *progress = list.rows.count > 0 ? list.rows[0].progress : @"";
    const auto panel = [self access];
    return @{
        @"has_pill": @(pill != nil),
        @"pill_views": @(pill ? 1 : 0),
        @"shown": @(pill != nil && !pill.hidden),
        @"visible": @(pill != nil && !pill.isHiddenOrHasHiddenAncestor),
        @"above": @(pillIndex != NSNotFound && scrollIndex != NSNotFound && pillIndex > scrollIndex),
        @"draws": @(pill ? pill.probeDraws : 0),
        @"popover": @(list != nil),
        @"rows": @(list ? (NSInteger)list.rows.count : -1),
        @"stale": @(panel && panel->pill().stale()),
        @"progress": progress ?: @"",
        @"pill_frame": [NSValue valueWithRect:pillFrame],
        @"scroll_frame": [NSValue valueWithRect:scroll.frame],
        @"clip_frame": [NSValue valueWithRect:clipFrame],
        @"clip_bounds": [NSValue valueWithRect:clip.bounds],
        @"doc_frame": [NSValue valueWithRect:clip.documentView ? clip.documentView.frame : NSZeroRect],
        @"right_margin": @(rightMargin),
        @"bottom_margin": @(bottomMargin),
    };
}

#pragma mark - Find

- (SimPlaylistFindBar *)probeFindBar {
    return self.window.findBar();
}

- (BOOL)probeFindReady {
    const auto panel = [self access];
    return panel && panel->find().ready();
}

- (NSInteger)probeFindCount {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->find().model().count() : 0;
}

- (NSInteger)probeFindPosition {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->find().model().position() : 0;
}

- (NSInteger)probeFindCurrent {
    const auto panel = [self access];
    return panel ? (NSInteger)panel->find().model().current() : -1;
}

#pragma mark - The header's sort

- (NSInteger)probeSortColumnKind:(NSString **)outKind pattern:(NSString **)outPattern {
    *outKind = nil;
    *outPattern = nil;
    const auto panel = [self access];
    if (!panel) return -1;
    const columns::Columns &columns = panel->columns().drawn();
    const auto find = [&](const char *wanted) -> NSInteger {
        for (size_t i = 0; i < columns.size(); i++) {
            if ((!wanted || columns[i]->id() == wanted) && panel->columnSorts(*columns[i])) return (NSInteger)i;
        }
        return -1;
    };
    NSInteger chosen = find("builtin.title");
    if (chosen < 0) chosen = find("builtin.artist");
    if (chosen < 0) chosen = find(nullptr);
    if (chosen < 0) return -1;
    const columns::Column &column = *columns[(size_t)chosen];
    constexpr std::string_view builtin = "builtin.", provider = "sdk.";
    *outKind = column.id().starts_with(builtin)    ? jl::ns(column.id().substr(builtin.size()))
               : column.id().starts_with(provider) ? @"provider"
                                                   : @"custom";
    *outPattern = jl::ns(*panel->sortPattern(column));
    return chosen;
}

- (NSInteger)probeUnsortableColumn {
    const auto panel = [self access];
    if (!panel) return -1;
    const columns::Columns &columns = panel->columns().drawn();
    for (size_t i = 0; i < columns.size(); i++) {
        if (!panel->columnSorts(*columns[i])) return (NSInteger)i;
    }
    return -1;
}

- (BOOL)probeClickHeaderColumn:(NSInteger)index clickCount:(NSInteger)clickCount travel:(double)travel {
    const auto panel = [self access];
    NSView *bar = self.window.part(PanelPart::Header);
    NSWindow *window = bar.window;
    const NSRect cell = panel ? jl::cg(panel->header().rectOf((int)index)) : NSZeroRect;
    if (!window || bar.hidden || NSIsEmptyRect(cell)) return NO;
    const NSPoint down = [bar convertPoint:NSMakePoint(NSMidX(cell), NSMidY(cell)) toView:nil];
    const NSPoint up = NSMakePoint(down.x + travel, down.y);
    NSEvent * (^event)(NSEventType, NSPoint) = ^NSEvent *(NSEventType type, NSPoint at) {
        return [NSEvent mouseEventWithType:type
                                  location:at
                             modifierFlags:0
                                 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:window.windowNumber
                                   context:nil
                               eventNumber:0
                                clickCount:clickCount
                                  pressure:1.0];
    };
    [bar mouseDown:event(NSEventTypeLeftMouseDown, down)];
    if (travel != 0) [bar mouseDragged:event(NSEventTypeLeftMouseDragged, up)];
    [bar mouseUp:event(NSEventTypeLeftMouseUp, up)];
    return YES;
}

- (NSArray<NSMenuItem *> *)probeSortMenuItemsForColumn:(NSInteger)index {
    const auto panel = [self access];
    NSMenu *menu = panel ? unshown(panel->columnMenu((int)index)) : nil;
    SimPlaylistPanelMenu *made = menu ? objc_getAssociatedObject(menu, &kMadeBy) : nil;
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) {
        const int is = [made idOf:item];
        if (is != kSortAscendingId && is != kSortDescendingId && is != kUndoSortId) continue;
        objc_setAssociatedObject(item, &kMadeBy, made, OBJC_ASSOCIATION_RETAIN);
        [items addObject:item];
    }
    return items;
}

- (NSString *)probeSortKeyOfColumn:(NSInteger)index {
    const auto panel = [self access];
    if (!panel || index < 0 || index >= (NSInteger)panel->columns().drawn().size()) return nil;
    const columns::Column &column = *panel->columns().drawn()[(size_t)index];
    return jl::ns(HeaderColumn{.id = column.id(), .name = column.name}.sortKey());
}

- (NSString *)probeSortMark {
    const auto panel = [self access];
    if (!panel || !panel->sortMark()) return nil;
    const SortMark &mark = *panel->sortMark();
    return [NSString stringWithFormat:@"column=%s descending=%d undo=%d", mark.columnId.c_str(), mark.descending ? 1 : 0,
                                      mark.madeUndoPoint ? 1 : 0];
}

- (NSString *)probeSortIndicator {
    const auto panel = [self access];
    if (!panel || panel->header().state().sortId.empty()) return nil;
    return [NSString stringWithFormat:@"%@ %d", jl::ns(panel->header().state().sortId), panel->header().state().sortDescending ? 1 : 0];
}

- (BOOL)probeSortRunning {
    const auto panel = [self access];
    return panel && panel->commands().columnSortRunning();
}

- (void)probeSortByPattern:(NSString *)pattern {
    if (const auto panel = [self access]) panel->commands().sortPattern(jl::str(pattern), false);
}

- (void)probeReverse {
    if (const auto panel = [self access]) panel->commands().reverse(false);
}

- (NSInteger)probeOwnWindows {
    const auto panel = [self access];
    return panel ? panel->session().counts().ownWindows : 0;
}

@end

#endif  // SIMPLAYLIST_PROBE
