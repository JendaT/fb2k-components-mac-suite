//
//  SimPlaylistColumnsController.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistColumnsController.h.
//

#import "SimPlaylistColumnsController.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/ConfigHelper.h"
#include "../Core/ShutdownGate.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Integration/HostServices.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "Bridge.h"
#include "simplaylist/PanelColumns.h"
#include "simplaylist/fb2k/ColumnTexts.h"

#include <algorithm>
#include <optional>
#include <string>
#include <vector>

// Their Preferences page.
static const GUID guid_simplaylist_custom_columns =
    { 0x7b8e1c32, 0x4a6d, 0x5e43, { 0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b } };

static NSArray<NSString *> *stringsOf(const std::optional<ColumnTexts::Texts> &texts) {
    if (!texts) return nil;
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:texts->size()];
    for (const std::string &text : *texts) [out addObject:jl::ns(text)];
    return out;
}

@interface SimPlaylistColumnsController ()
- (void)takeColumns;
- (void)takeRowsColumns;
- (ColumnDefinition *)shownColumn:(const columns::ColumnPtr &)column;
@end

namespace {

// What core's columns ask of the header and the list.
struct JL_HIDDEN ColumnsHost final : PanelColumns::Host {
    __unsafe_unretained SimPlaylistColumnsController *owner = nil;  // which has this
    __weak id<SimPlaylistColumnsHost> panel = nil;
    // The panel's views. Neither holds the owner strongly, so there is no cycle.
    SimPlaylistHeaderBar *bar = nil;
    SimPlaylistView *view = nil;
    NSScrollView *scroll = nil;

    void columnsSet() override { [owner takeColumns]; }
    void columnsChanged() override { [panel columnsControllerDidChangeColumns:owner]; }
    void rowsColumnsSet() override { [owner takeRowsColumns]; }
    std::vector<HeaderSortItem> sortItems(const columns::ColumnPtr &column) override {
        id<SimPlaylistColumnsHost> host = panel;
        if (!host) return {};
        return [host columnsController:owner sortStateForColumn:[owner shownColumn:column]];
    }
    void sortBy(const columns::ColumnPtr &column, std::optional<bool> descending) override {
        [panel columnsController:owner sortByColumn:[owner shownColumn:column] direction:descending ? @((BOOL)*descending) : nil];
    }
    void undoSort() override { [panel columnsControllerUndoSort:owner]; }
    void editCustomColumns() override {
        simplaylist::runGuarded("Opening custom columns preferences", [] {
            auto control = ui_control::get();
            if (control.is_valid()) control->show_preferences(guid_simplaylist_custom_columns);
        });
    }

