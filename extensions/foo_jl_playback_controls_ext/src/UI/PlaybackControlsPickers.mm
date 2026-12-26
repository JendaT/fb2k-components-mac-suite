//
//  PlaybackControlsPickers.mm
//  foo_jl_playback_controls_ext
//
//  The pickers for menu commands and symbols
//

#import "PlaybackControlsPickers.h"
#include "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "common/Text.h"

using namespace jl::playback_controls;

static const CGFloat kMargin = 12;
static const NSSize kListSize = {400, 300};
static const CGFloat kRowHeight = 34;
static const NSInteger kDetailTag = 1;
static const NSInteger kColumns = 8;
static const NSSize kSymbolSize = {32, 28};

NSImage *PlaybackControlsSymbol(const std::string &name) {
    return name.empty() ? nil : [NSImage imageWithSystemSymbolName:jl::ns(name) accessibilityDescription:nil];
}

static NSButton *pushButton(NSString *title, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:11];
    return button;
}

@implementation PlaybackControlsPicker

- (NSView *)firstField {
    return self;
}

- (void)stack:(NSArray<NSView *> *)views {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    // Not the stack's edgeInsets: inside foobar2000 those at the sides have no effect
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:kMargin],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-kMargin],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kMargin],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kMargin],
    ]];
}

@end

#pragma mark - Menu commands

@interface PlaybackControlsCommandPicker () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@end

@implementation PlaybackControlsCommandPicker {
    std::vector<CommandEntry> _commands;
    std::vector<std::size_t> _found;
    void (^_onChosen)(const CommandEntry &);
    NSSearchField *_search;
    NSTableView *_table;
    NSTextField *_none;
    NSButton *_add;
}

- (instancetype)initWithCommands:(std::vector<CommandEntry>)commands onChosen:(void (^)(const CommandEntry &))onChosen {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _commands = std::move(commands);
        _onChosen = [onChosen copy];
        [self build];
        [self search];
    }
    return self;
}

- (void)build {
    _search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _search.placeholderString = @(kSearchCommands);
    _search.accessibilityLabel = @(kSearchCommands);
    _search.delegate = self;

    _table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"command"];
    [_table addTableColumn:column];
    _table.headerView = nil;
    _table.rowHeight = kRowHeight;
    _table.allowsEmptySelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(doubleClicked:);
    _table.accessibilityLabel = @"Menu commands";
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kListSize.width, kListSize.height)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.documentView = _table;

    _none = JLCreateHelperText(@(kNoCommands));
    _none.textColor = NSColor.secondaryLabelColor;
    [_none setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    _add = pushButton(@"Add", self, @selector(add:));
    _add.keyEquivalent = @"\r";
    NSStackView *bottom = [NSStackView stackViewWithViews:@[ _none, _add ]];
    bottom.detachesHiddenViews = NO;  // the button stays at the right

    [self stack:@[ _search, scroll, bottom ]];
    for (NSView *view in @[ _search, scroll, bottom ]) [view.widthAnchor constraintEqualToConstant:kListSize.width].active = YES;
    [scroll.heightAnchor constraintEqualToConstant:kListSize.height].active = YES;
}

- (NSView *)firstField {
    return _search;
}

- (void)layout {
    [super layout];
    [_table sizeLastColumnToFit];
}

- (void)search {
    _found = searchCommands(_commands, jl::str(_search.stringValue));
    [_table reloadData];
    _none.hidden = !_found.empty();
    [self select:0];
    [self showSelected];
}

- (void)select:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_found.size()) return;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
}

- (void)showSelected {
    _add.enabled = _table.selectedRow >= 0;
}

- (void)doubleClicked:(id)sender {
    if (_table.clickedRow >= 0) [self add:sender];
}

