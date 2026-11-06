//
//  SimPlaylistColumnsController.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistColumnsController.h. Moved from SimPlaylistController.
//

#import "SimPlaylistColumnsController.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/TitleFormatHelper.h"
#include "../Integration/SDKGuard.h"

#include <string>
#include <vector>

// Ctrl+scroll has no end event, and a mouse wheel has no phases: the gesture has ended
// when the ticks have stopped for this long.
static const NSTimeInterval kGroupColumnScrollEndDelay = 0.3;

@interface SimPlaylistColumnsController () {
    __weak id<SimPlaylistColumnsHost> _host;
    // The panel's views. Neither holds this object strongly, so there is no cycle.
    SimPlaylistHeaderBar *_headerBar;
    SimPlaylistView *_playlistView;
    NSScrollView *_scrollView;
    // Pre-compiled title format scripts for columns (rebuilt when columns change)
    std::vector<titleformat_object::ptr> _compiledColumnScripts;
    // The clip view width the last fit used.
    CGFloat _fittedClipWidth;
}
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;
@property (nonatomic, strong) NSArray<ColumnDefinition *> *availableColumnTemplates;  // Combined hardcoded + SDK columns
@property (nonatomic, strong) NSDictionary<NSNumber *, NSNumber *> *queuePositionMap;  // item_index → 1-based queue position
@property (nonatomic, assign) BOOL hasQueueColumn;  // True if any visible column uses __queue_position__
@end

@implementation SimPlaylistColumnsController

- (instancetype)initWithHost:(id<SimPlaylistColumnsHost>)host {
    self = [super init];
    if (self) {
        _host = host;
        [self reloadColumnsFromConfig];
    }
    return self;
}

- (void)attachHeaderBar:(SimPlaylistHeaderBar *)bar view:(SimPlaylistView *)view scrollView:(NSScrollView *)scrollView {
    _headerBar = bar;
    _playlistView = view;
    _scrollView = scrollView;
    bar.delegate = self;
    bar.columns = _columns;
    view.columns = _columns;
    // First values: the panel fits its columns at the end of -loadView.
    const CGFloat groupColumnWidth = simplaylist_config::getConfigInt(
        simplaylist_config::kGroupColumnWidth,
        simplaylist_config::kDefaultGroupColumnWidth);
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

// The custom-column catalogue changed: a column was added, removed or renamed
// in the Custom Columns preferences page.
//
// Re-reading the visible layout from config is what makes the change take
// effect, and it must happen before anything else writes kColumns back. The
// editor's rename path rewrites kColumns via syncCustomColumnRenameFrom:to:,
// but live panels went on holding the pre-rename ColumnDefinition objects; the
// next column resize then persisted that stale array straight over the rename,
// and on the following launch orphan cleanup found a visible column matching no
// definition and silently deleted it. Refreshing here breaks that chain at the
// first link.
//
// -reloadColumnsFromConfig is the same path init takes: it reads kColumns,
// drops columns whose custom definition no longer exists, and applies the
// Playing migration — so a deleted custom column also disappears from the
// header here rather than at the next restart.
//
// Another panel's column edit arrives here too, so this panel's next write can't
// put back a layout it never saw, and so does its group column width. The poster
// already holds what it just saved. Stored widths were fitted to the panel that saved
// them, and -applyColumns:reason:persist: fits them to this one.
- (void)handleColumnsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Column change", ^{
        if (notification.object == self) return;

        [self reloadGroupColumnWidth];
        [self reloadColumnsFromConfig];
    });
}

// The clip view rather than the scroll view, which also holds a legacy scroller, and
// less the gutter too: columns start after both the group column and the gutter.
- (BOOL)fitColumns {
    if (!_scrollView) return NO;
    _fittedClipWidth = _scrollView.contentView.bounds.size.width;
    CGFloat available = _fittedClipWidth - _playlistView.groupColumnWidth - _playlistView.decorationGutterWidth;
    return [ColumnDefinition fitStretchColumns:_columns toWidth:available];
}

- (void)refit {
    if ([self fitColumns]) {
        [_playlistView reloadData];
        [_headerBar setNeedsDisplay:YES];
    }
}

- (void)refitIfClipWidthChanged {
    if (_scrollView.contentView.bounds.size.width != _fittedClipWidth) {
        [self refit];
    }
}

