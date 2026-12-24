//
//  SimPlaylistColumnsPage.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistColumnsPage.h.
//

#import "SimPlaylistColumnsPage.h"
#import "../Core/ColumnMigration.h"
#include "simplaylist/PrefsText.h"
#include "simplaylist/RowsBand.h"
#include "../Core/CoreNames.h"
#import "../Core/SimPlaylistNotifications.h"
#import "SimPlaylistPrefsPage.h"

#include <algorithm>
#include <cmath>

namespace prefs_text = simplaylist::prefs_text;

// A drag of a shown row, in its own table only. What's dragged is the list's dragged column: the row can move meanwhile.
static NSPasteboardType const kColumnRowType = @"com.jl.simplaylist.column-row";

static NSString *ns(const char *text) {
    return [NSString stringWithUTF8String:text];
}

// A row of List's table or Rows': one of the set's shown columns, one its chooser offers, or one Rows always shows.
@interface SimPlaylistColumnListRow : NSObject
@property (nonatomic, strong) ColumnDefinition *column;
@property (nonatomic) BOOL shown;
@property (nonatomic) BOOL always;
@end

@implementation SimPlaylistColumnListRow
@end

// One of the two tables, as last read. Its rows change only with the table's own reload.
@interface SimPlaylistColumnList : NSObject
@property (nonatomic) ColumnSet set;
@property (nonatomic, strong) SimPlaylistColumnListControls *controls;
@property (nonatomic, copy) NSString *hint;
@property (nonatomic, copy) NSArray<SimPlaylistColumnListRow *> *rows;
@property (nonatomic) BOOL editable;
@property (nonatomic) BOOL refused;  // its last save was: see _customRefused
@property (nonatomic) BOOL sizesToText;
@property (nonatomic, strong, nullable) ColumnDefinition *dragged;
@end

@implementation SimPlaylistColumnList

// The shown columns' rows, which come after those Rows always shows.
- (NSRange)shownRows {
    NSUInteger first = 0, count = 0;
    for (SimPlaylistColumnListRow *row in _rows) {
        if (row.always) first++;
        if (row.shown) count++;
    }
    return NSMakeRange(first, count);
}

@end

@interface SimPlaylistColumnsPage () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                                      SimPlaylistCustomColumnsPageActions>
@end

@implementation SimPlaylistColumnsPage {
    id<SimPlaylistColumnsPageStore> _store;
    BOOL _showsLists;
    NSString *_customHint;
    // The custom columns the table shows, as last read. They change only with its reload, but for an edited entry, which
    // the one saved takes the place of.
    NSMutableArray<ColumnDefinition *> *_custom;
    BOOL _customEditable;
    // The last save of them was refused, which a read alone doesn't foresee (a malformed document whose copy can't be made):
    // the table stays disabled until something else changes or the page is opened again.
    BOOL _customRefused;
    NSArray<SimPlaylistColumnList *> *_lists;
    // What's stored changed, and the tables wait for the end of an edit or for this turn's.
    BOOL _reloadOwed;
}

- (instancetype)initWithStore:(id<SimPlaylistColumnsPageStore>)store showsLists:(BOOL)showsLists {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _store = store;
        _showsLists = showsLists;
        _custom = [NSMutableArray array];
        _lists = @[];
    }
    return self;
}

- (void)loadView {
    // The same frame as SimPlaylist's page (p9-design P9-4, UI/SimPlaylistPrefsPage): a 660 pt page in a scroll view.
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    _controls = _showsLists ? [SimPlaylistPrefsPage buildColumnsInto:page target:self]
                            : [SimPlaylistPrefsPage buildCustomColumnsInto:page target:self];
    _customHint = _controls.hintLabel.stringValue;
    _controls.tableView.dataSource = self;
    _controls.tableView.delegate = self;
    if (_showsLists) {
        _lists = @[[self listOfSet:ColumnSetList controls:_controls.listColumns],
                   [self listOfSet:ColumnSetRows controls:_controls.rowsColumns]];
    }
    [self reload];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleColumnsChanged:)
                                                 name:SimPlaylistColumnsChangedNotification
                                               object:nil];
}

