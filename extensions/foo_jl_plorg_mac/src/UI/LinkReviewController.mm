//
//  LinkReviewController.mm
//  foo_plorg_mac
//
//  The review of linked playlists. See LinkReviewController.h.
//

#import "LinkReviewController.h"

#import "../Integration/LinkService.h"

#include "Bridge.h"
#include "plorg/LinkReviewModel.h"

#include <algorithm>
#include <optional>

using namespace jl::plorg;
using RowKind = LinkRow::Kind;

namespace {

const CGFloat kMargin = 14;

NSTextField *smallText(NSTextField *field) {
    field.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    field.textColor = [NSColor secondaryLabelColor];
    return field;
}

NSTextField *oneLine() {
    NSTextField *field = [NSTextField labelWithString:@""];
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.allowsExpansionToolTips = YES;
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

NSTextField *wrapping() {
    NSTextField *field = [NSTextField wrappingLabelWithString:@""];
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

NSView *space() {
    NSView *view = [[NSView alloc] init];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

NSStackView *horizontal(NSArray<NSView *> *views) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.spacing = 8;
    return row;
}

} // namespace

#pragma mark - The list of links

@interface PlorgReviewListView : NSTableView
@property (nonatomic, copy) void (^spacePressed)(void);
@end

@implementation PlorgReviewListView
- (void)keyDown:(NSEvent *)event {
    if ([event.charactersIgnoringModifiers isEqualToString:@" "] && self.spacePressed) self.spacePressed();
    else [super keyDown:event];
}
@end

@interface PlorgReviewListCell : NSTableCellView
@property (nonatomic, strong) NSButton *tick;
@property (nonatomic, strong) NSTextField *detail;
@property (nonatomic, strong) NSColor *iconColor;
@end

@implementation PlorgReviewListCell

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _tick = [NSButton checkboxWithTitle:@"" target:nil action:nil];
        NSImageView *icon = [[NSImageView alloc] init];
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
        NSTextField *name = oneLine();
        _detail = smallText(oneLine());
        for (NSView *view in @[_tick, icon, name, _detail]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self addSubview:view];
        }
        self.imageView = icon;
        self.textField = name;
        [NSLayoutConstraint activateConstraints:@[
            [_tick.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
            [_tick.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [icon.centerXAnchor constraintEqualToAnchor:_tick.centerXAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [name.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:28],
            [name.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
            [name.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:1],
            [_detail.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
            [_detail.trailingAnchor constraintEqualToAnchor:name.trailingAnchor],
            [_detail.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
        ]];
    }
    return self;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    [super setBackgroundStyle:backgroundStyle];
    [self tintIcon];
}

- (void)setIconColor:(NSColor *)iconColor {
    _iconColor = iconColor;
    [self tintIcon];
}

- (void)tintIcon {
    const BOOL selected = self.backgroundStyle == NSBackgroundStyleEmphasized;
    self.imageView.contentTintColor = selected ? [NSColor alternateSelectedControlTextColor] : _iconColor;
}

@end

#pragma mark - The window

@interface PlorgLinkReviewController () <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@end

@implementation PlorgLinkReviewController {
    std::optional<LinkReviewModel> _model;
    LinkLines _lines;  // on the right
    std::string _remoteName;
    BOOL _reloading;

    NSSplitView *_split;
    PlorgReviewListView *_list;
    NSTextField *_nothing;
    NSTextField *_name, *_path, *_notes, *_warningText, *_noRows;
    NSStackView *_warning, *_decision, *_orderChoice;
    NSPopUpButton *_mode, *_order;
    NSTableView *_table;
    NSProgressIndicator *_spinner;
    NSButton *_skip, *_later, *_update;
}

+ (instancetype)shared {
    static PlorgLinkReviewController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        controller = [[PlorgLinkReviewController alloc] init];
    });
    return controller;
}

+ (void)start {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(suggested:)
                                                 name:PlorgLinkReviewSuggestedNotification object:nil];
}

+ (void)suggested:(NSNotification *)notification {
    (void)notification;
    PlorgLinkReviewController *me = [self shared];
    [me prepare:nil];
    // Not as the key window: Return, typed for something else, would update.
    if (NSApp.active) [me.window orderFront:nil];
    else [me.window orderFrontRegardless];
}

+ (void)showForLink:(NSString *)linkId {
    PlorgLinkReviewController *me = [self shared];
    [me prepare:linkId];
    [me.window makeKeyAndOrderFront:nil];
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 860, 500)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.title = @"Review Changes";
    window.contentMinSize = NSMakeSize(640, 340);
    window.releasedWhenClosed = NO;
    if ((self = [super initWithWindow:window])) {
        __weak PlorgLinkReviewController *weakSelf = self;
        _model.emplace(playlistLinks(), [weakSelf] { [weakSelf show]; });
        _lines = std::make_shared<const std::vector<LinkLine>>();
        window.delegate = self;
        [self buildWindow];
        [window center];
        [window setFrameAutosaveName:@"PlorgLinkReview"];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(linksChanged:)
                                                     name:PlorgLinksChangedNotification object:nil];
    }
    return self;
}