// The one path for a change to the column set or order, from a user's edit, another
// panel, the editor or a repair. Widths alone change through -headerBar:didResizeColumn:
// instead, which runs per mouse move and needs none of this.
//
// Every write of the visible column layout goes through the store's single entry
// point, which refuses to persist a failed serialisation: storing the empty string
// would delete the layout rather than save it (ConfigHelper.h).
- (void)applyColumns:(NSArray<ColumnDefinition *> *)columns reason:(const char *)reason persist:(BOOL)persist {
    _columns = columns;
    [self recompileColumnScripts];

    _headerBar.columns = _columns;
    _playlistView.columns = _columns;
    [self fitColumns];
    // Unconditional: the document's width has to follow even with no stretch column.
    [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];
    // Cached strings are keyed by column position; the set just changed.
    [_host columnsControllerDidChangeColumns:self];

    if (persist) {
        [ColumnDefinition persistVisibleColumns:_columns reason:reason];
    }
}

// After a user's edit, so other panels pick the change up. Repair writes don't post:
// they run inside -handleColumnsChanged:, and posting there would make two panels
// ping-pong whenever a write is refused.
- (void)notifyPanels {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification
                                                        object:self];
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
    for (t_size i = 0; i < queueItems.get_count(); i++) {
        const auto& item = queueItems[i];
        if (item.m_playlist == currentPlaylist) {
            // 1-based position; if same item queued multiple times, show first position
            NSNumber *key = @(item.m_item);
            if (!map[key]) {
                map[key] = @(i + 1);
            }
        }
    }
    return map;
}

static NSString *const kQueuePositionSentinel = @"__queue_position__";

- (void)recompileColumnScripts {
    _compiledColumnScripts.clear();
    _compiledColumnScripts.reserve(_columns.count);
    _hasQueueColumn = NO;
    for (ColumnDefinition *col in _columns) {
        if ([col.pattern isEqualToString:kQueuePositionSentinel]) {
            _hasQueueColumn = YES;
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

- (nullable NSArray<NSString *> *)valuesForIndex:(NSInteger)playlistIndex inPlaylist:(t_size)activePlaylist queueStyle:(NSInteger)queueStyle {
    auto pm = playlist_manager::get();

    // Check if playlistIndex is within valid range
    t_size playlistItemCount = pm->playlist_get_item_count(activePlaylist);
    if (playlistIndex < 0 || (t_size)playlistIndex >= playlistItemCount) {
        return nil;
    }

    // Lazily build queue position map if we have a queue column
    if (_hasQueueColumn && !_queuePositionMap) {
        _queuePositionMap = [self buildQueuePositionMap];
    }

    // Format column values using pre-compiled scripts
    NSMutableArray<NSString *> *columnValues = [NSMutableArray arrayWithCapacity:_compiledColumnScripts.size()];
    for (size_t i = 0; i < _compiledColumnScripts.size(); i++) {
        if (!_compiledColumnScripts[i].is_valid()) {
            // Queue position sentinel — resolve from queue map
            NSNumber *queuePos = _queuePositionMap[@(playlistIndex)];
            if (queuePos) {
                if (queueStyle == 0) {
                    [columnValues addObject:[NSString stringWithFormat:@"[%@]", queuePos]];
                } else {
                    [columnValues addObject:[NSString stringWithFormat:@"%@", queuePos]];
                }
            } else {
                [columnValues addObject:@""];
            }
        } else {
            std::string value = simplaylist::TitleFormatHelper::formatWithPlaylistContext(
                activePlaylist, playlistIndex, _compiledColumnScripts[i]);
            // nil on invalid UTF-8 in tags; addObject:nil would throw on every
            // redraw of the row — an effective crash loop from one corrupt file
            [columnValues addObject:([NSString stringWithUTF8String:value.c_str()] ?: @"")];
        }
    }

    return columnValues;
}

- (void)invalidateQueueMap {
    _queuePositionMap = nil;
    if (_hasQueueColumn) {
        [_playlistView clearFormattedValuesCache];
        [_playlistView setNeedsDisplay:YES];
    }
}

#pragma mark - Group column

// The one writer of the width on this panel's view and header. The view and the bar
// may each have taken the new value already, so it's only unchanged if both agree.
- (void)applyGroupColumnWidth:(CGFloat)width {
    if (width == _playlistView.groupColumnWidth && width == _headerBar.groupColumnWidth) return;

    _playlistView.groupColumnWidth = width;
    _headerBar.groupColumnWidth = width;
    [self fitColumns];
    // Unconditional: the document's width has to follow even with no stretch column.
    [_playlistView reloadData];
    [_headerBar setNeedsDisplay:YES];
}

- (void)reloadGroupColumnWidth {
    [self applyGroupColumnWidth:simplaylist_config::getConfigInt(
        simplaylist_config::kGroupColumnWidth,
        simplaylist_config::kDefaultGroupColumnWidth)];
}

// Once per gesture: both the save and what the other panels do with the post are too
// much per mouse move or scroll tick.
- (void)finishGroupColumnGesture {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(finishGroupColumnGesture)
                                               object:nil];
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth,
                                     (int64_t)_playlistView.groupColumnWidth);
    [self notifyPanels];
}

- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth {
    [self applyGroupColumnWidth:newWidth];

    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(finishGroupColumnGesture)
                                               object:nil];
    [self performSelector:@selector(finishGroupColumnGesture)
               withObject:nil
               afterDelay:kGroupColumnScrollEndDelay];
}

