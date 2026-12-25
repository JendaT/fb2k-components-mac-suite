//
//  SimPlaylistColumnsPage.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistColumnsPage.h.
//

#import "SimPlaylistColumnsPage.h"

#include "Bridge.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"
#import "../Core/SimPlaylistNotifications.h"
#import "SimPlaylistPrefsPage.h"

#include <memory>
#include <optional>

using columns::Set;
namespace prefs_text = jl::simplaylist::prefs_text;

// A drag of a shown row, in its own table only. What's dragged is the page's to know: the row can move meanwhile.
static NSPasteboardType const kColumnRowType = @"com.jl.simplaylist.column-row";

// A name or pattern as its field shows it, whole, so that a field left as it was reads as unchanged.
static NSString *shownText(const std::string &text) {
    return jl::nsWhole(text) ?: @"";
}

// What a field holds. Half a character, which the documents can't have, goes on as bytes that aren't UTF-8: the save is refused.
static std::string typedText(NSTextField *field) {
    return jl::strictStr(field.stringValue).value_or("\xFF");
}

static void showLine(NSTextField *label, ColumnsPage::Line line) {
    label.stringValue = @(line.text);
    label.textColor = line.warning ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor];
}

@interface SimPlaylistColumnsPage () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                                      SimPlaylistCustomColumnsPageActions>
@end

@implementation SimPlaylistColumnsPage {
    std::unique_ptr<ColumnsPage> _page;
    void (^_showInfo)(NSButton *sender);
    BOOL _showsLists;
    BOOL _showing;  // the table's selection is being set, not chosen
}

- (instancetype)initWithStore:(ColumnsPageStore)store
                     executor:(jl::Executor &)executor
                   showsLists:(BOOL)showsLists
                     showInfo:(void (^)(NSButton *sender))showInfo {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _showsLists = showsLists;
        _showInfo = [showInfo copy];
        __weak SimPlaylistColumnsPage *weakSelf = self;
        _page = std::make_unique<ColumnsPage>(std::move(store), executor, (bool)showsLists, ColumnsPage::Host{
            .changed = [weakSelf](std::optional<Set> set) { [weakSelf tellOf:set]; },
            .show = [weakSelf] { [weakSelf show]; },
            .reveal = [weakSelf](std::size_t row) { [weakSelf.controls.tableView scrollRowToVisible:(NSInteger)row]; },
            .editing = [weakSelf] { return [weakSelf editedField] != nil; },
            .endEditing = [weakSelf] { [weakSelf endEdit]; },
        });
    }
    return self;
}

- (void)loadView {
    // The same frame as SimPlaylist's page (p9-design P9-4, UI/SimPlaylistPrefsPage): a 660 pt page in a scroll view.
    NSView *page = [SimPlaylistPrefsPage newPage];
    self.view = [SimPlaylistPrefsPage scrollViewForPage:page];
    _controls = _showsLists ? [SimPlaylistPrefsPage buildColumnsInto:page target:self]
                            : [SimPlaylistPrefsPage buildCustomColumnsInto:page target:self];
    _controls.tableView.dataSource = self;
    _controls.tableView.delegate = self;
    for (SimPlaylistColumnListControls *list in [self lists]) {
        list.tableView.dataSource = self;
        list.tableView.delegate = self;
        [list.tableView registerForDraggedTypes:@[kColumnRowType]];
    }
    _page->open();

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleColumnsChanged:)
                                                 name:SimPlaylistColumnsChangedNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // A page not on screen doesn't follow the posts.
    _page->open();
}

// A panel's header edit, the other page's change, or a catalogue edit by anything else.
- (void)handleColumnsChanged:(NSNotification *)notification {
    if (notification.object != self && self.view.window) _page->changedElsewhere();
}

- (void)tellOf:(std::optional<Set>)set {
    NSDictionary *about = nil;
    if (set) {
        about = @{SimPlaylistColumnsChangedSetKey: *set == Set::Rows ? SimPlaylistColumnsChangedRows : SimPlaylistColumnsChangedList};
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:self userInfo:about];
}

#pragma mark - Editing

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    _page->editingEnded();
}