- (SimPlaylistColumnList *)listOfSet:(ColumnSet)set controls:(SimPlaylistColumnListControls *)controls {
    SimPlaylistColumnList *list = [[SimPlaylistColumnList alloc] init];
    list.set = set;
    list.controls = controls;
    list.hint = controls.hintLabel.stringValue;
    list.rows = @[];
    controls.tableView.dataSource = self;
    controls.tableView.delegate = self;
    [controls.tableView registerForDraggedTypes:@[kColumnRowType]];
    return list;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // A page not on screen doesn't follow the posts.
    [self readAgain];
}

#pragma mark - Reading

// A panel's header edit, the other page's change, or a catalogue edit by anything else.
- (void)handleColumnsChanged:(NSNotification *)notification {
    if (notification.object == self || !self.view.window) return;
    if ([self editedField]) {
        _reloadOwed = YES;
    } else {
        [self readAgain];
    }
}

- (void)readAgain {
    _customRefused = NO;
    for (SimPlaylistColumnList *list in _lists) list.refused = NO;
    [self reload];
}

// For a change made from a field's own action: the edit may be moving on to another field, whose editor a reload would take.
- (void)reloadAfterThisTurn {
    _reloadOwed = YES;
    __weak SimPlaylistColumnsPage *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf reloadIfOwed];
    });
}

- (void)reloadIfOwed {
    if (_reloadOwed && ![self editedField]) [self reload];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (_reloadOwed) [self reloadAfterThisTurn];
}

// Escape: the table takes the edit back, and -controlTextDidEndEditing: doesn't come.
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(cancelOperation:) && _reloadOwed) [self reloadAfterThisTurn];
    return NO;
}

// The field of this page being edited, nil for none.
- (NSTextField *)editedField {
    NSResponder *first = self.view.window.firstResponder;
    if (![first isKindOfClass:[NSText class]]) return nil;
    id owner = ((NSText *)first).delegate;
    return [owner isKindOfClass:[NSTextField class]] && [owner isDescendantOf:self.view] ? owner : nil;
}

// A click on a checkbox or on + leaves a field's editor where it is, and the change it makes reads the tables again: the
// edit is ended first, which saves it.
- (void)endEdit {
    NSTextField *field = [self editedField];
    if (field) [field.window makeFirstResponder:nil];
}

// The one way anything here comes to be shown.
- (void)reload {
    _reloadOwed = NO;
    ColumnCatalogueEdit *edit = [_store customColumnEdit];
    [self showCustomColumns:edit];
    if (_lists.count == 0) return;
    NSArray<ColumnDefinition *> *components = [_store componentColumns];
    for (SimPlaylistColumnList *list in _lists) {
        [self showList:list
                  load:[_store loadColumnsOfSet:list.set]
                 items:[ColumnDefinition chooserItemsOfSet:list.set components:components custom:edit.columns]];
    }
}

// A table's line: its hint, or why it can't be used.
static void showLine(NSTextField *label, NSString *hint, BOOL editable) {
    label.stringValue = editable ? hint : ns(prefs_text::kColumnsUnavailable);
    label.textColor = editable ? [NSColor secondaryLabelColor] : [NSColor systemOrangeColor];
}

- (void)showCustomColumns:(ColumnCatalogueEdit *)edit {
    NSTableView *table = _controls.tableView;
    ColumnDefinition *selected = [self selectedCustomColumn];
    _custom = edit.columns;
    _customEditable = edit.saveable && !_customRefused;
    showLine(_controls.hintLabel, _customHint, _customEditable);
    table.enabled = _customEditable;
    [table reloadData];
    const NSUInteger row = selected ? [ColumnDefinition indexOfColumn:selected inColumns:_custom] : NSNotFound;
    [self selectCustomRow:row];
}

- (void)showList:(SimPlaylistColumnList *)list load:(ColumnLayoutLoad *)load items:(NSArray<ColumnDefinition *> *)items {
    NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:load.columns];
    NSMutableArray<SimPlaylistColumnListRow *> *rows = [NSMutableArray array];
    const auto add = [&](ColumnDefinition *column, BOOL isShown, BOOL always) {
        SimPlaylistColumnListRow *row = [[SimPlaylistColumnListRow alloc] init];
        row.column = column;
        row.shown = isShown;
        row.always = always;
        [rows addObject:row];
    };
    if (list.set == ColumnSetRows) {
        for (ColumnDefinition *column in [ColumnDefinition rowsAlwaysShownColumns]) add(column, NO, YES);
    }
    for (ColumnDefinition *column in shown) add(column, YES, NO);
    for (ColumnDefinition *item in items) {
        if ([ColumnDefinition indexOfColumnForChooserItem:item inColumns:shown allItems:items] == NSNotFound) add(item, NO, NO);
    }
    list.rows = rows;
    list.editable = load.persistable && !list.refused;
    list.sizesToText = list.set == ColumnSetRows && [ColumnDefinition rowsSizesToText:shown];
    showLine(list.controls.hintLabel, list.hint, list.editable);
    list.controls.tableView.enabled = list.editable;
    [list.controls.tableView reloadData];
}

