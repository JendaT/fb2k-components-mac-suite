//
//  LinkReviewController.mm
//  foo_plorg_mac
//
//  The review of linked playlists. See LinkReviewController.h.
//

#import "LinkReviewController.h"

#import "../Core/PlorgPathCodec.h"
#import "../Integration/LinkService.h"

using plorg_link::LinkMode;
using plorg_link::LinkOrder;
typedef plorg_link::LinkRow::Kind RowKind;

namespace {

const CGFloat kMargin = 14;

NSString *shortName(NSString *playlistName) {
    return [PlorgPathCodec splitEncodedName:playlistName].lastObject ?: playlistName;
}

NSString *longName(NSString *playlistName) {
    return [[PlorgPathCodec splitEncodedName:playlistName] componentsJoinedByString:@" / "];
}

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

#pragma mark - One link in the window

@interface PlorgReviewItem : NSObject
@property (nonatomic, copy) NSString *linkId;
@property (nonatomic, strong) PlorgLinkInfo *link;
@property (nonatomic, strong, readonly) PlorgLinkReview *review;  // nil = nothing to decide
// The user's
@property (nonatomic, assign) BOOL ticked;
@property (nonatomic, assign) LinkMode mode;
@property (nonatomic, assign) LinkOrder order;  // with an order conflict
// Of the last update
@property (nonatomic, assign) BOOL updating;
@property (nonatomic, strong) PlorgLinkResult *result;

- (void)takeReview:(PlorgLinkReview *)review;
- (PlorgLinkPreview *)preview;
- (PlorgLinkChoice *)choice;
// What there is to say besides the changes; nil = nothing.
- (nullable NSString *)message;
@end

@implementation PlorgReviewItem {
    PlorgLinkPreview *_preview;
}

- (void)setMode:(LinkMode)mode {
    _mode = mode;
    [self decisionChanged];
}

- (void)setOrder:(LinkOrder)order {
    _order = order;
    [self decisionChanged];
}

// Much to be removed is something the user has to agree to.
- (void)decisionChanged {
    NSString *warning = _preview.removalWarning;
    _preview = nil;
    NSString *now = self.preview.removalWarning;
    if (now && ![now isEqualToString:warning]) _ticked = NO;
}

- (void)takeReview:(PlorgLinkReview *)review {
    if (review == _review) return;
    const BOOL first = _review == nil;
    _review = review;
    if (!review) {
        _preview = nil;
        return;
    }
    if (_result.outcome == PlorgLinkOutcomeDone || _result.outcome == PlorgLinkOutcomeLater) _result = nil;
    if (!first) {
        [self decisionChanged];
        return;
    }
    _mode = review.suggestedMode;
    _order = LinkOrder::Remote;
    _preview = nil;
    _ticked = self.preview.removalWarning == nil;
}

- (PlorgLinkPreview *)preview {
    if (_preview || !_review) return _preview;
    _preview = [_review previewForMode:_mode order:LinkOrder::Auto];
    if (_preview.orderConflict) _preview = [_review previewForMode:_mode order:_order];
    return _preview;
}

- (PlorgLinkChoice *)choice {
    return [PlorgLinkChoice choiceWithReview:_review mode:_mode
                                       order:self.preview.orderConflict ? _order : LinkOrder::Auto];
}

- (NSString *)message {
    if (_updating) return @"Updating...";
    if (!_result) return _review ? nil : _link.sentence;
    if (_result.message.length > 0) return _result.message;
    return _result.outcome == PlorgLinkOutcomeDone ? @"Updated." : _link.sentence;
}

@end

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
    NSMutableArray<PlorgReviewItem *> *_items;
    NSString *_wantedLink;           // shown although there may be nothing to decide
    NSString *_shownLink;            // on the right
    NSArray<PlorgLinkRow *> *_rows;  // there
    BOOL _busy, _reloading;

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
        _items = [NSMutableArray array];
        _rows = @[];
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
    if (linkId) _wantedLink = [linkId copy];
    const BOOL wasOpen = self.window.visible;
    [self takeReviews];
    if (linkId) [self selectLink:linkId];
    if (linkId || !wasOpen) [[PlorgLinkService shared] checkNow];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    _wantedLink = nil;
    [_items removeObjectsAtIndexes:[_items indexesOfObjectsPassingTest:^BOOL(PlorgReviewItem *item, NSUInteger, BOOL *) {
        return !item.updating;
    }]];
    [self show];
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
    if (self.window.visible || self.window.miniaturized || _busy) [self takeReviews];
}