    void showColumns() override;
    void showGroupColumn(double width) override {
        bar.groupColumnWidth = width;
        view.groupColumnWidth = width;
    }
    bool drawsRows() override { return view.drawsRowsColumns; }
    double visibleWidth() override { return scroll.contentView.bounds.size.width; }
    double gutterWidth() override { return view.decorationGutterWidth; }
    double scale() override {
        CGFloat scale = scroll.window.backingScaleFactor;
        if (!(scale > 0)) scale = NSScreen.mainScreen.backingScaleFactor;
        return scale > 0 ? scale : 2;
    }
    double scrolledTo() override { return scroll.contentView.bounds.origin.x; }
    void scrollTo(double x) override {
        NSClipView *clip = scroll.contentView;
        NSRect bounds = clip.bounds;
        bounds.origin.x = x;
        // The vertical position as it is. The bounds notification moves the header with it (-scrollViewDidScroll:).
        [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
        [scroll reflectScrolledClipView:clip];
    }
    void redrawList() override { [view reloadData]; }
    void redrawHeader() override { [bar setNeedsDisplay:YES]; }
    void documentMayHaveMoved() override { [view updateDocumentSize]; }
};

}  // namespace

@implementation SimPlaylistColumnsController {
    ColumnsHost _around;
    std::optional<PanelColumns> _core;
    std::optional<ColumnTexts> _texts;
    // The header sort's chevron (P9-7), for a bar attached after it was set: the column's sort key, nil for none.
    NSString *_sortIndicatorKey;
    BOOL _sortIndicatorDescending;
}

- (instancetype)initWithHost:(id<SimPlaylistColumnsHost>)host forceFill:(BOOL)forceFill {
    self = [super init];
    if (self) {
        _around.owner = self;
        _around.panel = host;
        __weak SimPlaylistColumnsController *weakSelf = self;
        _texts.emplace(
            [weakSelf]() -> std::optional<size_t> {
                SimPlaylistColumnsController *controller = weakSelf;
                id<SimPlaylistColumnsHost> panel = controller ? controller->_around.panel : nil;
                const NSInteger current = panel ? [panel columnsControllerCurrentPlaylist:controller] : -1;
                return current < 0 ? std::nullopt : std::optional<size_t>((size_t)current);
            },
            [](size_t playlist) { return simplaylist::playlistRoleOfIndex(playlist); });
        // Its notices come from this object, as those that are posted here by name.
        _core.emplace(_around,
                      PanelColumns::Parts{simplaylist::columnStore(), simplaylist::hostSettings(), simplaylistNotices(),
                                          simplaylist::hostExecutor(), simplaylist::hostQuitGate(), jl::simplaylist::runGuarded,
                                          (__bridge const void *)self},
                      (bool)forceFill);
        _core->load();
    }
    return self;
}

- (void)dealloc {
    // Before what it asks, as it may still have a width to store.
    _core.reset();
}

- (void)attachHeaderBar:(SimPlaylistHeaderBar *)bar
                   view:(SimPlaylistView *)view
             scrollView:(NSScrollView *)scrollView {
    _around.bar = bar;
    _around.view = view;
    _around.scroll = scrollView;
    bar.delegate = self;
    bar.sortIndicatorIdentifier = _sortIndicatorKey;
    bar.sortIndicatorDescending = _sortIndicatorDescending;
    _core->attach();
}

#pragma mark - What the panel shows

// The Mac's objects over core's: a column that stays keeps its own.
- (void)takeColumns {
    _columns = columnDefinitions(_core->shown(), _columns);
    _texts->setColumns(_core->shown());
}

- (void)takeRowsColumns {
    _texts->setRowsColumns(*_core->rows());
    _around.view.rowsColumns = columnDefinitions(*_core->rows());
}

- (ColumnDefinition *)shownColumn:(const columns::ColumnPtr &)column {
    return columnDefinitions({column}, _columns).firstObject;
}

// One list for both, and the stored columns' own where no copy fills.
void ColumnsHost::showColumns() {
    PanelColumns &core = *owner->_core;
    NSArray<ColumnDefinition *> *drawn = core.locked() ? columnDefinitions(core.drawn(), owner->_columns) : owner->_columns;
    bar.columns = drawn;
    view.columns = drawn;
    bar.lockedColumnIndex = core.locked() ? (NSInteger)*core.locked() : -1;
}

- (void)refit { _core->refit(); }
- (void)refitIfClipWidthChanged { _core->refitIfWidthChanged(); }
- (void)loadRowsColumnsReadOnly:(BOOL)readOnly { _core->loadRows(readOnly); }

- (nullable NSArray<NSString *> *)valuesForIndex:(NSInteger)index inPlaylist:(t_size)playlist queueStyle:(NSInteger)style {
    return stringsOf(_texts->list(playlist, index, style));
}

- (nullable NSArray<NSString *> *)rowsTextForIndex:(NSInteger)index inPlaylist:(t_size)playlist queueStyle:(NSInteger)style {
    return stringsOf(_texts->rows(playlist, index, style));
}

- (void)invalidateQueueMap {
    _texts->queueChanged();
    [_around.view queuePositionsChanged];
}

- (void)setSortIndicatorColumnIdentifier:(NSString *)identifier descending:(BOOL)descending {
    _sortIndicatorKey = [identifier copy];
    _sortIndicatorDescending = descending;
    _around.bar.sortIndicatorIdentifier = _sortIndicatorKey;
    _around.bar.sortIndicatorDescending = descending;
}

#pragma mark - Group column

- (void)applyStoredGroupColumnWidth { _core->showStoredGroupWidth(); }
- (void)setGroupColumnHidden:(BOOL)hidden { _core->setGroupHidden(hidden); }
- (void)setGroupColumnHiddenDeferringPost:(BOOL)hidden { _core->setGroupHidden(hidden, true); }
- (void)storeGroupColumnGestureForQuit { _core->storeGroupGestureForQuit(); }
- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth { _core->groupScrolled(newWidth); }

#pragma mark - Display Style preview

- (void)holdColumnWidthsForPreview { _core->holdWidths(); }
- (BOOL)restoreColumnWidthsForPreview { return _core->restoreWidths(); }
- (void)releaseColumnWidthsForPreview { _core->releaseHolds(); }
- (void)holdHorizontalOriginForPreview { _core->holdScroll(); }
- (void)restoreHorizontalOriginForPreview { _core->restoreScroll(); }
- (void)notePreviewStepLanded { _core->noteStepLanded(); }
- (void)holdPreviewAgainIfMovedInList:(BOOL)inList { _core->holdAgainIfMoved(inList); }

#pragma mark - SimPlaylistHeaderBarDelegate

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth {
    _core->columnResized((int)columnIndex, newWidth);
}
// Never swap the header's array here (SimPlaylistHeaderBar.h).
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex { _core->columnResizeEnded(); }
- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    _core->columnMoved((int)fromIndex, (int)toIndex);
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex { _core->clicked((int)columnIndex); }
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth { _core->groupResized(newWidth); }
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth { _core->groupResizeEnded(); }

#pragma mark - Menus

static NSMenu *headerMenu(const std::vector<jl::MenuItem> &items, std::function<void(int)> chosen) {
    NSMenu *menu = jl::menu(items, std::move(chosen));
    menu.title = @"Columns";
    // The host's undo, which the item stands for.
    [menu itemWithTag:kUndoSortId].keyEquivalent = @"z";
    return menu;
}

- (NSArray<NSMenuItem *> *)sortMenuItemsForColumn:(NSInteger)columnIndex {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return @[];
    const columns::ColumnPtr column = _core->shown()[(size_t)columnIndex];
    __weak SimPlaylistColumnsController *weakSelf = self;
    NSMenu *menu = headerMenu(sortMenu(_around.sortItems(column)), [weakSelf, column](int id) {
        if (SimPlaylistColumnsController *controller = weakSelf) controller->_core->sortChosen(column, id);
    });
    NSArray<NSMenuItem *> *items = menu.itemArray;
    [menu removeAllItems];
    return items;
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuForColumn:(NSInteger)columnIndex atScreenPoint:(NSPoint)screenPoint {
    __weak SimPlaylistColumnsController *weakSelf = self;
    NSMenu *menu = headerMenu(_core->menu((int)columnIndex, {}), [weakSelf](int id) {
        if (SimPlaylistColumnsController *controller = weakSelf) controller->_core->menuChosen(id);
    });
    // The panel's own submenu, which previews what the pointer rests on.
    if (NSMenuItem *style = [_around.panel columnsControllerDisplayStyleItem:self]) {
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItem:style];
    }
    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistColumnsController (OpenPathProbe)

- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap {
    NSMutableDictionary<NSNumber *, NSNumber *> *map = [NSMutableDictionary dictionary];
    for (const auto &[row, position] : _texts->queuePositions()) map[@(row)] = @(position);
    return map;
}

- (void)probeDetachFromHost {
    _core->stopListening();
}

// The fitter's fill column, the one the header locks. -1 where the fitter's forceFill is NO, so no column fills the
// width: a classic panel, where the panels trial prints fill_index=-1 and stored_fill_w=-1. A shell panel's fitter is
// forced, so it prints its fill column and that column's stored width. -1 too for no columns.
- (NSInteger)probeFillIndex {
    return _core->locked() ? (NSInteger)*_core->locked() : -1;
}

// From the stored document itself, through the config overlay when it's on, as a panel's next load would read it. Its
// entries are the layout's, hidden ones among them, in order, so the shown column's place in the layout is its entry.
- (double)probeStoredWidthAt:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_columns.count) return -1;
    const columns::Columns &layout = _core->layout();
    const size_t place = (size_t)(std::find(layout.begin(), layout.end(), _core->shown()[(size_t)index]) - layout.begin());
    std::string json;
    if (simplaylist_config::readConfigString(simplaylist_config::kColumns, json) != simplaylist_config::ConfigRead::Value) {
        return -1;
    }
    const columns::Parsed stored = columns::parse(json);
    if (!stored.columns || stored.skipped != 0 || stored.columns->size() != layout.size()) return -1;
    return (*stored.columns)[place]->width;
}

@end
#endif  // SIMPLAYLIST_PROBE