#pragma mark - Custom columns

- (ColumnDefinition *)selectedCustomColumn {
    const NSInteger row = _controls.tableView.selectedRow;
    return row >= 0 && row < (NSInteger)_custom.count ? _custom[(NSUInteger)row] : nil;
}

- (void)selectCustomRow:(NSUInteger)row {
    NSTableView *table = _controls.tableView;
    if (row < _custom.count) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    } else {
        [table deselectAll:nil];
    }
    [self updateButtonStates];
}

- (void)updateButtonStates {
    [_controls.addRemoveControl setEnabled:_customEditable forSegment:0];
    [_controls.addRemoveControl setEnabled:(_customEditable && _controls.tableView.selectedRow >= 0) forSegment:1];
}

// One change of the stored custom columns, given them and where the column is among them now, NSNotFound for none to find.
// The saved column, or nil when nothing was: then the tables are read again, and say so if they can't be changed.
- (ColumnDefinition *)changeCustomColumn:(ColumnDefinition *)column
                                    with:(ColumnDefinition * (^)(NSMutableArray<ColumnDefinition *> *columns,
                                                                 NSUInteger at))change {
    ColumnCatalogueEdit *edit = [_store customColumnEdit];
    const NSUInteger at = column ? [ColumnDefinition indexOfColumn:column inColumns:edit.columns] : NSNotFound;
    if (edit.saveable && (!column || at != NSNotFound)) {
        ColumnDefinition *changed = change(edit.columns, at);
        if ([_store saveCustomColumnEdit:edit]) {
            // About both sets: a custom column can be in either.
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:self];
            return changed;
        }
        _customRefused = YES;
    }
    [self reloadAfterThisTurn];
    return nil;
}

- (void)addRemoveClicked:(NSSegmentedControl *)sender {
    const BOOL adds = sender.selectedSegment == 0;
    [self endEdit];
    ColumnDefinition *selected = [self selectedCustomColumn];
    if (!adds && !selected) return;

    ColumnDefinition *saved = [self changeCustomColumn:(adds ? nil : selected)
                                                  with:^(NSMutableArray<ColumnDefinition *> *columns, NSUInteger at) {
        if (!adds) {
            [columns removeObjectAtIndex:at];
            return selected;
        }
        ColumnDefinition *made = [ColumnDefinition columnWithName:@"New Column"
                                                          pattern:@"%field%"
                                                            width:100
                                                        alignment:ColumnAlignmentLeft];
        made.identifier = [ColumnIdPrefixCustom stringByAppendingString:[NSUUID UUID].UUIDString];
        [columns addObject:made];
        return made;
    }];
    if (!saved) return;
    [self reload];
    if (!adds) return;
    const NSUInteger row = [ColumnDefinition indexOfColumn:saved inColumns:_custom];
    [self selectCustomRow:row];
    if (row != NSNotFound) [_controls.tableView scrollRowToVisible:(NSInteger)row];
}

- (void)textFieldChanged:(NSTextField *)sender {
    // Resolve row/column at action time; columnForView: returns -1 for a detached view.
    NSTableView *table = _controls.tableView;
    const NSInteger row = [table rowForView:sender], at = [table columnForView:sender];
    if (row < 0 || row >= (NSInteger)_custom.count || at < 0) return;

    const BOOL names = [table.tableColumns[(NSUInteger)at].identifier isEqualToString:@"name"];
    NSString *text = [sender.stringValue copy];
    ColumnDefinition *edited = _custom[(NSUInteger)row];
    // The end of an edit sends this whether or not it changed anything.
    if ([text isEqualToString:names ? edited.name : edited.pattern]) return;
    [self replaceCustomRow:row with:^(ColumnDefinition *column) {
        // The layouts link to this entry by id, so a rename needs nothing else.
        if (names) {
            column.name = text;
        } else {
            column.pattern = text;
        }
    }];
}

