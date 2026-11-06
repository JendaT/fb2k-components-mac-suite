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

@interface SimPlaylistColumnsController () {
    __weak id<SimPlaylistColumnsHost> _host;
    // The panel's views. Neither holds this object strongly, so there is no cycle.
    SimPlaylistHeaderBar *_headerBar;
    SimPlaylistView *_playlistView;
    NSScrollView *_scrollView;
    // Pre-compiled title format scripts for columns (rebuilt when columns change)
    std::vector<titleformat_object::ptr> _compiledColumnScripts;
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
// put back a layout it never saw. The poster already holds what it just saved.
- (void)handleColumnsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Column change", ^{
        if (notification.object == self) return;

        [self reloadColumnsFromConfig];

        _headerBar.columns = _columns;
        _playlistView.columns = _columns;
        [_headerBar setNeedsDisplay:YES];
        // Cached strings are keyed by column position; the set just changed.
        [_host columnsControllerDidChangeColumns:self];
        // Stored widths were fitted to the panel that saved them.
        [self refit];
    });
}

- (void)refit {
    CGFloat availableWidth = _scrollView.bounds.size.width - _playlistView.groupColumnWidth;

    // Calculate fixed width (non-auto-resize columns)
    CGFloat fixedWidth = 0;
    NSMutableArray<ColumnDefinition *> *autoResizeCols = [NSMutableArray array];

    for (ColumnDefinition *col in _columns) {
        if (col.autoResize) {
            [autoResizeCols addObject:col];
        } else {
            fixedWidth += col.width;
        }
    }

    if (autoResizeCols.count == 0) return;

    // Distribute remaining space proportionally to preserve user-adjusted column ratios
    CGFloat remainingWidth = availableWidth - fixedWidth;
    if (remainingWidth <= 0) return;

    CGFloat totalAutoWidth = 0;
    for (ColumnDefinition *col in autoResizeCols) {
        totalAutoWidth += col.width;
    }

    BOOL changed = NO;
    for (ColumnDefinition *col in autoResizeCols) {
        CGFloat proportion = (totalAutoWidth > 0) ? col.width / totalAutoWidth : 1.0 / (CGFloat)autoResizeCols.count;
        CGFloat newWidth = remainingWidth * proportion;
        if (fabs(col.width - newWidth) > 1.0) {
            col.width = newWidth;
            changed = YES;
        }
    }

    if (changed) {
        [_playlistView reloadData];
        [_headerBar setNeedsDisplay:YES];
    }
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

- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth {
    // Persist the new width to config
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth, (int64_t)newWidth);

    // Update header bar
    _headerBar.groupColumnWidth = newWidth;
    [_headerBar setNeedsDisplay:YES];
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

// Single writer for the persisted column layout. An empty serialization must
// never reach setConfigString: writing "" is the DELETE idiom (ConfigHelper.h),
// so a failed serialize would wipe the user's columns back to the defaults.
// Every write of the visible column layout goes through the store's single
// entry point, which refuses to persist a failed serialisation — storing the
// empty string would delete the layout rather than save it.
- (void)persistColumns {
    [ColumnDefinition persistVisibleColumns:_columns reason:"panel column layout"];
}

// For a user's column edit, so other panels pick the layout up. Repair writes use
// -persistColumns alone: they run inside -handleColumnsChanged:, and posting there
// would make two panels ping-pong whenever a write is refused.
- (void)persistColumnsAndNotifyPanels {
    [self persistColumns];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification
                                                        object:self];
}

// Read the visible layout from config into _columns, applying whatever repairs
// the store reports and writing them back exactly once.
//
// The store used to persist those repairs itself, from inside a getter, which
// left kColumns with four writers and no owner. The controller holds the live
// layout, so the decision to save belongs here.
- (void)reloadColumnsFromConfig {
    BOOL needsPersist = NO;
    _columns = [ColumnDefinition loadVisibleColumnsNeedingPersist:&needsPersist];
    [self recompileColumnScripts];
    if (needsPersist) {
        [self persistColumns];
    }
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex {
    // Persist column widths
    [self persistColumnsAndNotifyPanels];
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
    _columns = [mutableColumns copy];
    [self recompileColumnScripts];

    // Update both views
    _headerBar.columns = _columns;
    _playlistView.columns = _columns;
    [_headerBar setNeedsDisplay:YES];
    [_host columnsControllerDidChangeColumns:self];  // Values are in old column order

    // Persist column order
    [self persistColumnsAndNotifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex {
    // Could implement sorting here in the future
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth {
    _playlistView.groupColumnWidth = newWidth;
    [_playlistView setNeedsDisplay:YES];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth {
    // Persist the width
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth, (int64_t)finalWidth);
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuAtPoint:(NSPoint)screenPoint {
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
    // built in showColumnMenuAtPoint:; any other array indexes a different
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

    _columns = newColumns;
    [self recompileColumnScripts];

    // Update UI
    _headerBar.columns = _columns;
    _playlistView.columns = _columns;
    [_headerBar setNeedsDisplay:YES];
    [_host columnsControllerDidChangeColumns:self];

    // Save to config
    [self persistColumnsAndNotifyPanels];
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