// Escape: the table takes the edit back, and -controlTextDidEndEditing: doesn't come.
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(cancelOperation:)) _page->editingEnded();
    return NO;
}

// The field of this page being edited, nil for none.
- (NSTextField *)editedField {
    NSResponder *first = self.view.window.firstResponder;
    if (![first isKindOfClass:[NSText class]]) return nil;
    id owner = ((NSText *)first).delegate;
    return [owner isKindOfClass:[NSTextField class]] && [owner isDescendantOf:self.view] ? owner : nil;
}

// A click on a checkbox or on + leaves a field's editor where it is.
- (void)endEdit {
    NSTextField *field = [self editedField];
    if (field) [field.window makeFirstResponder:nil];
}

#pragma mark - Showing

- (NSArray<SimPlaylistColumnListControls *> *)lists {
    return _showsLists ? @[_controls.listColumns, _controls.rowsColumns] : @[];
}

- (void)show {
    NSTableView *table = _controls.tableView;
    showLine(_controls.hintLabel, _page->customLine());
    table.enabled = _page->customEditable();
    const std::optional<std::size_t> selected = _page->selected();
    _showing = YES;
    [table reloadData];
    if (selected) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:*selected] byExtendingSelection:NO];
    } else {
        [table deselectAll:nil];
    }
    _showing = NO;
    [self updateButtonStates];
    for (SimPlaylistColumnListControls *list in [self lists]) {
        const Set set = *[self setOfTable:list.tableView];
        showLine(list.hintLabel, _page->line(set));
        list.tableView.enabled = _page->editable(set);
        [list.tableView reloadData];
    }
}

- (void)updateButtonStates {
    [_controls.addRemoveControl setEnabled:_page->customEditable() forSegment:0];
    [_controls.addRemoveControl setEnabled:_page->canRemove() forSegment:1];
}

// Whose columns the table has, none for the custom ones.
- (std::optional<Set>)setOfTable:(NSTableView *)table {
    if (!_showsLists || table == _controls.tableView) return std::nullopt;
    return table == _controls.rowsColumns.tableView ? Set::Rows : Set::List;
}

#pragma mark - Changes

- (void)addRemoveClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) {
        _page->add();
    } else {
        _page->remove();
    }
}

- (void)textFieldChanged:(NSTextField *)sender {
    // Resolve row/column at action time; columnForView: returns -1 for a detached view.
    NSTableView *table = _controls.tableView;
    const NSInteger row = [table rowForView:sender], at = [table columnForView:sender];
    if (row < 0 || at < 0) return;
    if ([table.tableColumns[(NSUInteger)at].identifier isEqualToString:@(columns_page::kName)]) {
        _page->rename((std::size_t)row, typedText(sender));
    } else {
        _page->setPattern((std::size_t)row, typedText(sender));
    }
}

- (void)alignmentChanged:(NSPopUpButton *)sender {
    const NSInteger row = [_controls.tableView rowForView:sender], item = sender.indexOfSelectedItem;
    if (row >= 0 && item >= 0) _page->setAlignment((std::size_t)row, (columns::Alignment)item);
}

- (void)showComponentInfo:(NSButton *)sender {
    _showInfo(sender);
}

// The list whose table this view is in, and the row it's in there.
- (std::optional<Set>)setOfView:(NSView *)view row:(std::size_t *)outRow {
    for (SimPlaylistColumnListControls *list in [self lists]) {
        if (![view isDescendantOf:list.tableView]) continue;
        const NSInteger row = [list.tableView rowForView:view];
        if (row < 0) return std::nullopt;
        *outRow = (std::size_t)row;
        return [self setOfTable:list.tableView];
    }
    return std::nullopt;
}

- (void)columnCheckClicked:(NSButton *)sender {
    std::size_t row = 0;
    if (const auto set = [self setOfView:sender row:&row]) _page->check(*set, row, sender.state == NSControlStateValueOn);
}

