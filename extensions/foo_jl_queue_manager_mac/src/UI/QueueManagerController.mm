//
//  QueueManagerController.mm
//  foo_jl_queue_manager
//
//  Main view controller for Queue Manager UI element
//

#import "QueueManagerController.h"
#import "QueueRowView.h"
#import "../Core/QueueDropParser.h"
#import "Bridge.h"
#import "Services.h"
#import "queue_manager/PanelReload.h"
#import "queue_manager/QueueFormatting.h"
#import "queue_manager/fb2k/QueueActions.h"
#import "queue_manager/fb2k/QueueCallback.h"
#import "queue_manager/fb2k/QueueOperations.h"
#import "queue_manager/fb2k/StoredSettings.h"
#import "../../../../shared/UIStyles.h"
#import "../../../../shared/jl_pasteboard.h"

using namespace jl::queue_manager;

static NSPasteboardType ownRowsType() { return @(kOwnRowsFormat); }
static NSPasteboardType playlistRowsType() { return @(kPlaylistRowsFormat); }

static NSTextAlignment alignmentOf(const ColumnInfo& column) {
    switch (column.align) {
        case jl::Align::Left: return NSTextAlignmentLeft;
        case jl::Align::Centre: return NSTextAlignmentCenter;
        case jl::Align::Right: return NSTextAlignmentRight;
    }
    return NSTextAlignmentLeft;
}

static NSColor* textColourOf(const ColumnInfo& column, BOOL selected) {
    return jl::colour({textRole(column, selected)}, nil);
}

@implementation QueueManagerController {
    std::unique_ptr<PanelReload> _reload;
    std::vector<QueueEntry> _entries;                              // as shown
    jl::ObserverList<>::Token _queueChanged, _queueQuit;
}

#pragma mark - Lifecycle

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _transparentBackground = settings().transparentBackground();
    }
    return self;
}

- (void)loadView {
    // Create root view
    NSView* rootView;

    if (_transparentBackground) {
        // Use NSVisualEffectView for true transparency/vibrancy
        NSVisualEffectView* effectView = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        effectView.material = NSVisualEffectMaterialSidebar;
        effectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        effectView.state = NSVisualEffectStateFollowsWindowActiveState;
        rootView = effectView;
    } else {
        rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        rootView.wantsLayer = YES;
        rootView.layer.backgroundColor = fb2k_ui::backgroundColor().CGColor;
    }
    rootView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = rootView;

    // Create scroll view for table
    _scrollView = [[NSScrollView alloc] initWithFrame:rootView.bounds];
    _scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = !_transparentBackground;
    if (!_transparentBackground) {
        _scrollView.backgroundColor = fb2k_ui::backgroundColor();
    }
    [rootView addSubview:_scrollView];

    // Create table view with SimPlaylist-matching appearance
    _tableView = [[NSTableView alloc] initWithFrame:_scrollView.bounds];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = fb2k_ui::rowHeight(fb2k_ui::SizeVariant::Normal);
    _tableView.allowsMultipleSelection = YES;
    _tableView.allowsEmptySelection = YES;
    _tableView.usesAlternatingRowBackgroundColors = NO;
    _tableView.backgroundColor = _transparentBackground ? [NSColor clearColor] : fb2k_ui::backgroundColor();
    _tableView.doubleAction = @selector(tableViewDoubleClick:);
    _tableView.target = self;
    _tableView.intercellSpacing = NSMakeSize(0, 0);
    _tableView.gridStyleMask = NSTableViewGridNone;
    _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    _tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;

    // Set up columns (hardcoded for Phase 1)
    [self setupColumns];

    // Configure header view with SimPlaylist-matching style and height
    NSTableHeaderView* headerView = [[NSTableHeaderView alloc] init];
    NSRect headerFrame = headerView.frame;
    headerFrame.size.height = fb2k_ui::headerHeight(fb2k_ui::SizeVariant::Normal);
    headerView.frame = headerFrame;
    _tableView.headerView = headerView;

    _scrollView.documentView = _tableView;

    // Set clip view background to match (this fills the empty area below rows)
    if (_transparentBackground) {
        _scrollView.contentView.drawsBackground = NO;
    } else {
        _scrollView.contentView.drawsBackground = YES;
        _scrollView.contentView.backgroundColor = fb2k_ui::backgroundColor();
    }

    // Create status bar
    [self setupStatusBar];

    // Set up drag & drop
    [self setupDragAndDrop];

    [self setupContextMenu];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    __weak QueueManagerController* weakSelf = self;
    _reload = std::make_unique<PanelReload>(jl::makeExecutor(), [weakSelf] { [weakSelf reloadQueueContents]; });
    _queueChanged = queueChanges().add([weakSelf] {
        if (QueueManagerController* controller = weakSelf) controller->_reload->queueChanged();
    });
    // The rows on screen stay as they are
    _queueQuit = queueQuit().add([weakSelf] {
        if (QueueManagerController* controller = weakSelf) {
            controller->_reload->stop();
            controller->_entries.clear();
        }
    });

    // Initial load
    [self reloadQueueContents];
}