- (void)prepare:(NSString *)linkId {
    _model->open(jl::optStr(linkId), self.window.visible);
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    _model->closed();
}

#pragma mark Building

- (NSTableView *)setUp:(NSTableView *)table label:(NSString *)label {
    table.dataSource = self;
    table.delegate = self;
    table.accessibilityLabel = label;
    return table;
}

- (NSScrollView *)scrolling:(NSTableView *)table {
    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    return scroll;
}

- (NSScrollView *)buildList {
    _list = [[PlorgReviewListView alloc] init];
    [self setUp:_list label:@"Linked playlists"];
    [_list addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"link"]];
    _list.headerView = nil;
    _list.rowHeight = 42;
    _list.allowsEmptySelection = NO;
    _list.style = NSTableViewStyleInset;
    __weak PlorgLinkReviewController *weakSelf = self;
    _list.spacePressed = ^{
        [weakSelf tickSelected];
    };
    return [self scrolling:_list];
}

- (NSTableColumn *)column:(NSString *)identifier title:(NSString *)title width:(CGFloat)width {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = title;
    column.width = width;
    column.minWidth = std::min<CGFloat>(width, 80);
    return column;
}

- (NSView *)buildDetails {
    _name = oneLine();
    _name.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    _path = smallText(oneLine());
    _notes = wrapping();
    _warningText = wrapping();
    NSImageView *sign = [NSImageView imageViewWithImage:
        [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill" accessibilityDescription:@"Warning"]];
    sign.contentTintColor = [NSColor systemOrangeColor];
    [sign setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    _warning = horizontal(@[sign, _warningText]);
    _warning.alignment = NSLayoutAttributeFirstBaseline;

    _mode = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _mode.target = self;
    _mode.action = @selector(modeChanged:);
    _mode.accessibilityLabel = @"What to do";
    _order = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _order.target = self;
    _order.action = @selector(orderChanged:);
    NSTextField *orderLabel = [NSTextField labelWithString:@"Order:"];
    orderLabel.toolTip = @"The tracks were put in another order on both sides.";
    _order.accessibilityTitleUIElement = orderLabel;
    _orderChoice = horizontal(@[orderLabel, _order]);
    _decision = horizontal(@[_mode, _orderChoice, space()]);
    _decision.spacing = 16;

    NSStackView *head = [NSStackView stackViewWithViews:@[_name, _path, _notes, _warning, _decision]];
    head.orientation = NSUserInterfaceLayoutOrientationVertical;
    head.alignment = NSLayoutAttributeLeading;
    head.spacing = 8;
    [head setCustomSpacing:2 afterView:_name];
    head.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *view in head.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:head.widthAnchor].active = YES;
        [view setContentHuggingPriority:NSLayoutPriorityRequired - 1
                         forOrientation:NSLayoutConstraintOrientationVertical];
    }

    _table = [self setUp:[[NSTableView alloc] init] label:@"Changes"];
    [_table addTableColumn:[self column:@"side" title:@"Where" width:84]];
    [_table addTableColumn:[self column:@"kind" title:@"Change" width:92]];
    [_table addTableColumn:[self column:@"track" title:@"Track" width:220]];
    [_table addTableColumn:[self column:@"reason" title:@"Reason" width:160]];
    _table.rowHeight = 20;
    _table.allowsMultipleSelection = YES;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    for (NSString *fixed in @[@"side", @"kind"]) {
        [_table tableColumnWithIdentifier:fixed].resizingMask = NSTableColumnUserResizingMask;
    }
    NSScrollView *scroll = [self scrolling:_table];
    _noRows = [NSTextField labelWithString:@"No changes."];
    _noRows.textColor = [NSColor secondaryLabelColor];
    _noRows.translatesAutoresizingMaskIntoConstraints = NO;

    NSBox *line = [[NSBox alloc] init];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *view = [[NSView alloc] init];
    for (NSView *part in @[head, line, scroll, _noRows]) [view addSubview:part];
    [NSLayoutConstraint activateConstraints:@[
        [head.topAnchor constraintEqualToAnchor:view.topAnchor constant:kMargin],
        [head.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:kMargin],
        [head.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-kMargin],
        [line.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:kMargin],
        [line.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:line.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:80],
        [_noRows.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
        [_noRows.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
    ]];
    return view;
}

- (void)buildWindow {
    NSView *list = [self buildList], *details = [self buildDetails];
    _split = [[NSSplitView alloc] init];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.translatesAutoresizingMaskIntoConstraints = NO;
    [_split addArrangedSubview:list];
    [_split addArrangedSubview:details];
    [_split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:0];
    [NSLayoutConstraint activateConstraints:@[
        [list.widthAnchor constraintGreaterThanOrEqualToConstant:180],
        [details.widthAnchor constraintGreaterThanOrEqualToConstant:435],
    ]];

    _skip = [NSButton buttonWithTitle:@"Skip" target:self action:@selector(skip:)];
    _skip.toolTip = @"Leaves this playlist alone until it changes again on one of the sides.";
    _later = [NSButton buttonWithTitle:@"Later" target:self action:@selector(later:)];
    _later.keyEquivalent = @"\e";
    _update = [NSButton buttonWithTitle:@"Update" target:self action:@selector(update:)];
    _update.keyEquivalent = @"\r";
    _update.toolTip = @"Updates the ticked playlists.";
    _spinner = [[NSProgressIndicator alloc] init];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    NSStackView *buttons = horizontal(@[_skip, space(), _spinner, _later, _update]);
    buttons.translatesAutoresizingMaskIntoConstraints = NO;

    _nothing = [NSTextField labelWithString:@""];
    _nothing.textColor = [NSColor secondaryLabelColor];
    _nothing.translatesAutoresizingMaskIntoConstraints = NO;
    NSBox *line = [[NSBox alloc] init];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *content = self.window.contentView;
    for (NSView *view in @[_split, line, buttons, _nothing]) [content addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [_split.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_split.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_split.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [line.topAnchor constraintEqualToAnchor:_split.bottomAnchor],
        [line.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [buttons.topAnchor constraintEqualToAnchor:line.bottomAnchor constant:12],
        [buttons.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [buttons.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [buttons.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
        [_nothing.centerXAnchor constraintEqualToAnchor:_split.centerXAnchor],
        [_nothing.centerYAnchor constraintEqualToAnchor:_split.centerYAnchor],
    ]];
    self.window.initialFirstResponder = _list;

    [content layoutSubtreeIfNeeded];
    [_split setPosition:260 ofDividerAtIndex:0];
    _split.autosaveName = @"PlorgLinkReview";
}

#pragma mark What is in it

- (void)linksChanged:(NSNotification *)notification {
    (void)notification;
    _model->linksChanged(self.window.visible || self.window.miniaturized);
}

- (void)show {
    const auto selected = _model->selected();
    _reloading = YES;
    [_list reloadData];
    if (selected) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:*selected] byExtendingSelection:NO];
        [_list scrollRowToVisible:(NSInteger)*selected];
    }
    _reloading = NO;

    const BOOL nothing = _model->count() == 0;
    _split.hidden = nothing;
    _nothing.hidden = !nothing;
    if (nothing) _nothing.stringValue = jl::ns(_model->whyNothing());
    if (_model->busy()) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
    [self showDetails];
    [self showButtons];
}

- (void)showButtons {
    const LinkReviewModel::Buttons buttons = _model->buttons();
    _skip.enabled = buttons.skip;
    _update.enabled = buttons.update;
    _later.title = jl::ns(buttons.later);
}

template <typename Value>
static void fill(NSPopUpButton *popup, const std::vector<std::pair<Value, std::string>> &choices, Value selected) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (const auto &choice : choices) [titles addObject:jl::ns(choice.second)];
    if (![popup.itemTitles isEqualToArray:titles]) {
        [popup removeAllItems];
        [popup addItemsWithTitles:titles];
        for (size_t i = 0; i < choices.size(); i++) popup.itemArray[i].tag = (NSInteger)choices[i].first;
    }
    [popup selectItemWithTag:(NSInteger)selected];
}

- (void)showDetails {
    const LinkReviewModel::Details details = _model->details();
    _name.stringValue = jl::ns(details.name);
    _path.stringValue = jl::ns(details.path);
    _remoteName = details.remoteName;
    _notes.stringValue = jl::ns(details.notes);
    _notes.hidden = details.notes.empty();
    _warningText.stringValue = jl::ns(details.warning.value_or(""));
    _warning.hidden = !details.warning;

    _decision.hidden = !details.undecided;
    fill(_mode, details.modes, details.mode);
    fill(_order, details.orders, details.order);
    _mode.enabled = _order.enabled = details.canDecide;
    _orderChoice.hidden = !details.askOrder;

    _noRows.hidden = !details.noChanges;
    _table.usesAlternatingRowBackgroundColors = !details.lines->empty();
    if (details.lines == _lines) return;
    _lines = details.lines;
    NSTableColumn *reason = [_table tableColumnWithIdentifier:@"reason"];
    if (reason.hidden == details.reasons) {
        reason.hidden = !details.reasons;
        [_table sizeToFit];
    }
    [_table reloadData];
    if (!_lines->empty()) [_table scrollRowToVisible:0];
}

#pragma mark Deciding

- (void)showSelected {
    if (const auto row = _model->selected()) {
        [_list reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:*row] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    }
    [self showDetails];
    [self showButtons];
}

- (void)ticked:(NSButton *)tick {
    const NSInteger row = [_list rowForView:tick];
    if (row < 0) return;
    _model->setTicked((size_t)row, tick.state == NSControlStateValueOn);
    [self showButtons];
}

- (void)tickSelected {
    if (_model->toggleSelected()) [self showSelected];
}

- (void)modeChanged:(id)sender {
    (void)sender;
    _model->setMode((LinkMode)_mode.selectedTag);
    [self showSelected];
}

- (void)orderChanged:(id)sender {
    (void)sender;
    _model->setOrder((LinkOrder)_order.selectedTag);
    [self showSelected];
}

- (void)skip:(id)sender {
    (void)sender;
    _model->skip();
}

- (void)later:(id)sender {
    (void)sender;
    [self.window performClose:nil];
}

- (void)update:(id)sender {
    (void)sender;
    _model->update();
}

#pragma mark Tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return (NSInteger)(table == _list ? _model->count() : _lines->size());
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object != _list || _reloading || _list.selectedRow < 0) return;
    _model->select((size_t)_list.selectedRow);
    [self showDetails];
    [self showButtons];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return table == _list ? [self cellForItem:_model->row((size_t)row)]
                          : [self cellForLine:(*_lines)[(size_t)row] column:column.identifier];
}

- (NSView *)cellForItem:(const LinkReviewModel::Row &)row {
    PlorgReviewListCell *cell = [_list makeViewWithIdentifier:@"link" owner:nil];
    if (!cell) {
        cell = [[PlorgReviewListCell alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"link";
        cell.tick.target = self;
        cell.tick.action = @selector(ticked:);
    }
    cell.textField.stringValue = jl::ns(row.name);
    cell.detail.stringValue = jl::ns(row.detail);
    cell.toolTip = jl::ns(row.toolTip);
    cell.tick.hidden = !row.canTick;
    cell.tick.state = row.ticked ? NSControlStateValueOn : NSControlStateValueOff;
    cell.tick.accessibilityLabel = jl::ns(row.tickLabel);

    NSString *symbol = nil;
    NSColor *color = [NSColor secondaryLabelColor];
    switch (row.icon) {
        case LinkReviewModel::Icon::None: break;
        case LinkReviewModel::Icon::Link: symbol = @"link"; break;
        case LinkReviewModel::Icon::Done: symbol = @"checkmark.circle.fill"; color = [NSColor systemGreenColor]; break;
        case LinkReviewModel::Icon::Clock: symbol = @"clock"; break;
        case LinkReviewModel::Icon::Warning: symbol = @"exclamationmark.triangle.fill"; color = [NSColor systemOrangeColor]; break;
    }
    cell.imageView.image = symbol ? [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@""] : nil;
    cell.iconColor = color;
    return cell;
}

- (NSView *)cellForLine:(const LinkLine &)line column:(NSString *)column {
    const BOOL isKind = [column isEqualToString:@"kind"];
    NSTableCellView *cell = [_table makeViewWithIdentifier:isKind ? @"kind" : @"text" owner:nil];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = isKind ? @"kind" : @"text";
        NSTextField *text = oneLine();
        text.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:text];
        cell.textField = text;
        if (isKind) {
            NSImageView *icon = [[NSImageView alloc] init];
            icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
            icon.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:icon];
            cell.imageView = icon;
            [NSLayoutConstraint activateConstraints:@[
                [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
                [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [icon.widthAnchor constraintEqualToConstant:16],
            ]];
        }
        [NSLayoutConstraint activateConstraints:@[
            [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:isKind ? 20 : 0],
            [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
            [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    NSColor *color = line.kind == RowKind::Waiting ? [NSColor secondaryLabelColor] : [NSColor labelColor];
    std::string_view text;
    if (isKind) {
        NSString *symbol;
        NSColor *tint;
        switch (line.kind) {
            case RowKind::Added: symbol = @"plus.circle.fill"; tint = [NSColor systemGreenColor]; break;
            case RowKind::Removed: symbol = @"minus.circle.fill"; tint = [NSColor systemRedColor]; break;
            case RowKind::Moved: symbol = @"arrow.up.arrow.down.circle.fill"; tint = [NSColor systemBlueColor]; break;
            case RowKind::Waiting: symbol = @"clock"; tint = [NSColor secondaryLabelColor]; break;
        }
        text = kindText(line.kind);
        cell.imageView.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@""];
        cell.imageView.contentTintColor = tint;
    } else if ([column isEqualToString:@"side"]) {
        text = line.inFoobar ? std::string_view("foobar2000") : std::string_view(_remoteName);
    } else {
        text = [column isEqualToString:@"track"] ? line.text : line.reason;
    }
    cell.textField.stringValue = jl::ns(text);
    cell.textField.textColor = color;
    return cell;
}

@end