// The links' present reviews, without losing what the user chose.
- (void)takeReviews {
    PlorgLinkService *service = [PlorgLinkService shared];
    if (!service.active) {  // what was asked of it gets no answer any more
        _busy = NO;
        [_items removeAllObjects];
        [self show];
        return;
    }
    NSMutableDictionary<NSString *, PlorgLinkReview *> *reviews = [NSMutableDictionary dictionary];
    for (PlorgLinkReview *review in service.reviews) reviews[review.linkId] = review;
    NSMutableDictionary<NSString *, PlorgReviewItem *> *known = [NSMutableDictionary dictionary];
    for (PlorgReviewItem *item in _items) known[item.linkId] = item;
    NSMutableDictionary<NSString *, PlorgLinkInfo *> *links = [NSMutableDictionary dictionary];

    for (PlorgLinkInfo *link in service.links) {
        links[link.linkId] = link;
        PlorgReviewItem *item = known[link.linkId];
        PlorgLinkReview *review = reviews[link.linkId];
        if (!item && (review || [link.linkId isEqualToString:_wantedLink])) {
            item = [[PlorgReviewItem alloc] init];
            item.linkId = link.linkId;
            [_items addObject:item];
        }
        item.link = link;
        // What is being updated keeps showing what that is.
        if (review || !item.updating) [item takeReview:review];
    }
    NSString *wanted = _wantedLink;
    [_items removeObjectsAtIndexes:[_items indexesOfObjectsPassingTest:^BOOL(PlorgReviewItem *item, NSUInteger, BOOL *) {
        if (!links[item.linkId]) return YES;
        return !item.review && !item.updating && !item.result && ![item.linkId isEqualToString:wanted];
    }]];
    [self show];
}

- (PlorgReviewItem *)selected {
    const NSInteger row = _list.selectedRow;
    return row >= 0 && row < (NSInteger)_items.count ? _items[(NSUInteger)row] : nil;
}

- (void)selectLink:(NSString *)linkId {
    for (NSUInteger row = 0; row < _items.count; row++) {
        if (![_items[row].linkId isEqualToString:linkId]) continue;
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        [_list scrollRowToVisible:(NSInteger)row];
    }
}

- (NSString *)whyNothing {
    PlorgLinkService *service = [PlorgLinkService shared];
    if (service.problem) return service.problem;
    if (!service.active) return @"Linking with Traktor is off in the preferences.";
    if (service.links.count == 0) return @"No playlist is linked.";
    for (PlorgLinkInfo *link in service.links) {
        if (link.state == PlorgLinkStateNotChecked) return @"The playlists are being compared...";
    }
    return @"There is nothing to update.";
}

- (void)show {
    NSString *selected = _shownLink;
    _reloading = YES;
    [_list reloadData];
    if (selected) [self selectLink:selected];
    if (_list.selectedRow < 0 && _items.count > 0) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
    _reloading = NO;

    _split.hidden = _items.count == 0;
    _nothing.hidden = _items.count > 0;
    if (_items.count == 0) _nothing.stringValue = [self whyNothing];
    if (_busy) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
    [self showDetails];
    [self showButtons];
}

- (void)showButtons {
    BOOL open = NO, ticked = NO;
    for (PlorgReviewItem *item in _items) {
        if (!item.review || item.updating) continue;
        open = YES;
        if (item.ticked) ticked = YES;
    }
    PlorgReviewItem *selected = [self selected];
    _skip.enabled = selected.review && !selected.updating;
    _update.enabled = ticked && !_busy;
    _later.title = open ? @"Later" : @"Close";
}

- (void)fill:(NSPopUpButton *)popup titles:(NSArray<NSString *> *)titles tags:(NSArray<NSNumber *> *)tags selected:(NSInteger)tag {
    if (![popup.itemTitles isEqualToArray:titles]) {
        [popup removeAllItems];
        [popup addItemsWithTitles:titles];
        for (NSUInteger i = 0; i < titles.count; i++) popup.itemArray[i].tag = tags[i].integerValue;
    }
    [popup selectItemWithTag:tag];
}

