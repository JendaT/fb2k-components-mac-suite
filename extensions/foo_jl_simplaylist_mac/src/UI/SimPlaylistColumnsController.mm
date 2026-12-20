//
//  SimPlaylistColumnsController.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistColumnsController.h. Moved from SimPlaylistController.
//

#import "SimPlaylistColumnsController.h"
#import "SimPlaylistHeaderSortMenu.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/ColumnFitter.h"
#import "../Core/ColumnMigration.h"
#import "../Core/ConfigHelper.h"
#include "../Core/GroupColumnShown.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#include "../Core/StylePreview.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/TitleFormatHelper.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SimPlaylistSettingsLoader.h"

#include <iterator>
#include <string>
#include <unordered_map>
#include <vector>

// Ctrl+scroll has no end event, and a mouse wheel has no phases: the gesture has ended
// when the ticks have stopped for this long.
static const NSTimeInterval kGroupColumnScrollEndDelay = 0.3;

// The Rows style's text block, the first of what -rowsTextForIndex: answers. The brackets leave a missing artist empty
// rather than "?".
static const char *const kRowsTextPatterns[] = {"%title%", "[%artist%]"};

// Whether Rows draws both lists alike, so a reload that found the same set redraws nothing.
static BOOL rowsDrawAlike(NSArray<ColumnDefinition *> *a, NSArray<ColumnDefinition *> *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i].identifier ?: @"" isEqualToString:b[i].identifier ?: @""] || ![a[i].pattern isEqualToString:b[i].pattern] ||
            a[i].width != b[i].width || a[i].alignment != b[i].alignment) {
            return NO;
        }
    }
    return YES;
}

@interface SimPlaylistColumnsController () {
    __weak id<SimPlaylistColumnsHost> _host;
    // The panel's views. Neither holds this object strongly, so there is no cycle.
    SimPlaylistHeaderBar *_headerBar;
    SimPlaylistView *_playlistView;
    NSScrollView *_scrollView;
    // Pre-compiled title format scripts for columns (rebuilt when columns change)
    std::vector<titleformat_object::ptr> _compiledColumnScripts;
    // The Rows style's text scripts (p6-design Y5, K3): kRowsTextPatterns', then one for each of rowsColumns (null for the
    // queue position), compiled on first use and dropped whenever that set changes. Empty until then.
    std::vector<titleformat_object::ptr> _rowsTextScripts;
    // rowsColumns is from a load that only read (-loadRowsColumnsReadOnly:): the copy and the repair it left out are owed.
    BOOL _rowsLoadOnlyRead;
    // The clip view width the last fit used.
    CGFloat _fittedClipWidth;
    // Fits the columns, and holds the list the header and the view draw. forceFill NO (classic): that list is _columns
    // itself. Forced (a shell panel): _columns with the fill column swapped for a copy whose width is never stored.
    ColumnFitter *_fitter;
    // What the last load said: a failed read mustn't let the fallback overwrite the real
    // layout. The next load that reads it says otherwise.
    BOOL _layoutPersistable;
    // The group column's rules (Core/GroupColumnShown.h): whether the style hides it, and whether a header drag or
    // a Ctrl+scroll has moved it and hasn't ended, so the view holds a width that isn't stored yet.
    simplaylist::GroupColumnShown _groupColumn;
    // A Display Style preview's hold of List's horizontal scroll (-holdHorizontalOriginForPreview), and in the welcome
    // sheet's session where its last step left it (-notePreviewStepLanded).
    simplaylist::PreviewOriginHold _previewOrigin;
    // The header sort's chevron (P9-7), for a bar attached after it was set: the column's sort key, nil for none.
    NSString *_sortIndicatorKey;
    BOOL _sortIndicatorDescending;
}
// The stored layout, with any hidden columns in their places. It and columns share their
// objects, so a width set through one is in the other.
@property (nonatomic, strong) NSArray<ColumnDefinition *> *layout;
// What the panel shows, which is what the header's and the view's indices mean.
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;
// What Rows shows, nil until a panel goes to Rows. Its stored layout isn't kept: a panel never saves it but for a repair.
@property (nonatomic, copy, nullable) NSArray<ColumnDefinition *> *rowsColumns;
@property (nonatomic, strong) NSArray<ColumnDefinition *> *availableColumnTemplates;  // Combined hardcoded + SDK columns
@property (nonatomic, strong) NSDictionary<NSNumber *, NSNumber *> *queuePositionMap;  // item_index → 1-based queue position
@end

@implementation SimPlaylistColumnsController

- (instancetype)initWithHost:(id<SimPlaylistColumnsHost>)host forceFill:(BOOL)forceFill {
    self = [super init];
    if (self) {
        _host = host;
        // Before the first load, so its -applyColumns: and every fit after it see forceFill.
        _fitter = [[ColumnFitter alloc] initWithForceFill:forceFill];
        [self reloadColumnsFromConfig];
    }
    return self;
}

