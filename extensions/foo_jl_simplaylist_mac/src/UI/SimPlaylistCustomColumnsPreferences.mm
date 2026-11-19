//
//  SimPlaylistCustomColumnsPreferences.mm
//  foo_simplaylist_mac
//
//  Custom Columns preferences page (child of SimPlaylist preferences), in the frame of SimPlaylist's page (P9-4)
//

#import "SimPlaylistCustomColumnsPreferences.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/ColumnMigration.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"
#import "SimPlaylistPrefsPage.h"

@interface SimPlaylistCustomColumnsController () <SimPlaylistCustomColumnsPageActions>
@property (nonatomic, strong) NSTableView *tableView;
// What was loaded and what its saves may do. columns is its list, so an id a save gives is
// on the entry the next edit changes.
@property (nonatomic, strong) ColumnCatalogueEdit *edit;
@property (nonatomic, strong) NSMutableArray<ColumnDefinition *> *columns;
@property (nonatomic, strong) NSSegmentedControl *addRemoveControl;
@property (nonatomic, strong) SimPlaylistCustomColumnsControls *controls;
@end

@implementation SimPlaylistCustomColumnsController

- (void)loadView {
    // The same frame as SimPlaylist's page (p9-design P9-4, UI/SimPlaylistPrefsPage): a 660 pt page in a scroll view, the
    // table in one full-width card with the +/- under it.
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    SimPlaylistCustomColumnsControls *controls = [SimPlaylistPrefsPage buildCustomColumnsInto:page target:self];
    _controls = controls;
    _tableView = controls.tableView;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _addRemoveControl = controls.addRemoveControl;

    // Load data
    [self loadColumns];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // kCustomColumns can change while this page exists. Without a reload the next
    // edit writes the stale array back over the newer state.
    [self loadColumns];
}

- (void)loadColumns {
    _edit = [ColumnDefinition customColumnEdit];
    _columns = _edit.columns;
    [_tableView reloadData];
    [self updateButtonStates];
}

- (void)saveColumns {
    if ([ColumnDefinition saveCustomColumnEdit:_edit]) {
        // Post notification so SimPlaylist can update
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:nil];
    } else if (!_edit.saveable) {
        // This list was put together without all of what's stored, so it can't replace it, and
        // the edit on it goes. Reads that work now bring the whole list back to edit.
        FB2K_console_formatter() << "[SimPlaylist] Custom column edit dropped: the list couldn't be read when it was opened";
        [self loadColumns];
    }
}

- (void)updateButtonStates {
    [_addRemoveControl setEnabled:(_tableView.selectedRow >= 0) forSegment:1];
}

#pragma mark - Actions

- (void)addRemoveClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) {
        [self addColumn];
    } else {
        [self removeColumn];
    }
}

- (void)addColumn {
    ColumnDefinition *newCol = [ColumnDefinition columnWithName:@"New Column"
                                                        pattern:@"%field%"
                                                          width:100
                                                      alignment:ColumnAlignmentLeft];
    newCol.identifier = [ColumnIdPrefixCustom stringByAppendingString:[NSUUID UUID].UUIDString];
    [_columns addObject:newCol];
    [_tableView reloadData];

    // Select and edit the new row
    NSInteger newRow = _columns.count - 1;
    [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:newRow] byExtendingSelection:NO];
    [_tableView scrollRowToVisible:newRow];

    [self saveColumns];
    [self updateButtonStates];
}

- (void)removeColumn {
    NSInteger row = _tableView.selectedRow;
    if (row >= 0 && row < (NSInteger)_columns.count) {
        [_columns removeObjectAtIndex:row];
        [_tableView reloadData];
        [self saveColumns];
        [self updateButtonStates];
    }
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _columns.count;
}

