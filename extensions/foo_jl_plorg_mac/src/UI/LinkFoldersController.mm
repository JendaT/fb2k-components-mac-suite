//
//  LinkFoldersController.mm
//  foo_plorg_mac
//
//  Editing the folder rules. See LinkFoldersController.h.
//

#import "LinkFoldersController.h"

#import "../Core/MirrorStatusService.h"
#import "../Integration/LinkService.h"

using plorg_link::FolderRule;

static const CGFloat kFoldersMargin = 20;

static NSString *nsString(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

static std::string utf8(NSString *s) {
    const char *c = s.UTF8String;
    return c ? c : "";
}

static NSString *trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

@interface PlorgLinkFoldersController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation PlorgLinkFoldersController {
    std::vector<FolderRule> _rules;  // folder: as typed, with or without "~"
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
    if ((self = [super initWithWindow:window])) [self buildWindow];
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

- (void)showMessage:(NSString *)text problem:(BOOL)problem {
    _message.stringValue = text ?: @"";
    _message.textColor = problem ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
    _message.hidden = text.length == 0;
}

#pragma mark Loading and saving

- (void)load {
    std::vector<FolderRule> saved;
    if ([[PlorgLinkService shared] getSavedFolderRules:saved]) [self show:saved];
    else [self suggest:nil];
}

- (void)show:(const std::vector<FolderRule> &)rules {
    _rules = rules;
    for (FolderRule &rule : _rules) rule.folder = utf8(nsString(rule.folder).stringByAbbreviatingWithTildeInPath);
    [_table reloadData];
    [self selectionChanged];
}

- (void)suggest:(id)sender {
    (void)sender;
    _suggest.enabled = NO;
    [_spinner startAnimation:nil];
    [self showMessage:@"Reading Traktor's collection..." problem:NO];
    __weak PlorgLinkFoldersController *weakSelf = self;
    [[PlorgLinkService shared] suggestFolderRules:^(std::vector<FolderRule> rules, NSString *error) {
        [weakSelf suggested:rules error:error];
    }];
}

- (void)suggested:(const std::vector<FolderRule> &)rules error:(NSString *)error {
    _suggest.enabled = YES;
    [_spinner stopAnimation:nil];
    if (error) {
        [self showMessage:error problem:YES];
        return;
    }
    [self showMessage:@"Suggested from Traktor's collection." problem:NO];
    [self show:rules];
}

// Ends editing, so that what was typed is in _rules.
- (void)endEditing {
    if (self.window.firstResponder != _table) [self.window makeFirstResponder:_table];
}

- (void)save:(id)sender {
    (void)sender;
    [self endEditing];
    std::vector<FolderRule> rules;
    for (size_t i = 0; i < _rules.size(); i++) {
        FolderRule rule = _rules[i];
        if (rule.volume.empty() && rule.prefix.empty() && rule.folder.empty()) continue;
        NSString *folder = nsString(rule.folder).stringByExpandingTildeInPath;
        NSString *problem = nil;
        if (rule.volume.empty()) problem = @"Enter the name of the Traktor disk.";
        else if (!folder.absolutePath) problem = @"Enter the whole path of the foobar2000 folder, from / or ~/.";
        if (problem) {
            NSBeep();
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            [self showMessage:problem problem:YES];
            return;
        }
        rule.folder = utf8(folder);
        rules.push_back(std::move(rule));
    }
    [[PlorgLinkService shared] saveFolderRules:rules];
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
    _rules.push_back(FolderRule());
    [_table reloadData];
    const NSInteger row = (NSInteger)_rules.size() - 1;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
    [_table editColumn:0 row:row withEvent:nil select:YES];
}

- (void)remove:(id)sender {
    (void)sender;
    [self endEditing];
    const NSInteger row = _table.selectedRow;
    if (row < 0 || row >= (NSInteger)_rules.size()) return;
    _rules.erase(_rules.begin() + row);
    [_table reloadData];
    if (!_rules.empty()) {
        const NSUInteger next = std::min((NSUInteger)row, (NSUInteger)_rules.size() - 1);
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:next] byExtendingSelection:NO];
    }
    [self selectionChanged];
}

- (void)selectionChanged {
    _remove.enabled = _table.selectedRow >= 0;
}

- (FolderRule *)ruleFor:(NSView *)view {
    const NSInteger row = [_table rowForView:view];
    return row >= 0 && row < (NSInteger)_rules.size() ? &_rules[(size_t)row] : nullptr;
}

- (void)textChanged:(NSTextField *)field {
    FolderRule *rule = [self ruleFor:field];
    if (!rule) return;
    const std::string text = utf8(trimmed(field.stringValue));
    if ([field.identifier isEqualToString:@"prefix"]) {
        rule->prefix = text;
    } else if ([field.identifier isEqualToString:@"folder"]) {
        rule->folder = text;
    } else if (text != rule->volume) {
        rule->volume = text;
        rule->volumeUUID = [self uuidOfDisk:trimmed(field.stringValue)];
    }
}

// So that a disk is known again should it get another name.
- (std::string)uuidOfDisk:(NSString *)name {
    for (NSDictionary<NSString *, NSString *> *disk in [PlorgMirrorStatusService connectedLocalVolumes]) {
        if ([disk[PlorgMirrorVolumeNameKey] isEqualToString:name]) return utf8(disk[PlorgMirrorVolumeUUIDKey]);
    }
    return "";
}

- (void)newTracksChanged:(NSButton *)tick {
    if (FolderRule *rule = [self ruleFor:tick]) rule->newTracks = tick.state == NSControlStateValueOn;
}

#pragma mark The table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return (NSInteger)_rules.size();
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    [self selectionChanged];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const FolderRule &rule = _rules[(size_t)row];
    const BOOL isTick = [column.identifier isEqualToString:@"newTracks"];
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:nil];
    if (!cell) cell = isTick ? [self tickCell] : [self textCell:column];
    if (isTick) {
        NSButton *tick = cell.subviews.firstObject;
        tick.state = rule.newTracks ? NSControlStateValueOn : NSControlStateValueOff;
    } else if ([column.identifier isEqualToString:@"volume"]) {
        cell.textField.stringValue = nsString(rule.volume);
    } else if ([column.identifier isEqualToString:@"prefix"]) {
        cell.textField.stringValue = nsString(rule.prefix);
    } else {
        cell.textField.stringValue = nsString(rule.folder);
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