- (void)add:(id)sender {
    const NSInteger row = _table.selectedRow;
    if (row < 0 || row >= (NSInteger)_found.size()) return;
    const CommandEntry chosen = _commands[_found[(size_t)row]];
    void (^const onChosen)(const CommandEntry &) = _onChosen;  // the picker may go while it runs
    onChosen(chosen);
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self search];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector == @selector(moveDown:)) [self select:_table.selectedRow + 1];
    else if (selector == @selector(moveUp:)) [self select:_table.selectedRow - 1];
    else if (selector == @selector(insertNewline:)) [self add:control];
    else return NO;
    return YES;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_found.size();
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self showSelected];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"command" owner:nil];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"command";
        NSTextField *path = JLCreateLabel(@""), *detail = JLCreateHelperText(@"");
        path.lineBreakMode = NSLineBreakByTruncatingMiddle;
        detail.lineBreakMode = NSLineBreakByTruncatingTail;
        detail.textColor = NSColor.secondaryLabelColor;
        NSStackView *stack = [NSStackView stackViewWithViews:@[ path, detail ]];
        stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        stack.alignment = NSLayoutAttributeLeading;
        stack.spacing = 1;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:stack];
        for (NSTextField *text in @[ path, detail ]) {
            [text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        }
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [stack.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
            [stack.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
        cell.textField = path;
        detail.tag = kDetailTag;
    }
    const CommandEntry &entry = _commands[_found[(size_t)row]];
    cell.textField.stringValue = jl::ns(entry.path);
    ((NSTextField *)[cell viewWithTag:kDetailTag]).stringValue = jl::ns(detailOf(entry));
    cell.toolTip = [NSString stringWithFormat:@"%@\n%@", jl::ns(entry.path), jl::ns(detailOf(entry))];
    return cell;
}

@end

#pragma mark - Symbols

@interface PlaybackControlsSymbolPicker () <NSTextFieldDelegate>
@end

@implementation PlaybackControlsSymbolPicker {
    void (^_onChosen)(const std::string &);
    NSTextField *_name, *_hint;
    NSButton *_use;
}

- (instancetype)initWithSymbol:(const std::string &)now onChosen:(void (^)(const std::string &))onChosen {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _onChosen = [onChosen copy];
        [self buildWith:now];
        [self showHint];
    }
    return self;
}

- (void)buildWith:(const std::string &)now {
    NSMutableArray<NSArray<NSView *> *> *rows = [NSMutableArray array];
    NSMutableArray<NSView *> *row = [NSMutableArray array];
    for (const char *symbol : symbols()) {
        [row addObject:[self buttonFor:symbol selected:now == symbol]];
        if ((NSInteger)row.count < kColumns) continue;
        [rows addObject:row];
        row = [NSMutableArray array];
    }
    if (row.count) [rows addObject:row];
    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    grid.rowSpacing = 2;
    grid.columnSpacing = 2;

    _name = [NSTextField textFieldWithString:jl::ns(now)];
    _name.controlSize = NSControlSizeSmall;
    _name.font = [NSFont systemFontOfSize:11];
    _name.usesSingleLineMode = YES;
    _name.cell.scrollable = YES;
    _name.delegate = self;
    _name.accessibilityLabel = @(kSymbolName);
    [_name setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    _use = pushButton(@"Use", self, @selector(use:));
    _use.keyEquivalent = @"\r";
    NSStackView *line = [NSStackView stackViewWithViews:@[ JLCreateLabel(@(kSymbolName)), _name, _use ]];
    _hint = JLCreateHelperText(@"");
    _hint.textColor = NSColor.systemRedColor;
    [_hint setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *bottom = [NSStackView stackViewWithViews:@[ _hint, pushButton(@(kUsualSymbol), self, @selector(useUsual:)) ]];
    [self stack:@[ grid, line, bottom ]];
    for (NSView *view in @[ line, bottom ]) [view.widthAnchor constraintEqualToAnchor:grid.widthAnchor].active = YES;
}

- (NSButton *)buttonFor:(const char *)symbol selected:(BOOL)selected {
    NSButton *button = [NSButton buttonWithTitle:@"" target:self action:@selector(picked:)];
    button.image = PlaybackControlsSymbol(symbol);
    button.imagePosition = NSImageOnly;
    button.bezelStyle = NSBezelStyleRegularSquare;
    button.bordered = selected;
    button.contentTintColor = selected ? NSColor.controlAccentColor : NSColor.labelColor;
    button.identifier = @(symbol);
    button.toolTip = @(symbol);
    button.accessibilityLabel = @(symbol);
    [button.widthAnchor constraintEqualToConstant:kSymbolSize.width].active = YES;
    [button.heightAnchor constraintEqualToConstant:kSymbolSize.height].active = YES;
    return button;
}

- (NSView *)firstField {
    return _name;
}

- (std::string)typed {
    return std::string(jl::text::trim(jl::str(_name.stringValue)));
}

- (void)showHint {
    const std::string typed = [self typed];
    _use.enabled = PlaybackControlsSymbol(typed) != nil;
    _hint.stringValue = _use.enabled || typed.empty() ? @"" : @(kWrongSymbol);
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self showHint];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector != @selector(insertNewline:)) return NO;
    [self use:control];
    return YES;
}

- (void)choose:(const std::string &)symbol {
    void (^const onChosen)(const std::string &) = _onChosen;  // the picker may go while it runs
    onChosen(symbol);
}

- (void)picked:(NSButton *)sender {
    [self choose:jl::str(sender.identifier)];
}

- (void)use:(id)sender {
    const std::string typed = [self typed];
    if (PlaybackControlsSymbol(typed)) [self choose:typed];
}

- (void)useUsual:(id)sender {
    [self choose:{}];
}

@end