#pragma mark - NSTableViewDelegate

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_columns.count) return nil;

    ColumnDefinition *col = _columns[row];
    NSString *identifier = tableColumn.identifier;

    if ([identifier isEqualToString:@"name"]) {
        NSTableCellView *cellView = [tableView makeViewWithIdentifier:@"NameCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, 20)];
            cellView.identifier = @"NameCell";

            NSTextField *textField = [[NSTextField alloc] initWithFrame:cellView.bounds];
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = YES;
            textField.font = [NSFont systemFontOfSize:13];
            textField.lineBreakMode = NSLineBreakByTruncatingTail;
            textField.autoresizingMask = NSViewWidthSizable;
            textField.target = self;
            textField.action = @selector(textFieldChanged:);
            cellView.textField = textField;
            [cellView addSubview:textField];
        }
        cellView.textField.stringValue = col.name ?: @"";
        cellView.objectValue = @(row);
        return cellView;
    }
    else if ([identifier isEqualToString:@"align"]) {
        NSTableCellView *cellView = [tableView makeViewWithIdentifier:@"AlignCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, 20)];
            cellView.identifier = @"AlignCell";

            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, -1, tableColumn.width, 22) pullsDown:NO];
            popup.bordered = NO;
            popup.font = [NSFont systemFontOfSize:13];
            [popup addItemsWithTitles:@[@"Left", @"Center", @"Right"]];
            popup.autoresizingMask = NSViewWidthSizable;
            popup.target = self;
            popup.action = @selector(alignmentChanged:);
            [cellView addSubview:popup];
        }
        // Recycled cell views come back from makeViewWithIdentifier:; nothing
        // guarantees the first subview is still the popup.
        NSView *firstSubview = cellView.subviews.firstObject;
        NSPopUpButton *popup = [firstSubview isKindOfClass:[NSPopUpButton class]]
            ? (NSPopUpButton *)firstSubview : nil;
        NSInteger alignmentItem = (NSInteger)col.alignment;
        if (popup && alignmentItem >= 0 && alignmentItem < popup.numberOfItems) {
            [popup selectItemAtIndex:alignmentItem];
        }
        cellView.objectValue = @(row);
        return cellView;
    }
    else if ([identifier isEqualToString:@"pattern"]) {
        NSTableCellView *cellView = [tableView makeViewWithIdentifier:@"PatternCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, 20)];
            cellView.identifier = @"PatternCell";

            NSTextField *textField = [[NSTextField alloc] initWithFrame:cellView.bounds];
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = YES;
            textField.font = [NSFont systemFontOfSize:13];
            textField.lineBreakMode = NSLineBreakByTruncatingTail;
            textField.autoresizingMask = NSViewWidthSizable;
            textField.target = self;
            textField.action = @selector(textFieldChanged:);
            cellView.textField = textField;
            [cellView addSubview:textField];
        }
        cellView.textField.stringValue = col.pattern ?: @"";
        cellView.objectValue = @(row);
        return cellView;
    }

    return nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateButtonStates];
}

#pragma mark - Cell Editing

- (void)textFieldChanged:(NSTextField *)sender {
    // Resolve row/column at action time; the objectValue snapshot taken at
    // cell creation goes stale when rows are added or removed, and
    // columnForView: returns -1 for a detached view.
    NSInteger row = [_tableView rowForView:sender];
    if (row < 0 || row >= (NSInteger)_columns.count) return;

    NSInteger column = [_tableView columnForView:sender];
    if (column < 0) return;
    NSTableColumn *tableColumn = _tableView.tableColumns[column];

    if ([tableColumn.identifier isEqualToString:@"name"]) {
        // The layout links to this entry by id, so a rename needs nothing else.
        _columns[row].name = sender.stringValue;
    } else if ([tableColumn.identifier isEqualToString:@"pattern"]) {
        _columns[row].pattern = sender.stringValue;
    }
    [self saveColumns];
}

- (void)alignmentChanged:(NSPopUpButton *)sender {
    // Same stale-identity concern as textFieldChanged: above.
    NSInteger row = [_tableView rowForView:sender];
    if (row < 0 || row >= (NSInteger)_columns.count) return;

    _columns[row].alignment = (ColumnAlignment)sender.indexOfSelectedItem;
    [self saveColumns];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

#if SIMPLAYLIST_PROBE
- (SimPlaylistCustomColumnsControls *)probeControls {
    return _controls;
}
#endif

@end

// ==================== PREFERENCES PAGE REGISTRATION ====================

namespace {

// GUID for SimPlaylist main preferences (parent)
static const GUID guid_simplaylist_preferences =
    { 0x8a9e2c41, 0x3b7d, 0x4f52, { 0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a } };

// GUID for custom columns preferences (child)
static const GUID guid_simplaylist_custom_columns =
    { 0x7b8e1c32, 0x4a6d, 0x5e43, { 0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b } };

class simplaylist_custom_columns_page : public preferences_page_v2 {
public:
    const char* get_name() override {
        return "Custom Columns";
    }

    GUID get_guid() override {
        return guid_simplaylist_custom_columns;
    }

    GUID get_parent_guid() override {
        return guid_simplaylist_preferences;  // Child of SimPlaylist
    }

    double get_sort_priority() override {
        return 0;
    }

    service_ptr instantiate() override {
        SimPlaylistCustomColumnsController *vc = [[SimPlaylistCustomColumnsController alloc] init];
        return fb2k::wrapNSObject(vc);
    }
};

FB2K_SERVICE_FACTORY(simplaylist_custom_columns_page);

} // namespace