- (void)columnWidthChanged:(NSTextField *)sender {
    std::size_t row = 0;
    const auto set = [self setOfView:sender row:&row];
    if (!set) return;
    NSScanner *scanner = [NSScanner localizedScannerWithString:sender.stringValue];
    double number = 0;
    const bool reads = [scanner scanDouble:&number] && scanner.atEnd;
    if (!_page->changeWidth(*set, row, jl::str(sender.stringValue), reads ? std::optional(number) : std::nullopt)) {
        sender.stringValue = jl::ns(_page->look(*set, row).width);
    }
}

#pragma mark - Dragging a shown row

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    const auto set = [self setOfTable:tableView];
    if (!set || row < 0 || !_page->beginDrag(*set, (std::size_t)row)) return nil;
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    [item setString:@"" forType:kColumnRowType];
    return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    const auto set = [self setOfTable:tableView];
    if (!set || info.draggingSource != tableView) return NSDragOperationNone;
    const std::optional<std::size_t> above = _page->dropRow(*set, row);
    if (!above) return NSDragOperationNone;
    [tableView setDropRow:(NSInteger)*above dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView
       acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    const auto set = [self setOfTable:tableView];
    if (!set) return NO;
    if (info.draggingSource == tableView) return _page->drop(*set, row);
    _page->endDrag(*set);
    return NO;
}

#pragma mark - The tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    const auto set = [self setOfTable:tableView];
    return (NSInteger)(set ? _page->rows(*set).size() : _page->custom().size());
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSTableView *table = _controls.tableView;
    if (_showing || notification.object != table) return;
    _page->select(table.selectedRow < 0 ? std::nullopt : std::optional((std::size_t)table.selectedRow));
    [self updateButtonStates];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= [self numberOfRowsInTableView:tableView]) return nil;
    if (const auto set = [self setOfTable:tableView]) {
        return [self cellInTable:tableView ofSet:*set column:tableColumn row:(std::size_t)row];
    }

    const columns::Column &column = *_page->custom()[(std::size_t)row];
    const BOOL editable = _page->customEditable();
    NSTableCellView *cell = nil;
    if ([tableColumn.identifier isEqualToString:@(columns_page::kAlign)]) {
        cell = [self popupCellInTable:tableView column:tableColumn];
        NSPopUpButton *popup = cell.subviews.firstObject;
        [popup selectItemAtIndex:(NSInteger)column.alignment];
        popup.enabled = editable;
    } else {
        cell = [self fieldCellInTable:tableView column:tableColumn action:@selector(textFieldChanged:)];
        const BOOL name = [tableColumn.identifier isEqualToString:@(columns_page::kName)];
        cell.textField.stringValue = shownText(name ? column.name : column.pattern());
        cell.textField.editable = editable;
        cell.textField.textColor = editable ? [NSColor controlTextColor] : [NSColor disabledControlTextColor];
    }
    return cell;
}

- (NSTableCellView *)cellInTable:(NSTableView *)table ofSet:(Set)set column:(NSTableColumn *)tableColumn row:(std::size_t)row {
    const ColumnsPage::Look look = _page->look(set, row);
    NSString *name = shownText(_page->rows(set)[row].column->name);
    if ([tableColumn.identifier isEqualToString:@(columns_page::kShown)]) {
        NSTableCellView *cell = [self checkCellInTable:table column:tableColumn];
        NSButton *check = cell.subviews.firstObject;
        check.state = look.checked ? NSControlStateValueOn : NSControlStateValueOff;
        check.enabled = look.checkEnabled;
        check.accessibilityLabel = name;
        return cell;
    }

    const BOOL width = [tableColumn.identifier isEqualToString:@(columns_page::kWidth)];
    NSTableCellView *cell = [self fieldCellInTable:table
                                            column:tableColumn
                                            action:(width ? @selector(columnWidthChanged:) : nil)];
    NSTextField *field = cell.textField;
    field.textColor = (width ? look.widthDim : look.nameDim) ? [NSColor disabledControlTextColor] : [NSColor controlTextColor];
    field.editable = width && look.widthEditable;
    field.stringValue = width ? jl::ns(look.width) : name;
    if (width) {
        field.alignment = NSTextAlignmentRight;
        field.accessibilityLabel = jl::ns(look.widthLabel);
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
        for (const char *item : prefs_text::kColumnAlignmentItems) [popup addItemWithTitle:@(item)];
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