- (void)attachHeaderBar:(SimPlaylistHeaderBar *)bar
                   view:(SimPlaylistView *)view
             scrollView:(NSScrollView *)scrollView {
    _headerBar = bar;
    _playlistView = view;
    _scrollView = scrollView;
    bar.delegate = self;
    bar.sortIndicatorIdentifier = _sortIndicatorKey;
    bar.sortIndicatorDescending = _sortIndicatorDescending;
    [self showColumns];
    // First values: the panel fits its columns at the end of -loadView. 0 if the style has hidden the column already.
    const CGFloat groupColumnWidth = _groupColumn.widthFor(simplaylist::loadGroupColumnWidth());
    bar.groupColumnWidth = groupColumnWidth;
    view.groupColumnWidth = groupColumnWidth;

    // Observe custom-column catalogue changes (add / remove / rename). Until
    // this existed the editor posted to nobody, so a new or renamed column was
    // invisible until foobar2000 restarted.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleColumnsChanged:)
                                                 name:SimPlaylistColumnsChangedNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// The custom-column catalogue changed, in the Custom Columns preferences page, or another
// panel edited the layout or the group column width, or the Columns page either set. The
// poster already holds what it just saved. Stored widths were fitted to the panel that saved
// them, and -applyColumns:reason:persist: fits them to this one.
//
// Re-reading the layout makes an edit or a deletion take effect at once, and it means this
// panel's next write can't put back a layout it never saw. Columns link to the catalogue by
// id, so nothing else has to follow an edit.
- (void)handleColumnsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Column change", ^{
        if (notification.object == self) return;

        [self applyStoredGroupColumnWidth];
        if (SimPlaylistColumnsChangedIn(notification, SimPlaylistColumnsChangedList)) [self reloadColumnsFromConfig];
        if (_rowsColumns && SimPlaylistColumnsChangedIn(notification, SimPlaylistColumnsChangedRows)) {
            [self reloadRowsColumnsReadOnly:NO];
        }
    });
}

// The fitter takes _columns, and the header and the view get what it shows, by the same indices. The header's lock
// is the fitter's fill column, -1 for none.
- (void)showColumns {
    [_fitter setColumns:_columns];
    _headerBar.columns = _fitter.displayColumns;
    _playlistView.columns = _fitter.displayColumns;
    _headerBar.lockedColumnIndex = _fitter.fillIndex;
}

// Device pixels per point, for the fitter's floor: the window's, else the main screen's, else 2.
- (CGFloat)backingScale {
    CGFloat scale = _scrollView.window.backingScaleFactor;
    if (!(scale > 0)) scale = NSScreen.mainScreen.backingScaleFactor;
    return scale > 0 ? scale : 2;
}

// The room the columns have in a clip view this wide: the clip view rather than the scroll view, which also holds a
// legacy scroller, and less the gutter too: columns start after both the group column and the gutter.
- (CGFloat)columnRoomInClipWidth:(CGFloat)clipWidth {
    return clipWidth - _playlistView.groupColumnWidth - _playlistView.decorationGutterWidth;
}

- (BOOL)fitColumns {
    if (!_scrollView) return NO;
    _fittedClipWidth = _scrollView.contentView.bounds.size.width;
    return [_fitter fitToWidth:[self columnRoomInClipWidth:_fittedClipWidth] scale:[self backingScale]];
}

- (void)refit {
    if ([self fitColumns]) {
        [_playlistView reloadData];
        [_headerBar setNeedsDisplay:YES];
    } else {
        // No redraw due, but the document follows: left wider than a narrower clip view, it
        // gets a horizontal scrollbar with that little to scroll. It redraws itself if its size changed.
        [_playlistView updateDocumentSize];
    }
}

- (void)refitIfClipWidthChanged {
    if (_scrollView.contentView.bounds.size.width != _fittedClipWidth) {
        [self refit];
    }
}

- (void)holdColumnWidthsForPreview {
    if (!_scrollView) return;
    [_fitter holdWidthsAtRoom:[self columnRoomInClipWidth:_scrollView.contentView.bounds.size.width]];
}

- (BOOL)restoreColumnWidthsForPreview {
    if (!_scrollView) return NO;
    const CGFloat clipWidth = _scrollView.contentView.bounds.size.width;
    if (![_fitter restoreHeldWidthsAtRoom:[self columnRoomInClipWidth:clipWidth]]) return NO;
    // The widths are this room's again, as fitted to this clip.
    _fittedClipWidth = clipWidth;
    // Unconditional, as after a fit that moved them: the document's width follows.
    [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];
    return YES;
}

- (void)releaseColumnWidthsForPreview {
    [_fitter releaseHeldWidths];
    _previewOrigin.release();
}

- (void)holdHorizontalOriginForPreview {
    if (!_scrollView) return;
    _previewOrigin.hold(_scrollView.contentView.bounds.origin.x);
}