#pragma mark - Setup

- (void)setupColumns {
    for (const char* identifier : kShownColumns) {
        const ColumnInfo* info = findColumn(identifier);
        if (!info) continue;

        NSString* title = @(info->displayName);
        NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@(info->identifier)];
        column.title = title;
        column.width = info->defaultWidth;
        column.minWidth = info->minWidth;
        if (info->maxWidth > 0) {
            column.maxWidth = info->maxWidth;
        }
        column.resizingMask = info->flexible
            ? (NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask)
            : NSTableColumnUserResizingMask;
        column.headerCell = [[NSTableHeaderCell alloc] initTextCell:title];
        [_tableView addTableColumn:column];
    }
}

- (void)setupStatusBar {
    CGFloat statusHeight = fb2k_ui::headerHeight(fb2k_ui::SizeVariant::Normal);
    CGFloat leftPadding = fb2k_ui::kHeaderTextPadding;
    NSRect statusFrame = NSMakeRect(leftPadding, 0, self.view.bounds.size.width - leftPadding, statusHeight);

    _statusBar = [[NSTextField alloc] initWithFrame:statusFrame];
    _statusBar.editable = NO;
    _statusBar.selectable = NO;
    _statusBar.bordered = NO;
    _statusBar.drawsBackground = !_transparentBackground;
    if (!_transparentBackground) {
        _statusBar.backgroundColor = fb2k_ui::backgroundColor();
    }
    _statusBar.font = fb2k_ui::statusBarFont();
    _statusBar.textColor = fb2k_ui::secondaryTextColor();
    _statusBar.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [self.view addSubview:_statusBar];

    // Adjust scroll view to leave room for status bar
    NSRect scrollFrame = _scrollView.frame;
    scrollFrame.origin.y = statusHeight;
    scrollFrame.size.height -= statusHeight;
    _scrollView.frame = scrollFrame;
}

- (void)setupDragAndDrop {
    // Register for drag types
    [_tableView registerForDraggedTypes:@[
        ownRowsType(),                // Internal reorder
        playlistRowsType(),           // From SimPlaylist component
        jl_pb::kEntities,             // Tracks from a JL component, e.g. SimPlaylist's Browser results
        NSPasteboardTypeFileURL,      // From Finder
        NSPasteboardTypeString        // Track URLs from Tidal browser etc.
    ]];

    // Enable dragging
    [_tableView setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
}

#pragma mark - Data Loading

- (void)reloadQueueContents {
    _entries = readQueue();
    [_tableView reloadData];
    [self updateStatusBar];
}

- (void)updateStatusBar {
    _statusBar.stringValue = jl::ns(statusTextForCount(_entries.size()));
}

#pragma mark - Actions

- (void)removeSelectedItems {
    __block std::vector<size_t> indices;
    [_tableView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
        indices.push_back(idx);
    }];

    // Table will be reloaded by callback
    queue_ops::removeItems(indices);
}

- (void)playSelectedItem {
    NSInteger row = _tableView.selectedRow;
    if (row >= 0) playEntry(_entries, (size_t)row, *_reload);
}

- (void)tableViewDoubleClick:(id)sender {
    [self playSelectedItem];
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)_entries.size();
}

#pragma mark - Drag & Drop (NSTableViewDataSource)