- (void)showDetails {
    PlorgReviewItem *item = [self selected];
    _shownLink = item.linkId;
    PlorgLinkReview *review = item.review;
    PlorgLinkPreview *preview = [item preview];
    NSString *remote = item.link.remoteName ?: @"";

    _name.stringValue = longName(item.link.playlistName ?: @"");
    _path.stringValue = [NSString stringWithFormat:@"%@: %@", remote, item.link.remotePath ?: @""];
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    if (item.message) [notes addObject:item.message];
    if (!item.updating) [notes addObjectsFromArray:review.notes ?: @[]];
    _notes.stringValue = [notes componentsJoinedByString:@" "];
    _notes.hidden = notes.count == 0;
    _warningText.stringValue = preview.removalWarning ?: @"";
    _warning.hidden = preview.removalWarning == nil;

    _decision.hidden = review == nil;
    [self fill:_mode
        titles:@[@"Merge", [NSString stringWithFormat:@"Take %@'s", remote], @"Take foobar2000's"]
          tags:@[@((NSInteger)LinkMode::Merge), @((NSInteger)LinkMode::TakeRemote), @((NSInteger)LinkMode::TakeHub)]
      selected:(NSInteger)item.mode];
    [self fill:_order
        titles:@[[remote stringByAppendingString:@"'s"], @"foobar2000's"]
          tags:@[@((NSInteger)LinkOrder::Remote), @((NSInteger)LinkOrder::Hub)]
      selected:(NSInteger)item.order];
    _mode.enabled = _order.enabled = !item.updating;
    _orderChoice.hidden = !preview.orderConflict;

    NSArray<PlorgLinkRow *> *rows = @[];
    if (preview) rows = preview.rows;
    else if (item) rows = [[PlorgLinkService shared] waitingRowsForLink:item.linkId];
    _noRows.hidden = rows.count > 0 || !preview;
    _table.usesAlternatingRowBackgroundColors = rows.count > 0;
    if (rows == _rows) return;
    _rows = rows;
    BOOL reasons = NO;
    for (PlorgLinkRow *row in rows) {
        if (row.reason.length == 0) continue;
        reasons = YES;
        break;
    }
    NSTableColumn *reason = [_table tableColumnWithIdentifier:@"reason"];
    if (reason.hidden == reasons) {
        reason.hidden = !reasons;
        [_table sizeToFit];
    }
    [_table reloadData];
    if (rows.count > 0) [_table scrollRowToVisible:0];
}

#pragma mark Deciding

- (void)showItem:(PlorgReviewItem *)item {
    const NSUInteger row = [_items indexOfObjectIdenticalTo:item];
    if (row != NSNotFound) {
        [_list reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    }
    [self showDetails];
    [self showButtons];
}

- (void)ticked:(NSButton *)tick {
    const NSInteger row = [_list rowForView:tick];
    if (row < 0 || row >= (NSInteger)_items.count) return;
    _items[(NSUInteger)row].ticked = tick.state == NSControlStateValueOn;
    [self showButtons];
}

- (void)tickSelected {
    PlorgReviewItem *item = [self selected];
    if (!item.review || item.updating) return;
    item.ticked = !item.ticked;
    [self showItem:item];
}

- (void)modeChanged:(id)sender {
    (void)sender;
    PlorgReviewItem *item = [self selected];
    item.mode = (LinkMode)_mode.selectedTag;
    [self showItem:item];
}

- (void)orderChanged:(id)sender {
    (void)sender;
    PlorgReviewItem *item = [self selected];
    item.order = (LinkOrder)_order.selectedTag;
    [self showItem:item];
}

- (void)skip:(id)sender {
    (void)sender;
    PlorgReviewItem *item = [self selected];
    if (!item.review || item.updating) return;
    item.result = nil;
    if ([item.linkId isEqualToString:_wantedLink]) _wantedLink = nil;
    [[PlorgLinkService shared] skip:@[item.linkId]];
}

- (void)later:(id)sender {
    (void)sender;
    [self.window performClose:nil];
}

- (void)update:(id)sender {
    (void)sender;
    if (_busy) return;
    NSMutableArray<PlorgLinkChoice *> *choices = [NSMutableArray array];
    for (PlorgReviewItem *item in _items) {
        if (!item.review || !item.ticked) continue;
        [choices addObject:item.choice];
        item.updating = YES;
        item.result = nil;
    }
    if (choices.count == 0) return;
    _busy = YES;
    [self show];
    __weak PlorgLinkReviewController *weakSelf = self;
    [[PlorgLinkService shared] apply:choices completion:^(NSArray<PlorgLinkResult *> *results) {
        [weakSelf updated:results];
    }];
}

- (void)updated:(NSArray<PlorgLinkResult *> *)results {
    _busy = NO;
    for (PlorgReviewItem *item in _items) {
        item.updating = NO;
        for (PlorgLinkResult *result in results) {
            if (![result.linkId isEqualToString:item.linkId]) continue;
            item.result = result;
            // What the user agreed to is not what there is now.
            if (result.outcome == PlorgLinkOutcomeChanged) item.ticked = NO;
        }
    }
    [self takeReviews];
}

#pragma mark Tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return (NSInteger)(table == _list ? _items.count : _rows.count);
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object != _list || _reloading) return;
    [self showDetails];
    [self showButtons];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return table == _list ? [self cellForItem:_items[(NSUInteger)row]]
                          : [self cellForRow:_rows[(NSUInteger)row] column:column.identifier];
}