- (void)restoreHorizontalOriginForPreview {
    if (!_previewOrigin.held() || !_scrollView) return;
    const CGFloat held = (CGFloat)*_previewOrigin.held();
    NSClipView *clip = _scrollView.contentView;
    NSRect bounds = clip.bounds;
    if (bounds.origin.x == held) return;
    bounds.origin.x = held;
    // The vertical position as it is. The bounds notification moves the header with it (-scrollViewDidScroll:).
    [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
    [_scrollView reflectScrolledClipView:clip];
}

- (void)notePreviewStepLanded {
    if (!_scrollView) return;
    [_fitter noteHeldStepAtRoom:[self columnRoomInClipWidth:_scrollView.contentView.bounds.size.width]];
    _previewOrigin.landed(_scrollView.contentView.bounds.origin.x);
}

- (void)holdPreviewAgainIfMovedInList:(BOOL)inList {
    if (!_scrollView) return;
    [_fitter holdAgainIfMovedAtRoom:[self columnRoomInClipWidth:_scrollView.contentView.bounds.size.width]];
    _previewOrigin.follow(_scrollView.contentView.bounds.origin.x, inList);
}

// The one path for a change to the column set or order, from a user's edit, another
// panel, the editor or a repair. Widths alone change through -headerBar:didResizeColumn:
// instead, which runs per mouse move and needs none of this.
- (void)applyColumns:(NSArray<ColumnDefinition *> *)layout reason:(const char *)reason persist:(BOOL)persist {
    _layout = layout;
    _columns = [ColumnDefinition shownColumns:layout];
    [self recompileColumnScripts];

    [self showColumns];
    [self fitColumns];
    // Even with no stretch column: the document's width has to follow. Rows draws none of these and is as wide as the clip.
    if (!_playlistView.drawsRowsColumns) [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];
    // Cached strings are keyed by column position; the set just changed.
    [_host columnsControllerDidChangeColumns:self];

    if (persist) {
        [self persistLayoutWithReason:reason];
    }
}

// Every write of the visible column layout goes through here, then the store's single
// entry point.
- (void)persistLayoutWithReason:(const char *)reason {
    if (!_layoutPersistable) {
        FB2K_console_formatter() << "[SimPlaylist] Column layout not saved (" << reason
                                 << "): the stored one couldn't be read or kept, and this is a fallback";
        return;
    }
    [ColumnDefinition persistColumns:_layout ofSet:ColumnSetList reason:reason];
}

// After a user's edit, so other panels pick the change up. Repair writes don't post:
// they run inside -handleColumnsChanged:, and posting there would make two panels
// ping-pong whenever a write is refused. A panel's header edits List's columns alone.
- (void)notifyPanels {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:SimPlaylistColumnsChangedNotification
                      object:self
                    userInfo:@{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedList}];
}

#pragma mark - Rows' columns

- (void)loadRowsColumnsReadOnly:(BOOL)readOnly {
    if (_rowsColumns && (readOnly || !_rowsLoadOnlyRead)) return;
    [self reloadRowsColumnsReadOnly:readOnly];
}

// As -reloadColumnsFromConfig: the repairs a load reports are saved once, here, and a reload that couldn't read the layout
// changes nothing. No panel edits this set, so nothing else of the load is kept.
- (void)reloadRowsColumnsReadOnly:(BOOL)readOnly {
    ColumnLayoutLoad *load = [ColumnDefinition loadColumnsOfSet:ColumnSetRows readOnly:readOnly];
    if (_rowsColumns && !load.replacesLiveLayout) return;

    _rowsLoadOnlyRead = readOnly;
    if (load.needsPersist && load.persistable) {
        [ColumnDefinition persistColumns:load.columns ofSet:ColumnSetRows reason:"Rows column layout repair"];
    }
    NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:load.columns];
    if (_rowsColumns && rowsDrawAlike(_rowsColumns, shown)) return;
    _rowsColumns = [shown copy];
    _rowsTextScripts.clear();
    _playlistView.rowsColumns = _rowsColumns;
}

#pragma mark - Row values

- (NSDictionary<NSNumber *, NSNumber *> *)buildQueuePositionMap {
    NSInteger current = [_host columnsControllerCurrentPlaylist:self];
    if (current < 0) return @{};
    auto pm = playlist_manager::get();
    t_size queueCount = pm->queue_get_count();
    if (queueCount == 0) return @{};

    pfc::list_t<t_playback_queue_item> queueItems;
    pm->queue_get_contents(queueItems);

    NSMutableDictionary<NSNumber *, NSNumber *> *map = [NSMutableDictionary dictionaryWithCapacity:queueCount];
    t_size currentPlaylist = (t_size)current;
    bool byHandle = false;
    for (t_size i = 0; i < queueItems.get_count(); i++) {
        const auto& item = queueItems[i];
        if (item.m_playlist == currentPlaylist) {
            // 1-based position; if same item queued multiple times, show first position
            NSNumber *key = @(item.m_item);
            if (!map[key]) {
                map[key] = @(i + 1);
            }
        } else if (item.m_playlist == pfc_infinite) {
            byHandle = true;
        }
    }
    // D223: in Browser and Now Playing, Q queues the tracks themselves, so a handle entry names every row with that
    // track. Only with Browsing on (the role is none in mode 0, with nothing read) and an entry by handle in the queue.
    if (byHandle && simplaylist::playlistRoleOfIndex(currentPlaylist) != simplaylist::PlaylistRole::None) {
        [self addHandleEntries:queueItems toQueueMap:map inPlaylist:currentPlaylist];
    }
    return map;
}