- (void)alignmentChanged:(NSPopUpButton *)sender {
    const NSInteger row = [_controls.tableView rowForView:sender];
    if (row < 0 || row >= (NSInteger)_custom.count) return;
    const ColumnAlignment alignment = (ColumnAlignment)sender.indexOfSelectedItem;
    if (_custom[(NSUInteger)row].alignment == alignment) return;
    [self replaceCustomRow:row with:^(ColumnDefinition *column) {
        column.alignment = alignment;
    }];
}

// A change within one entry. The saved one takes the row's place at once, so the next edit names it as it is now.
- (void)replaceCustomRow:(NSInteger)row with:(void (^)(ColumnDefinition *column))change {
    ColumnDefinition *saved = [self changeCustomColumn:_custom[(NSUInteger)row]
                                                  with:^(NSMutableArray<ColumnDefinition *> *columns, NSUInteger at) {
        change(columns[at]);
        return columns[at];
    }];
    if (!saved) return;
    _custom[(NSUInteger)row] = saved;
    [self reloadAfterThisTurn];
}

- (void)showComponentInfo:(NSButton *)sender {
    [_store showComponentInfo:sender];
}

#pragma mark - List's columns and Rows'

// The list whose table this view is in, and the row it's in there.
- (SimPlaylistColumnList *)listOfView:(NSView *)view row:(SimPlaylistColumnListRow **)outRow {
    for (SimPlaylistColumnList *list in _lists) {
        if (![view isDescendantOf:list.controls.tableView]) continue;
        const NSInteger row = [list.controls.tableView rowForView:view];
        if (row < 0 || row >= (NSInteger)list.rows.count) return nil;
        *outRow = list.rows[(NSUInteger)row];
        return list;
    }
    return nil;
}

- (SimPlaylistColumnList *)listOfTable:(NSTableView *)table {
    for (SimPlaylistColumnList *list in _lists) {
        if (list.controls.tableView == table) return list;
    }
    return nil;
}

// One change of a set's stored layout, given it as it is now. nil, or the same columns in the same order, changes nothing.
// The tables are read again either way.
- (void)changeList:(SimPlaylistColumnList *)list
              with:(NSArray<ColumnDefinition *> * (^)(NSArray<ColumnDefinition *> *layout))change {
    ColumnLayoutLoad *load = [_store loadColumnsOfSet:list.set];
    NSArray<ColumnDefinition *> *changed = load.persistable ? change(load.columns) : nil;
    if (changed && ![changed isEqualToArray:load.columns]) {
        if ([_store saveColumns:changed ofSet:list.set]) {
            NSString *set = list.set == ColumnSetRows ? SimPlaylistColumnsChangedRows : SimPlaylistColumnsChangedList;
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification
                                                                object:self
                                                              userInfo:@{SimPlaylistColumnsChangedSetKey: set}];
        } else {
            list.refused = YES;
        }
    }
    [self reloadAfterThisTurn];
}

- (void)columnCheckClicked:(NSButton *)sender {
    SimPlaylistColumnListRow *row = nil;
    SimPlaylistColumnList *list = [self listOfView:sender row:&row];
    if (!list || row.always) return;
    const BOOL show = sender.state == NSControlStateValueOn;
    [self endEdit];
    [self changeList:list with:^NSArray<ColumnDefinition *> *(NSArray<ColumnDefinition *> *layout) {
        NSArray<ColumnDefinition *> *items =
            [ColumnDefinition chooserItemsOfSet:list.set
                                     components:[self->_store componentColumns]
                                         custom:[self->_store customColumnEdit].columns];
        NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:layout];
        const NSUInteger at = [ColumnDefinition indexOfColumn:row.column inColumns:shown];
        if ((at != NSNotFound) == show) return nil;  // another panel or page did it first
        if (show) {
            const NSUInteger offered = [ColumnDefinition indexOfColumn:row.column inColumns:items];
            if (offered == NSNotFound) return nil;
            return [ColumnDefinition layout:layout togglingItem:items[offered] allItems:items ofSet:list.set];
        }
        return [ColumnDefinition layout:layout togglingItem:shown[at] allItems:items ofSet:list.set];
    }];
}

// What a row's width field shows. A stored width outside the limits shows as it is until it's edited.
static NSString *widthText(ColumnDefinition *column) {
    return [NSString stringWithFormat:@"%.0f", column.width];
}