// Provide data for dragging
- (id<NSPasteboardWriting>)tableView:(NSTableView*)tableView
              pasteboardWriterForRow:(NSInteger)row {
    NSPasteboardItem* item = [[NSPasteboardItem alloc] init];
    [item setString:jl::ns(draggedRowText((size_t)row)) forType:ownRowsType()];
    return item;
}

static DropKind dropKindOf(NSPasteboard* pasteboard) {
    NSArray<NSPasteboardType>* types = pasteboard.types;
    return dropKind({
        .ownRows = (bool)[types containsObject:ownRowsType()],
        .playlistRows = (bool)[types containsObject:playlistRowsType()],
        .tracks = (bool)[types containsObject:jl_pb::kEntities],
        .files = (bool)[types containsObject:NSPasteboardTypeFileURL],
        .text = (bool)[types containsObject:NSPasteboardTypeString],
    });
}

// Only for a drop of text: another program may have to make it first
static std::string droppedText(DropKind kind, NSPasteboard* pasteboard) {
    return kind == DropKind::Text ? jl::str([pasteboard stringForType:NSPasteboardTypeString]) : std::string();
}

static std::optional<jl::drag::OrderedDrop> droppedTracks(NSPasteboard* pasteboard) {
    const std::optional<jl_pb::OrderedDrop> read = jl_pb::readEntities(pasteboard);
    if (!read) return std::nullopt;
    jl::drag::OrderedDrop drop;
    for (NSUInteger i = 0; i < read->locations.count; ++i) {
        drop.locations.push_back(jl::str(read->locations[i]));
        drop.subsongs.push_back(read->subsongs[i].unsignedIntValue);
    }
    return drop;
}

// Validate drop operation
- (NSDragOperation)tableView:(NSTableView*)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)dropOperation {
    // Only allow drops between rows, not on rows
    if (dropOperation == NSTableViewDropOn) {
        [tableView setDropRow:row dropOperation:NSTableViewDropAbove];
    }

    NSPasteboard* pasteboard = info.draggingPasteboard;
    const DropKind kind = dropKindOf(pasteboard);
    switch (hoverEffect(kind, droppedText(kind, pasteboard))) {
        case DropEffect::Move: return NSDragOperationMove;
        case DropEffect::Copy: return NSDragOperationCopy;
        case DropEffect::None: return NSDragOperationNone;
    }
    return NSDragOperationNone;
}