// The queue's entries by handle, each track's first one, on every row of the playlist that holds it, where no entry
// before it named the row already. One walk of the playlist's handles, with no reference taken. Marks queue_map.
- (void)addHandleEntries:(const pfc::list_t<t_playback_queue_item> &)queueItems
              toQueueMap:(NSMutableDictionary<NSNumber *, NSNumber *> *)map
              inPlaylist:(t_size)playlist {
    std::unordered_map<const metadb_handle *, size_t> firstPosition;
    for (t_size i = 0; i < queueItems.get_count(); i++) {
        const auto &item = queueItems[i];
        if (item.m_playlist == pfc_infinite && item.m_handle.is_valid()) firstPosition.emplace(item.m_handle.get_ptr(), i + 1);
    }
    if (firstPosition.empty()) return;
    size_t matched = 0;
    playlist_manager::get()->playlist_enum_items(playlist, [&](size_t index, const metadb_handle_ptr &handle, bool) {
        const auto found = firstPosition.find(handle.get_ptr());
        if (found == firstPosition.end()) return true;
        NSNumber *key = @(index);
        NSNumber *had = map[key];
        if (!had || had.unsignedLongValue > found->second) map[key] = @(found->second);
        matched++;
        return true;
    }, pfc::bit_array_true());
    SPL_MARK(queue_map, (int32_t)firstPosition.size(), (int32_t)matched, (int32_t)playlist);
}

- (void)recompileColumnScripts {
    _compiledColumnScripts.clear();
    _compiledColumnScripts.reserve(_columns.count);
    for (ColumnDefinition *col in _columns) {
        if (col.kind == ColumnKindQueuePosition) {
            // Push a dummy script — queue values are resolved via SDK, not title format
            _compiledColumnScripts.push_back(nullptr);
        } else {
            _compiledColumnScripts.push_back(
                simplaylist::TitleFormatHelper::compile([col.pattern UTF8String])
            );
        }
    }
    // Rebuild queue map if we now have (or lost) a queue column
    _queuePositionMap = nil;
}

// A row's queue position as both styles show it, "" for a track not queued. Builds the map on first use.
- (NSString *)queueTextForIndex:(NSInteger)playlistIndex queueStyle:(NSInteger)queueStyle {
    if (!_queuePositionMap) _queuePositionMap = [self buildQueuePositionMap];
    NSNumber *queuePos = _queuePositionMap[@(playlistIndex)];
    if (!queuePos) return @"";
    return [NSString stringWithFormat:queueStyle == 0 ? @"[%@]" : @"%@", queuePos];
}

// A script's text for a row. nil on invalid UTF-8 in tags would throw in addObject: on every redraw of the row, an
// effective crash loop from one corrupt file: "" instead.
static NSString *formattedText(t_size playlist, NSInteger index, const titleformat_object::ptr &script) {
    const std::string value = simplaylist::TitleFormatHelper::formatWithPlaylistContext(playlist, index, script);
    return [NSString stringWithUTF8String:value.c_str()] ?: @"";
}

- (nullable NSArray<NSString *> *)valuesForIndex:(NSInteger)playlistIndex inPlaylist:(t_size)activePlaylist queueStyle:(NSInteger)queueStyle {
    auto pm = playlist_manager::get();

    // Check if playlistIndex is within valid range
    t_size playlistItemCount = pm->playlist_get_item_count(activePlaylist);
    if (playlistIndex < 0 || (t_size)playlistIndex >= playlistItemCount) {
        return nil;
    }

    // Format column values using pre-compiled scripts
    NSMutableArray<NSString *> *columnValues = [NSMutableArray arrayWithCapacity:_compiledColumnScripts.size()];
    for (size_t i = 0; i < _compiledColumnScripts.size(); i++) {
        if (!_compiledColumnScripts[i].is_valid()) {
            // Queue position sentinel — resolve from queue map
            [columnValues addObject:[self queueTextForIndex:playlistIndex queueStyle:queueStyle]];
        } else {
            [columnValues addObject:formattedText(activePlaylist, playlistIndex, _compiledColumnScripts[i])];
        }
    }

    return columnValues;
}