- (void)columnWidthChanged:(NSTextField *)sender {
    SimPlaylistColumnListRow *row = nil;
    SimPlaylistColumnList *list = [self listOfView:sender row:&row];
    // The end of an edit sends this whether or not it changed anything.
    if (!list || !row.shown || [sender.stringValue isEqualToString:widthText(row.column)]) return;

    NSScanner *scanner = [NSScanner localizedScannerWithString:sender.stringValue];
    double typed = 0;
    if (![scanner scanDouble:&typed] || !scanner.atEnd || !std::isfinite(typed)) {
        sender.stringValue = widthText(row.column);
        return;
    }
    const double width = std::round(std::clamp(typed, simplaylist::rows::kMinColumnWidth, simplaylist::rows::kMaxColumnWidth));
    [self changeList:list with:^NSArray<ColumnDefinition *> *(NSArray<ColumnDefinition *> *layout) {
        NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:layout];
        const NSUInteger at = [ColumnDefinition indexOfColumn:row.column inColumns:shown];
        if (at == NSNotFound) return nil;
        ColumnDefinition *resized = [shown[at] copy];
        resized.width = width;
        NSMutableArray<ColumnDefinition *> *changed = [layout mutableCopy];
        changed[[layout indexOfObjectIdenticalTo:shown[at]]] = resized;
        return changed;
    }];
}

#pragma mark - Dragging a shown row

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    SimPlaylistColumnList *list = [self listOfTable:tableView];
    if (!list.editable || row < 0 || !NSLocationInRange((NSUInteger)row, [list shownRows])) return nil;
    list.dragged = list.rows[(NSUInteger)row].column;
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    [item setString:@"" forType:kColumnRowType];
    return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    SimPlaylistColumnList *list = [self listOfTable:tableView];
    if (!list.editable || !list.dragged || info.draggingSource != tableView) return NSDragOperationNone;
    // Among the shown ones, whatever row the pointer is over.
    const NSRange shown = [list shownRows];
    [tableView setDropRow:std::clamp(row, (NSInteger)shown.location, (NSInteger)NSMaxRange(shown))
            dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView
       acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    SimPlaylistColumnList *list = [self listOfTable:tableView];
    ColumnDefinition *moved = list.dragged;
    list.dragged = nil;
    const NSRange range = [list shownRows];
    if (!moved || info.draggingSource != tableView || row < (NSInteger)range.location || row > (NSInteger)NSMaxRange(range)) {
        return NO;
    }
    ColumnDefinition *next = row < (NSInteger)NSMaxRange(range) ? list.rows[(NSUInteger)row].column : nil;
    [self endEdit];
    [self changeList:list with:^NSArray<ColumnDefinition *> *(NSArray<ColumnDefinition *> *layout) {
        NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:layout];
        const NSUInteger at = [ColumnDefinition indexOfColumn:moved inColumns:shown];
        const NSUInteger before = next ? [ColumnDefinition indexOfColumn:next inColumns:shown] : NSNotFound;
        if (at == NSNotFound || (next && before == NSNotFound)) return nil;
        return [ColumnDefinition columns:layout movingColumn:shown[at] before:next ? shown[before] : nil];
    }];
    return YES;
}

#pragma mark - The tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    SimPlaylistColumnList *list = [self listOfTable:tableView];
    return (NSInteger)(list ? list.rows.count : _custom.count);
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object == _controls.tableView) [self updateButtonStates];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= [self numberOfRowsInTableView:tableView]) return nil;
    SimPlaylistColumnList *list = [self listOfTable:tableView];
    if (list) return [self cellInList:list column:tableColumn row:list.rows[(NSUInteger)row]];

    ColumnDefinition *column = _custom[(NSUInteger)row];
    NSTableCellView *cell = nil;
    if ([tableColumn.identifier isEqualToString:@"align"]) {
        cell = [self popupCellInTable:tableView column:tableColumn];
        NSPopUpButton *popup = cell.subviews.firstObject;
        const NSInteger item = (NSInteger)column.alignment;
        if (item >= 0 && item < popup.numberOfItems) [popup selectItemAtIndex:item];
        popup.enabled = _customEditable;
    } else {
        cell = [self fieldCellInTable:tableView column:tableColumn action:@selector(textFieldChanged:)];
        cell.textField.stringValue = [tableColumn.identifier isEqualToString:@"name"] ? column.name : column.pattern;
        cell.textField.editable = _customEditable;
        cell.textField.textColor = _customEditable ? [NSColor controlTextColor] : [NSColor disabledControlTextColor];
    }
    return cell;
}