#pragma mark - SimPlaylistHeaderBarDelegate

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return;

    // Update column definition; disable auto-resize so this width is preserved on view resize
    ColumnDefinition *col = _columns[columnIndex];
    col.width = newWidth;
    col.autoResize = NO;

    // Update playlist view
    [_playlistView reloadData];
}

// Read the visible layout from config into _columns, applying whatever repairs
// the store reports and writing them back exactly once.
//
// The store used to persist those repairs itself, from inside a getter, which
// left kColumns with four writers and no owner. The controller holds the live
// layout, so the decision to save belongs here.
- (void)reloadColumnsFromConfig {
    BOOL needsPersist = NO;
    NSArray<ColumnDefinition *> *columns = [ColumnDefinition loadVisibleColumnsNeedingPersist:&needsPersist];
    [self applyColumns:columns reason:"column layout repair" persist:needsPersist];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex {
    // Persist column widths
    [ColumnDefinition persistVisibleColumns:_columns reason:"panel column layout"];
    [self notifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    if (fromIndex < 0 || fromIndex >= (NSInteger)_columns.count) return;
    if (toIndex < 0 || toIndex > (NSInteger)_columns.count) return;

    // Reorder columns array
    NSMutableArray *mutableColumns = [_columns mutableCopy];
    ColumnDefinition *movedCol = mutableColumns[fromIndex];
    [mutableColumns removeObjectAtIndex:fromIndex];

    NSInteger insertIndex = toIndex;
    if (toIndex > fromIndex) {
        insertIndex--;
    }
    insertIndex = MAX(0, MIN((NSInteger)mutableColumns.count, insertIndex));

    [mutableColumns insertObject:movedCol atIndex:insertIndex];

    [self applyColumns:[mutableColumns copy] reason:"panel column layout" persist:YES];
    [self notifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex {
    // Could implement sorting here in the future
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth {
    [self applyGroupColumnWidth:newWidth];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth {
    [self finishGroupColumnGesture];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuForColumn:(NSInteger)columnIndex atScreenPoint:(NSPoint)screenPoint {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Columns"];

    // Get available column templates (basic columns)
    NSArray<ColumnDefinition *> *templates = [ColumnDefinition availableColumnTemplates];

    // Get columns from SDK providers (playback stats from components)
    NSArray<ColumnDefinition *> *sdkColumns = [ColumnDefinition columnsFromSDKProviders];

    // Get user-defined custom columns
    NSArray<ColumnDefinition *> *customColumns = [ColumnDefinition customColumns];

    // Build set of currently visible column names
    NSMutableSet<NSString *> *visibleColumnNames = [NSMutableSet set];
    for (ColumnDefinition *col in _columns) {
        [visibleColumnNames addObject:col.name];
    }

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
        item.state = [visibleColumnNames containsObject:col.name] ? NSControlStateValueOn : NSControlStateValueOff;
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

    // Check if column is currently visible
    NSInteger existingIndex = -1;
    for (NSInteger i = 0; i < (NSInteger)_columns.count; i++) {
        if ([_columns[i].name isEqualToString:colTemplate.name]) {
            existingIndex = i;
            break;
        }
    }

    NSMutableArray<ColumnDefinition *> *newColumns = [_columns mutableCopy];

    if (existingIndex >= 0) {
        // Remove the column
        [newColumns removeObjectAtIndex:existingIndex];
    } else {
        // Add the column (at end)
        [newColumns addObject:[colTemplate copy]];
    }

    [self applyColumns:newColumns reason:"panel column layout" persist:YES];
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

- (void)probeDetachFromHost {
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:SimPlaylistColumnsChangedNotification
                                                  object:nil];
}

@end
#endif  // SIMPLAYLIST_PROBE