- (nullable NSArray<NSString *> *)rowsTextForIndex:(NSInteger)playlistIndex
                                        inPlaylist:(t_size)activePlaylist
                                        queueStyle:(NSInteger)queueStyle {
    auto pm = playlist_manager::get();
    t_size playlistItemCount = pm->playlist_get_item_count(activePlaylist);
    if (playlistIndex < 0 || (t_size)playlistIndex >= playlistItemCount) {
        return nil;
    }

    // The view asks this only while it draws Rows, and the set was loaded before it did.
    NSArray<ColumnDefinition *> *columns = _rowsColumns ?: [ColumnDefinition defaultRowsColumns];
    if (_rowsTextScripts.empty()) {
        for (const char *pattern : kRowsTextPatterns) {
            _rowsTextScripts.push_back(simplaylist::TitleFormatHelper::compile(pattern));
        }
        for (ColumnDefinition *column in columns) {
            _rowsTextScripts.push_back(column.kind == ColumnKindQueuePosition
                                           ? titleformat_object::ptr()
                                           : simplaylist::TitleFormatHelper::compile(column.pattern.UTF8String));
        }
    }

    const size_t first = std::size(kRowsTextPatterns);
    NSMutableArray<NSString *> *text = [NSMutableArray arrayWithCapacity:_rowsTextScripts.size()];
    for (size_t i = 0; i < _rowsTextScripts.size(); i++) {
        if (!_rowsTextScripts[i].is_valid()) {
            [text addObject:[self queueTextForIndex:playlistIndex queueStyle:queueStyle]];
            continue;
        }
        NSString *value = formattedText(activePlaylist, playlistIndex, _rowsTextScripts[i]);
        [text addObject:i < first ? value : [columns[i - first] rowsDisplayValue:value]];
    }
    return text;
}

- (void)setSortIndicatorColumnIdentifier:(NSString *)identifier descending:(BOOL)descending {
    _sortIndicatorKey = [identifier copy];
    _sortIndicatorDescending = descending;
    _headerBar.sortIndicatorIdentifier = _sortIndicatorKey;
    _headerBar.sortIndicatorDescending = descending;
}

- (void)invalidateQueueMap {
    _queuePositionMap = nil;
    [_playlistView queuePositionsChanged];
}

#pragma mark - Group column

// The one writer of the group column width on this panel's view and header.
- (void)applyGroupColumnWidth:(CGFloat)width {
    if (width == _playlistView.groupColumnWidth) return;

    _playlistView.groupColumnWidth = width;
    _headerBar.groupColumnWidth = width;
    [self fitColumns];
    // Unconditional: the document's width has to follow even with no stretch column.
    [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];
}

- (void)applyStoredGroupColumnWidth {
    const std::optional<double> shown = _groupColumn.storedMoved(simplaylist::loadGroupColumnWidth());
    if (shown) [self applyGroupColumnWidth:*shown];
}

- (void)setGroupColumnHidden:(BOOL)hidden {
    [self setGroupColumnHidden:hidden deferringPost:NO];
}

- (void)setGroupColumnHiddenDeferringPost:(BOOL)hidden {
    [self setGroupColumnHidden:hidden deferringPost:YES];
}

- (void)setGroupColumnHidden:(BOOL)hidden deferringPost:(BOOL)defer {
    // Ended as its delayed end would end it, stored and posted, while the view still shows its width. An open's adopt
    // (display-profiles design A.4) has the post one hop later, so nothing is posted from inside an open.
    if (hidden && _groupColumn.gestureActive()) {
        if (defer) {
            [self finishGroupColumnGestureDeferringPost];
        } else {
            [self finishGroupColumnGesture];
        }
    }
    const std::optional<double> shown = _groupColumn.setHidden(hidden, simplaylist::loadGroupColumnWidth());
    // Before -attachHeaderBar:view:scrollView: there's nothing to show it on yet, and the attach shows what's here.
    if (shown && _playlistView) [self applyGroupColumnWidth:*shown];
}

// Each tick of a gesture. A Ctrl+scroll's delayed end may still be waiting when a header drag
// starts, and that drag has an end of its own. NO, and nothing done, while the column is hidden.
- (BOOL)groupColumnGestureMovedTo:(CGFloat)width {
    const std::optional<double> shown = _groupColumn.tick(width);
    if (!shown) return NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(finishGroupColumnGesture)
                                               object:nil];
    [self applyGroupColumnWidth:*shown];
    return YES;
}

// Once per gesture: both the save and what the other panels do with the post are too
// much per mouse move or scroll tick.
- (void)finishGroupColumnGesture {
    // A tick or a mouse-up that came after on_quit, which stored what there was.
    if (simplaylist::hostIsShuttingDown()) return;
    // Hidden: the view shows 0, which is never stored.
    if (!_groupColumn.end()) return;

    [self storeGroupColumnGestureWidth];
    [self notifyPanels];
}

// As -finishGroupColumnGesture, with the post one main-queue hop later: the width is stored at once, so the other panels'
// load after the post reads it, and the post doesn't run inside the open that hid the column. The post holds this
// controller weakly: a panel closed by then posts nothing, and its width is stored already.
- (void)finishGroupColumnGestureDeferringPost {
    if (simplaylist::hostIsShuttingDown()) return;
    if (!_groupColumn.end()) return;

    [self storeGroupColumnGestureWidth];
    __weak SimPlaylistColumnsController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (simplaylist::hostIsShuttingDown()) return;
        [weakSelf notifyPanels];
    });
}