// Accept drop
- (BOOL)tableView:(NSTableView*)tableView
       acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)dropOperation {

    NSPasteboard* pasteboard = info.draggingPasteboard;
    const DropKind kind = dropKindOf(pasteboard);
    const size_t before = rowToInsertBefore(row);
    switch (kind) {
        case DropKind::OwnRows: return moveRows([self rowsFromPasteboard:pasteboard], before, *_reload);
        case DropKind::PlaylistRows: {
            const auto dragged = playlistRowsFromDrag([pasteboard dataForType:playlistRowsType()]);
            if (!dragged) {
                console::error("[Queue Manager] Failed to decode SimPlaylist drag data");
                return NO;
            }
            return insertRows(*dragged, before, *_reload);
        }
        case DropKind::Tracks: return insertTracks(droppedTracks(pasteboard), before, *_reload);
        case DropKind::Files: {
            NSArray<NSURL*>* urls = [pasteboard readObjectsForClasses:@[[NSURL class]]
                                                              options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
            if (urls.count > 0) refuseFiles();
            return NO;
        }
        case DropKind::Text: return queueLinks(droppedText(kind, pasteboard));
        case DropKind::None: return NO;
    }
    return NO;
}

// One pasteboard item per dragged row (see pasteboardWriterForRow:)
- (std::vector<size_t>)rowsFromPasteboard:(NSPasteboard*)pasteboard {
    std::vector<std::string> texts;
    for (NSPasteboardItem* item in pasteboard.pasteboardItems) {
        if (NSString* text = [item stringForType:ownRowsType()]) texts.push_back(jl::str(text));
    }
    return draggedRows(texts);
}

#pragma mark - NSTableViewDelegate

- (NSTableRowView*)tableView:(NSTableView*)tableView rowViewForRow:(NSInteger)row {
    // Use custom row view with SimPlaylist-matching selection style
    QueueRowView* rowView = [tableView makeViewWithIdentifier:@"QueueRowView" owner:self];
    if (!rowView) {
        rowView = [[QueueRowView alloc] init];
        rowView.identifier = @"QueueRowView";
    }
    return rowView;
}

- (NSView*)tableView:(NSTableView*)tableView
  viewForTableColumn:(NSTableColumn*)tableColumn
                 row:(NSInteger)row {

    if (row < 0 || row >= (NSInteger)_entries.size()) {
        return nil;
    }

    NSString* identifier = tableColumn.identifier;

    // Get or create cell view - use NSTableCellView for proper centering
    NSTableCellView* cellView = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!cellView) {
        cellView = [[NSTableCellView alloc] init];
        cellView.identifier = identifier;

        // Create text field inside cell view
        NSTextField* textField = [[NSTextField alloc] init];
        textField.bordered = NO;
        textField.editable = NO;
        textField.selectable = NO;
        textField.drawsBackground = NO;
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        textField.translatesAutoresizingMaskIntoConstraints = NO;

        [cellView addSubview:textField];
        cellView.textField = textField;

        // Center vertically, fill horizontally with padding
        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor constant:fb2k_ui::kCellTextPadding],
            [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor constant:-fb2k_ui::kCellTextPadding],
            [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
        ]];
    }

    NSTextField* cell = cellView.textField;

    if (const ColumnInfo* column = findColumn(identifier.UTF8String)) {
        cell.stringValue = jl::nsOrNil(cellText(*column, _entries[(size_t)row].row, (size_t)row)) ?: @(column->unreadable);
        cell.alignment = alignmentOf(*column);
        cell.font = jl::font({.fixedDigits = column->fixedDigits});
        cell.textColor = textColourOf(*column, NO);
    }

    return cellView;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
    // Update text colors based on selection state. Only instantiated row
    // views need recoloring; enumerateAvailableRowViews skips the rest.
    [_tableView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView* rowView, NSInteger row) {
        for (NSInteger col = 0; col < (NSInteger)self->_tableView.numberOfColumns; col++) {
            NSTableCellView* cellView = [self->_tableView viewAtColumn:col row:row makeIfNecessary:NO];
            const ColumnInfo* column = findColumn(self->_tableView.tableColumns[col].identifier.UTF8String);
            if (cellView.textField && column) {
                cellView.textField.textColor = textColourOf(*column, rowView.selected);
            }
        }
    }];
}

#pragma mark - Context Menu

- (void)setupContextMenu {
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Queue Manager"];
    menu.delegate = self;
    menu.autoenablesItems = NO;

    for (const PanelMenuItem& entry : [self contextMenuEntries]) {
        NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:jl::ns(entry.item.title)
                                                      action:@selector(menuItemChosen:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = entry.item.id;
        item.indentationLevel = entry.indent;
        [menu addItem:item];
    }

    // Table covers the rows and the empty area below them; the root view
    // covers the status bar
    _tableView.menu = menu;
    self.view.menu = menu;
}

- (std::vector<PanelMenuItem>)contextMenuEntries {
    return contextMenu(settings().stopAfterQueue(), settings().stopAfterQueueOnce());
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    // Settings can also change from the Playback menu or preferences
    for (const PanelMenuItem& entry : [self contextMenuEntries]) {
        NSMenuItem* item = [menu itemWithTag:entry.item.id];
        item.state = entry.item.checked ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = entry.item.enabled;
    }
}

- (void)menuItemChosen:(NSMenuItem*)sender {
    runMenuCommand((int)sender.tag);
}

#pragma mark - Keyboard Handling

- (void)keyDown:(NSEvent*)event {
    const std::optional<jl::KeyInput> key = jl::key(event);
    switch (key ? actionFor(*key) : PanelAction::None) {
        case PanelAction::RemoveSelected: [self removeSelectedItems]; break;
        case PanelAction::PlaySelected: [self playSelectedItem]; break;
        case PanelAction::None: [super keyDown:event]; break;
    }
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

#pragma mark - Accessibility

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityListRole;
}

- (NSString*)accessibilityLabel {
    return jl::ns(accessibilityText(_entries.size()));
}

@end