- (NSTableCellView *)cellInList:(SimPlaylistColumnList *)list
                         column:(NSTableColumn *)tableColumn
                            row:(SimPlaylistColumnListRow *)row {
    NSTableView *table = list.controls.tableView;
    if ([tableColumn.identifier isEqualToString:@"shown"]) {
        NSTableCellView *cell = [self checkCellInTable:table column:tableColumn];
        NSButton *check = cell.subviews.firstObject;
        check.state = row.shown || row.always ? NSControlStateValueOn : NSControlStateValueOff;
        // As the header's menu: not the last column List shows.
        const BOOL last = list.set == ColumnSetList && row.shown && [list shownRows].length == 1;
        check.enabled = list.editable && !row.always && !last;
        check.accessibilityLabel = row.column.name;
        return cell;
    }

    const BOOL width = [tableColumn.identifier isEqualToString:@"width"];
    NSTableCellView *cell = [self fieldCellInTable:table
                                            column:tableColumn
                                            action:(width ? @selector(columnWidthChanged:) : nil)];
    NSTextField *field = cell.textField;
    const BOOL dims = !list.editable || row.always;
    field.textColor = dims ? [NSColor disabledControlTextColor] : [NSColor controlTextColor];
    if (!width) {
        field.editable = NO;
        field.stringValue = row.column.name;
        return cell;
    }
    field.editable = list.editable && row.shown && !list.sizesToText;
    field.alignment = NSTextAlignmentRight;
    field.accessibilityLabel = [row.column.name stringByAppendingString:@" width"];
    if (row.always) {
        field.stringValue = ns(prefs_text::kAlwaysShown);
    } else if (!row.shown) {
        field.stringValue = @"";
    } else if (list.sizesToText) {
        field.stringValue = ns(prefs_text::kAutoWidth);
        field.textColor = [NSColor disabledControlTextColor];
    } else {
        field.stringValue = widthText(row.column);
    }
    return cell;
}

// The cells, each with its one control, reused by their table column's identifier.
- (NSTableCellView *)cellInTable:(NSTableView *)table
                          column:(NSTableColumn *)column
                           holds:(NSView * (^)(NSRect bounds))make {
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:self];
    if (cell) return cell;
    cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, column.width, 20)];
    cell.identifier = column.identifier;
    NSView *control = make(cell.bounds);
    [cell addSubview:control];
    if ([control isKindOfClass:[NSTextField class]]) cell.textField = (NSTextField *)control;
    return cell;
}

- (NSTableCellView *)fieldCellInTable:(NSTableView *)table column:(NSTableColumn *)column action:(SEL)action {
    return [self cellInTable:table column:column holds:^NSView *(NSRect bounds) {
        NSTextField *field = [[NSTextField alloc] initWithFrame:bounds];
        field.bordered = NO;
        field.drawsBackground = NO;
        field.font = [NSFont systemFontOfSize:13];
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.autoresizingMask = NSViewWidthSizable;
        field.target = action ? self : nil;
        field.action = action;
        // Not on Return alone: a text left by a click elsewhere would show, unsaved, until the next reload took it back.
        ((NSTextFieldCell *)field.cell).sendsActionOnEndEditing = YES;
        field.delegate = self;
        return field;
    }];
}

- (NSTableCellView *)popupCellInTable:(NSTableView *)table column:(NSTableColumn *)column {
    return [self cellInTable:table column:column holds:^NSView *(NSRect bounds) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, -1, NSWidth(bounds), 22) pullsDown:NO];
        popup.bordered = NO;
        popup.font = [NSFont systemFontOfSize:13];
        [popup addItemsWithTitles:@[@"Left", @"Center", @"Right"]];
        popup.autoresizingMask = NSViewWidthSizable;
        popup.target = self;
        popup.action = @selector(alignmentChanged:);
        return popup;
    }];
}

- (NSTableCellView *)checkCellInTable:(NSTableView *)table column:(NSTableColumn *)column {
    return [self cellInTable:table column:column holds:^NSView *(NSRect bounds) {
        NSButton *check = [NSButton checkboxWithTitle:@"" target:self action:@selector(columnCheckClicked:)];
        check.frame = NSMakeRect(4, 3, 18, 18);
        return check;
    }];
}

@end