// The gesture's end has been decided (GroupColumnShown::end or endForQuit): its delayed end is cancelled and what the
// view shows is stored.
- (void)storeGroupColumnGestureWidth {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(finishGroupColumnGesture)
                                               object:nil];
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth,
                                     (int64_t)_playlistView.groupColumnWidth);
}

- (void)storeGroupColumnGestureForQuit {
    if (_groupColumn.endForQuit()) [self storeGroupColumnGestureWidth];
}

- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth {
    if (![self groupColumnGestureMovedTo:newWidth]) return;
    [self performSelector:@selector(finishGroupColumnGesture)
               withObject:nil
               afterDelay:kGroupColumnScrollEndDelay];
}

#pragma mark - SimPlaylistHeaderBarDelegate

// Each tick of a drag of a column's divider. The header's index is into the display list, which is the stored list's.
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return;
    // The fill column's handle is locked, so no drag of it comes here. Defensive: the header's width for it is the
    // copy's, stored plus the slack, and storing that would save the slack.
    if (_fitter.forceFill && columnIndex == _fitter.fillIndex) return;

    // Update column definition; disable auto-resize so this width is preserved on view resize
    ColumnDefinition *col = _columns[columnIndex];
    col.width = newWidth;
    col.autoResize = NO;

    // A shell panel's copy takes up the room the stored widths now leave, at once: nothing refits after a drag until
    // the clip's width changes (D148). The copy alone: a stretch fit here would write shell-fitted widths into stored
    // columns, and the drag's end saves them. Classic refits nothing per tick.
    if (_fitter.forceFill) {
        [_fitter refillToWidth:[self columnRoomInClipWidth:_scrollView.contentView.bounds.size.width]
                         scale:[self backingScale]];
    }

    // Update playlist view
    [_playlistView reloadData];
}

// Read the layout from config, applying whatever repairs the store reports and writing
// them back exactly once.
//
// The store used to persist those repairs itself, from inside a getter, which
// left kColumns with four writers and no owner. The controller holds the live
// layout, so the decision to save belongs here.
//
// A reload that couldn't read the layout changes nothing here. This panel stays on what it
// has until the next change is posted, and may save it: a save reads first and stops if the
// read still fails. If the read works by then, the save can overwrite the edit this panel
// missed. That's one edit, against its whole layout going to the defaults.
- (void)reloadColumnsFromConfig {
    ColumnLayoutLoad *load = [ColumnDefinition loadColumnsOfSet:ColumnSetList readOnly:NO];
    if (_layout && !load.replacesLiveLayout) return;

    _layoutPersistable = load.persistable;
    [self applyColumns:load.columns reason:"column layout repair" persist:load.needsPersist];
}

// Never swap the header's array here (SimPlaylistHeaderBar.h).
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex {
    // Persist column widths
    [self persistLayoutWithReason:"panel column layout"];
    [self notifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    if (fromIndex < 0 || fromIndex >= (NSInteger)_columns.count) return;
    if (toIndex < 0 || toIndex > (NSInteger)_columns.count) return;

    // The header's indices are into what it shows: the layout may hold hidden columns too.
    ColumnDefinition *moved = _columns[fromIndex];
    ColumnDefinition *before = toIndex < (NSInteger)_columns.count ? _columns[toIndex] : nil;
    [self applyColumns:[ColumnDefinition columns:_layout movingColumn:moved before:before]
                reason:"panel column layout"
               persist:YES];
    [self notifyPanels];
}

// A click on a column's cell sorts the panel's playlist by it (P9-7): nil asks the host for the next direction. The header's
// index is into the display list, whose order and count are the stored list's, so the same index in _columns is the stored
// column, as the menu's Stretch item reads it.
- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return;
    [_host columnsController:self sortByColumn:_columns[(NSUInteger)columnIndex] direction:nil];
}