- (NSView *)cellForItem:(PlorgReviewItem *)item {
    PlorgReviewListCell *cell = [_list makeViewWithIdentifier:@"link" owner:nil];
    if (!cell) {
        cell = [[PlorgReviewListCell alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"link";
        cell.tick.target = self;
        cell.tick.action = @selector(ticked:);
    }
    NSString *name = shortName(item.link.playlistName);
    NSString *message = item.message;
    cell.textField.stringValue = name;
    cell.detail.stringValue = message ?: item.preview.summary ?: @"";
    cell.toolTip = [NSString stringWithFormat:@"%@\n%@", longName(item.link.playlistName), cell.detail.stringValue];
    cell.tick.hidden = !item.review || item.updating;
    cell.tick.state = item.ticked ? NSControlStateValueOn : NSControlStateValueOff;
    cell.tick.accessibilityLabel = [@"Update " stringByAppendingString:name];

    NSString *symbol = nil;
    NSColor *color = [NSColor secondaryLabelColor];
    if (item.review || item.updating || !item.result) {
        if (!item.review && !item.updating) symbol = @"link";
    } else {
        switch (item.result.outcome) {
            case PlorgLinkOutcomeDone: symbol = @"checkmark.circle.fill"; color = [NSColor systemGreenColor]; break;
            case PlorgLinkOutcomeLater: symbol = @"clock"; break;
            case PlorgLinkOutcomeChanged:
            case PlorgLinkOutcomeFailed: symbol = @"exclamationmark.triangle.fill"; color = [NSColor systemOrangeColor]; break;
        }
    }
    cell.imageView.image = symbol ? [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@""] : nil;
    cell.iconColor = color;
    return cell;
}

- (NSView *)cellForRow:(PlorgLinkRow *)row column:(NSString *)column {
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
    NSColor *color = row.kind == RowKind::Waiting ? [NSColor secondaryLabelColor] : [NSColor labelColor];
    NSString *text;
    if (isKind) {
        NSString *symbol;
        NSColor *tint;
        switch (row.kind) {
            case RowKind::Added: text = @"Added"; symbol = @"plus.circle.fill"; tint = [NSColor systemGreenColor]; break;
            case RowKind::Removed: text = @"Removed"; symbol = @"minus.circle.fill"; tint = [NSColor systemRedColor]; break;
            case RowKind::Moved: text = @"New order"; symbol = @"arrow.up.arrow.down.circle.fill"; tint = [NSColor systemBlueColor]; break;
            case RowKind::Waiting: text = @"Waiting"; symbol = @"clock"; tint = [NSColor secondaryLabelColor]; break;
        }
        cell.imageView.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@""];
        cell.imageView.contentTintColor = tint;
    } else if ([column isEqualToString:@"side"]) {
        text = row.inFoobar ? @"foobar2000" : [self selected].link.remoteName;
    } else {
        text = [column isEqualToString:@"track"] ? row.text : row.reason;
    }
    cell.textField.stringValue = text ?: @"";
    cell.textField.textColor = color;
    return cell;
}

@end
