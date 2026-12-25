//
//  LinkFoldersController.mm
//  foo_plorg_mac
//
//  Editing the folder rules. See LinkFoldersController.h.
//

#import "LinkFoldersController.h"

#import "../Core/MirrorStatusService.h"
#import "../Integration/LinkService.h"

#include "Bridge.h"
#include "plorg/FolderRuleEditor.h"

#include <optional>

using namespace jl::plorg;

static const CGFloat kFoldersMargin = 20;

@interface PlorgLinkFoldersController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation PlorgLinkFoldersController {
    std::optional<FolderRuleEditor> _editor;
    NSTableView *_table;
    NSTextField *_message;
    NSProgressIndicator *_spinner;
    NSButton *_remove, *_suggest;
}

+ (void)presentIn:(NSWindow *)window {
    PlorgLinkFoldersController *me = [[self alloc] init];
    [me load];
    // The block keeps this object alive until the sheet is closed.
    [window beginSheet:me.window completionHandler:^(NSModalResponse response) {
        (void)response;
        (void)me;
    }];
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 380)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.contentMinSize = NSMakeSize(520, 300);
    if ((self = [super initWithWindow:window])) {
        __weak PlorgLinkFoldersController *weakSelf = self;
        _editor.emplace(
            FolderRuleEditor::Services{playlistLinks(), localVolumes,
                                       [](const std::string &path) { return jl::str(jl::ns(path).stringByAbbreviatingWithTildeInPath); },
                                       [](const std::string &path) { return jl::str(jl::ns(path).stringByExpandingTildeInPath); }},
            FolderRuleEditor::View{[weakSelf] { [weakSelf loaded]; }, [weakSelf] { [weakSelf refresh]; }});
        [self buildWindow];
    }
    return self;
}

#pragma mark Building

- (void)addColumn:(NSString *)identifier title:(NSString *)title width:(CGFloat)width {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = title;
    column.width = width;
    column.minWidth = 70;
    [_table addTableColumn:column];
}

- (NSButton *)iconButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                                          target:self action:action];
    button.toolTip = label;
    button.accessibilityLabel = label;
    [button.widthAnchor constraintEqualToConstant:32].active = YES;
    return button;
}

static NSView *space() {
    NSView *view = [[NSView alloc] init];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

static NSStackView *horizontal(NSArray<NSView *> *views) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = 8;
    return row;
}

- (void)buildWindow {
    NSTextField *title = [NSTextField labelWithString:@"Traktor folders"];
    title.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    NSTextField *hint = [NSTextField wrappingLabelWithString:
        @"Where foobar2000 finds the files on Traktor's disks. Leave the folder on the disk empty for the whole disk. "
         "Tracks that are new to Traktor are looked up in the folders ticked under New tracks."];
    hint.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    hint.textColor = [NSColor secondaryLabelColor];

    _table = [[NSTableView alloc] init];
    [self addColumn:@"volume" title:@"Traktor disk" width:130];
    [self addColumn:@"prefix" title:@"Folder on it" width:150];
    [self addColumn:@"folder" title:@"foobar2000 folder" width:200];
    [self addColumn:@"newTracks" title:@"New tracks" width:74];
    [_table tableColumnWithIdentifier:@"newTracks"].resizingMask = NSTableColumnNoResizing;
    _table.rowHeight = 24;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    _table.accessibilityLabel = @"Traktor folders";
    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:90].active = YES;

    NSButton *add = [self iconButton:@"plus" label:@"Add folder" action:@selector(add:)];
    _remove = [self iconButton:@"minus" label:@"Remove folder" action:@selector(remove:)];
    _suggest = [NSButton buttonWithTitle:@"Suggest" target:self action:@selector(suggest:)];
    _suggest.toolTip = @"Replaces the list with what Traktor's collection and the Mirror SSD settings suggest.";
    _spinner = [[NSProgressIndicator alloc] init];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _message = [NSTextField wrappingLabelWithString:@""];
    _message.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    _message.hidden = YES;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    cancel.keyEquivalent = @"\e";
    NSButton *save = [NSButton buttonWithTitle:@"Save" target:self action:@selector(save:)];
    save.keyEquivalent = @"\r";

    NSStackView *edit = horizontal(@[add, _remove, space(), _spinner, _suggest]);
    NSArray<NSView *> *rows = @[title, hint, scroll, edit, _message, horizontal(@[space(), cancel, save])];
    NSStackView *stack = [NSStackView stackViewWithViews:rows];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 10;
    [stack setCustomSpacing:4 afterView:title];
    [stack setCustomSpacing:16 afterView:edit];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *content = self.window.contentView;
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:kFoldersMargin],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kFoldersMargin],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kFoldersMargin],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kFoldersMargin],
    ]];
    for (NSView *row in rows) {
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        [row setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
        if (row != scroll) {
            [row setContentHuggingPriority:NSLayoutPriorityRequired - 1
                            forOrientation:NSLayoutConstraintOrientationVertical];
        }
    }
    self.window.initialFirstResponder = _table;
    [self selectionChanged];
}