- (NSArray<NSMenuItem *> *)sortMenuItemsForColumn:(NSInteger)columnIndex {
    id<SimPlaylistColumnsHost> host = _host;
    if (!host || columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return @[];
    ColumnDefinition *column = _columns[(NSUInteger)columnIndex];
    NSArray<NSMenuItem *> *items = [SimPlaylistHeaderSortMenu itemsFor:[host columnsController:self sortStateForColumn:column]
                                                                target:self
                                                            sortAction:@selector(sortMenuItemClicked:)
                                                            undoAction:@selector(undoSortMenuItemClicked:)];
    for (NSMenuItem *item in items) {
        if (item.tag != SimPlaylistHeaderSortTagUndo) item.representedObject = column;
    }
    return items;
}

// A sort item: its column, if the panel still shows it, sorted the way its tag says.
- (void)sortMenuItemClicked:(NSMenuItem *)sender {
    ColumnDefinition *column = sender.representedObject;
    if (!column || [_columns indexOfObjectIdenticalTo:column] == NSNotFound) return;
    [_host columnsController:self sortByColumn:column direction:@(sender.tag == SimPlaylistHeaderSortTagDescending)];
}

- (void)undoSortMenuItemClicked:(NSMenuItem *)sender {
    [_host columnsControllerUndoSort:self];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth {
    [self groupColumnGestureMovedTo:newWidth];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth {
    [self finishGroupColumnGesture];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuForColumn:(NSInteger)columnIndex atScreenPoint:(NSPoint)screenPoint {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Columns"];
    // Otherwise the menu enables every item that has a target and an action, whatever it's told.
    menu.autoenablesItems = NO;

    // First, for the column under the pointer, its sort items (P9-7): Sort Ascending and Sort Descending by its name, and
    // Undo Sort right after a sort, then a separator before Stretch and the rest, as before.
    if (columnIndex >= 0 && columnIndex < (NSInteger)_columns.count) {
        for (NSMenuItem *item in [self sortMenuItemsForColumn:columnIndex]) [menu addItem:item];
        [menu addItem:[NSMenuItem separatorItem]];
    }

    // Stretch "<name>" to Fill, for the column under the pointer. The header's index is into the fitter's display
    // list, which has the stored list's order and count: with forceFill NO (classic) it is _columns itself, and with
    // forced fill only the fill entry is a copy. So the same index in _columns is the stored object, whose flag is the
    // one saved. Shown in shell panels too: it is the user's saved flag either way.
    if (columnIndex >= 0 && columnIndex < (NSInteger)_columns.count) {
        ColumnDefinition *column = _columns[(NSUInteger)columnIndex];
        NSString *title = [NSString stringWithFormat:@"Stretch “%@” to Fill", column.name];
        NSMenuItem *stretchItem = [[NSMenuItem alloc] initWithTitle:title
                                                             action:@selector(stretchMenuItemClicked:)
                                                      keyEquivalent:@""];
        stretchItem.target = self;
        stretchItem.representedObject = column;
        stretchItem.state = column.autoResize ? NSControlStateValueOn : NSControlStateValueOff;
        stretchItem.enabled = YES;
        [menu addItem:stretchItem];
        [menu addItem:[NSMenuItem separatorItem]];
    }

    // Get available column templates (basic columns)
    NSArray<ColumnDefinition *> *templates = [ColumnDefinition availableColumnTemplates];

    // Get columns from SDK providers (playback stats from components)
    NSArray<ColumnDefinition *> *sdkColumns = [ColumnDefinition columnsFromSDKProviders];

    // Get user-defined custom columns
    NSArray<ColumnDefinition *> *customColumns = [ColumnDefinition customColumns];

    // Combine all columns for lookup by index (templates + sdk + custom)
    NSMutableArray<ColumnDefinition *> *allColumns = [NSMutableArray arrayWithArray:templates];
    [allColumns addObjectsFromArray:sdkColumns];
    [allColumns addObjectsFromArray:customColumns];
    _availableColumnTemplates = allColumns;

    // Helper to add section header
    void (^addSectionHeader)(NSString *) = ^(NSString *title) {
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        header.enabled = NO;
        [menu addItem:header];
    };

    // Helper to add column item
    void (^addColumnItem)(ColumnDefinition *, NSInteger) = ^(ColumnDefinition *col, NSInteger tag) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:col.name
                                                      action:@selector(columnMenuItemClicked:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = tag;
        const NSUInteger shownIndex = [ColumnDefinition indexOfColumnForChooserItem:col inColumns:self->_columns allItems:allColumns];
        item.state = shownIndex != NSNotFound ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = [ColumnDefinition canToggleChooserItem:col inColumns:self->_columns allItems:allColumns];
        [menu addItem:item];
    };

    // All basic columns in one section (no header for first section)
    for (NSInteger i = 0; i < (NSInteger)templates.count; i++) {
        addColumnItem(templates[i], i);
    }

    // SDK columns from components (playback stats, etc.)
    NSInteger templateCount = templates.count;
    if (sdkColumns.count > 0) {
        addSectionHeader(@"From Components");
        for (NSInteger i = 0; i < (NSInteger)sdkColumns.count; i++) {
            addColumnItem(sdkColumns[i], templateCount + i);
        }
    }

    // Custom columns defined in SimPlaylist
    NSInteger sdkOffset = templateCount + sdkColumns.count;
    if (customColumns.count > 0) {
        addSectionHeader(@"Custom");
        for (NSInteger i = 0; i < (NSInteger)customColumns.count; i++) {
            addColumnItem(customColumns[i], sdkOffset + i);
        }
    }

    // Edit Custom Columns... opens preferences page
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *editCustomItem = [[NSMenuItem alloc] initWithTitle:@"Edit Custom Columns..."
                                                            action:@selector(showCustomColumnsPreferences:)
                                                     keyEquivalent:@""];
    editCustomItem.target = self;
    [menu addItem:editCustomItem];

    // Last, the panel's Display Style submenu (p6-design D180). The header shows only in List, so this is where List
    // switches from without a track to right-click.
    NSMenuItem *styleItem = [_host columnsControllerDisplayStyleItem:self];
    if (styleItem) {
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItem:styleItem];
    }

    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

- (void)columnMenuItemClicked:(NSMenuItem *)sender {
    // Tags were assigned against the combined templates + SDK + custom array
    // built in showColumnMenuForColumn:; any other array indexes a different
    // column, so there is no usable fallback.
    NSArray<ColumnDefinition *> *templates = _availableColumnTemplates;
    if (!templates) return;
    NSInteger templateIndex = sender.tag;

    if (templateIndex < 0 || templateIndex >= (NSInteger)templates.count) return;

    ColumnDefinition *colTemplate = templates[templateIndex];
    // The panel's columns can have changed since the menu opened.
    if (![ColumnDefinition canToggleChooserItem:colTemplate inColumns:_columns allItems:templates]) return;

    const NSUInteger shownIndex = [ColumnDefinition indexOfColumnForChooserItem:colTemplate
                                                                      inColumns:_columns
                                                                       allItems:templates];
    NSMutableArray<ColumnDefinition *> *newLayout = [_layout mutableCopy];
    if (shownIndex != NSNotFound) {
        [newLayout removeObjectIdenticalTo:_columns[shownIndex]];
    } else {
        // Add the column (at end). A catalogue entry's fields from a later version stay in the catalogue: the layout's
        // entry starts with none (ColumnDefinition.h, storedFields).
        ColumnDefinition *added = [colTemplate copy];
        added.storedFields = nil;
        [newLayout addObject:added];
    }

    [self applyColumns:newLayout reason:"panel column layout" persist:YES];
    [self notifyPanels];
}

// Toggles the stored column's autoResize, the flag the layout saves as auto_resize (1.6.x's key, written only when
// YES). The set and the order stay, so no -applyColumns: and no array swap: the header keeps the list it has. Unticking
// keeps the width the last fit gave the column. The fit shares by current width, so where other stretch columns already
// fill the panel a tick moves nothing either: the column shares the next change of the clip's width. Only a band, room
// no stretch column holds, is taken at once.
- (void)stretchMenuItemClicked:(NSMenuItem *)sender {
    ColumnDefinition *column = sender.representedObject;
    // The panel's columns can have changed since the menu opened, as -columnMenuItemClicked: checks.
    if (!column || [_columns indexOfObjectIdenticalTo:column] == NSNotFound) return;

    column.autoResize = !column.autoResize;
    [self fitColumns];
    // Unconditional: a fit that moves the widths by 1 pt or less asks for no redraw.
    [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];

    [self persistLayoutWithReason:"panel column layout"];
    [self notifyPanels];
}

// GUID for custom columns preferences page
static const GUID guid_simplaylist_custom_columns =
    { 0x7b8e1c32, 0x4a6d, 0x5e43, { 0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b } };

- (void)showCustomColumnsPreferences:(id)sender {
    simplaylist::runGuarded("Opening custom columns preferences", ^{
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) {
            uiControl->show_preferences(guid_simplaylist_custom_columns);
        }
    });
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistColumnsController (OpenPathProbe)

- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap {
    return [self buildQueuePositionMap];
}

- (void)probeDetachFromHost {
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:SimPlaylistColumnsChangedNotification
                                                  object:nil];
}

// The fitter's fill column, the one the header locks. -1 where the fitter's forceFill is NO, so no column fills the
// width: a classic panel, where the panels trial prints fill_index=-1 and stored_fill_w=-1. A shell panel's fitter is
// forced, so it prints its fill column and that column's stored width. -1 too for no columns.
- (NSInteger)probeFillIndex {
    return _fitter.fillIndex;
}

// From the stored document itself, through the config overlay when it's on, as a panel's next load would read it. Its
// entries are the layout's, hidden ones among them, in order, so the shown column's place in the layout is its entry.
- (double)probeStoredWidthAt:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_columns.count) return -1;
    const NSUInteger place = [_layout indexOfObjectIdenticalTo:_columns[index]];
    if (place == NSNotFound) return -1;
    std::string json;
    if (simplaylist_config::readConfigString(simplaylist_config::kColumns, json) != simplaylist_config::ConfigRead::Value) {
        return -1;
    }
    NSString *text = [NSString stringWithUTF8String:json.c_str()];
    NSUInteger skipped = 0;
    NSArray<ColumnDefinition *> *stored = text ? [ColumnDefinition parseColumnsJSON:text skippedEntries:&skipped] : nil;
    if (!stored || skipped != 0 || stored.count != _layout.count) return -1;
    return stored[place].width;
}

@end
#endif  // SIMPLAYLIST_PROBE