- (void)refresh {
    const FolderRuleEditor::Message &message = _editor->message();
    _message.stringValue = jl::ns(message.text);
    _message.textColor = message.problem ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
    _message.hidden = message.text.empty();
    _suggest.enabled = !_editor->busy();
    if (_editor->busy()) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
}

- (void)loaded {
    [_table reloadData];
    [self selectionChanged];
}

#pragma mark Loading and saving

- (void)load {
    _editor->load();
}

- (void)suggest:(id)sender {
    (void)sender;
    _editor->suggest();
}

// Ends editing, so that the editor has what was typed.
- (void)endEditing {
    if (self.window.firstResponder != _table) [self.window makeFirstResponder:_table];
}

- (void)save:(id)sender {
    (void)sender;
    [self endEditing];
    if (const auto wrong = _editor->save()) {
        NSBeep();
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:*wrong] byExtendingSelection:NO];
        [self refresh];
        return;
    }
    [self.window.sheetParent endSheet:self.window];
}

- (void)cancel:(id)sender {
    (void)sender;
    [self.window.sheetParent endSheet:self.window];
}

#pragma mark Editing

- (void)add:(id)sender {
    (void)sender;
    [self endEditing];
    const NSInteger row = (NSInteger)_editor->add();
    [_table reloadData];
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
    [_table editColumn:0 row:row withEvent:nil select:YES];
}

- (void)remove:(id)sender {
    (void)sender;
    [self endEditing];
    const NSInteger row = _table.selectedRow;
    if (row < 0) return;
    const auto next = _editor->remove((size_t)row);
    [_table reloadData];
    if (next) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:*next] byExtendingSelection:NO];
    [self selectionChanged];
}

- (void)selectionChanged {
    _remove.enabled = _table.selectedRow >= 0;
}

static FolderRuleEditor::Column columnOf(NSString *identifier) {
    if ([identifier isEqualToString:@"prefix"]) return FolderRuleEditor::Column::Prefix;
    if ([identifier isEqualToString:@"folder"]) return FolderRuleEditor::Column::Folder;
    return FolderRuleEditor::Column::Disk;
}

- (void)textChanged:(NSTextField *)field {
    const NSInteger row = [_table rowForView:field];
    if (row >= 0) _editor->setText((size_t)row, columnOf(field.identifier), jl::str(field.stringValue));
}

- (void)newTracksChanged:(NSButton *)tick {
    const NSInteger row = [_table rowForView:tick];
    if (row >= 0) _editor->setNewTracks((size_t)row, tick.state == NSControlStateValueOn);
}

#pragma mark The table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return (NSInteger)_editor->rows().size();
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    [self selectionChanged];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const FolderRule &rule = _editor->rows()[(size_t)row];
    const BOOL isTick = [column.identifier isEqualToString:@"newTracks"];
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:nil];
    if (!cell) cell = isTick ? [self tickCell] : [self textCell:column];
    if (isTick) {
        NSButton *tick = cell.subviews.firstObject;
        tick.state = rule.newTracks ? NSControlStateValueOn : NSControlStateValueOff;
    } else {
        const FolderRuleEditor::Column kind = columnOf(column.identifier);
        cell.textField.stringValue = jl::ns(kind == FolderRuleEditor::Column::Prefix   ? rule.prefix
                                            : kind == FolderRuleEditor::Column::Folder ? rule.folder
                                                                                       : rule.volume);
    }
    return cell;
}

- (NSTableCellView *)tickCell {
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    cell.identifier = @"newTracks";
    NSButton *tick = [NSButton checkboxWithTitle:@"" target:self action:@selector(newTracksChanged:)];
    tick.accessibilityLabel = @"New tracks";
    tick.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:tick];
    [NSLayoutConstraint activateConstraints:@[
        [tick.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
        [tick.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

- (NSTableCellView *)textCell:(NSTableColumn *)column {
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    cell.identifier = column.identifier;
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.identifier = column.identifier;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.lineBreakMode = [column.identifier isEqualToString:@"folder"] ? NSLineBreakByTruncatingMiddle
                                                                        : NSLineBreakByTruncatingTail;
    if ([column.identifier isEqualToString:@"prefix"]) field.placeholderString = @"Whole disk";
    field.allowsExpansionToolTips = YES;
    field.cell.sendsActionOnEndEditing = YES;
    field.target = self;
    field.action = @selector(textChanged:);
    field.accessibilityLabel = column.title;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [cell addSubview:field];
    cell.textField = field;
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
        [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

@end
