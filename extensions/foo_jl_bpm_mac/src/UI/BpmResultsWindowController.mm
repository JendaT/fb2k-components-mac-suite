//
//  BpmResultsWindowController.mm
//  foo_jl_bpm_mac
//

#import "BpmResultsWindowController.h"

#include "Bridge.h"

using jl::bpm::ReviewColumn;
using jl::bpm::ReviewColumnInfo;
using jl::bpm::ReviewWindow;

namespace {

const ReviewColumnInfo *columnWithID(NSString *identifier) {
    for (const ReviewColumnInfo &column : jl::bpm::reviewColumns()) {
        if ([identifier isEqualToString:@(column.id)]) return &column;
    }
    return nullptr;
}

} // namespace

@interface BpmResultsWindowController () <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@end

@implementation BpmResultsWindowController {
    std::shared_ptr<jl::bpm::ReviewModel> _model;
    std::function<void(const std::vector<jl::bpm::ReviewModel::Tag> &)> _write;
    NSTableView *_table;
    NSTextField *_summary;
    NSButton *_writeButton;
}

static NSMutableSet<BpmResultsWindowController *> *g_openWindows;

+ (void)showModel:(std::shared_ptr<jl::bpm::ReviewModel>)model
            write:(std::function<void(const std::vector<jl::bpm::ReviewModel::Tag> &)>)write {
    if (!g_openWindows) g_openWindows = [NSMutableSet set];
    BpmResultsWindowController *controller = [[BpmResultsWindowController alloc] initWithModel:std::move(model) write:std::move(write)];
    [g_openWindows addObject:controller];
    [controller showWindow:nil];
    [controller.window makeKeyAndOrderFront:nil];
}

- (instancetype)initWithModel:(std::shared_ptr<jl::bpm::ReviewModel>)model
                        write:(std::function<void(const std::vector<jl::bpm::ReviewModel::Tag> &)>)write {
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, ReviewWindow::kWidth, ReviewWindow::kHeight)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                            NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:YES];
    window.releasedWhenClosed = NO;
    window.minSize = NSMakeSize(ReviewWindow::kMinWidth, ReviewWindow::kMinHeight);
    self = [super initWithWindow:window];
    if (!self) return nil;

    _model = std::move(model);
    _write = std::move(write);
    window.title = jl::ns(_model->windowTitle());
    window.delegate = self;
    [self buildContent];
    [window center];
    window.frameAutosaveName = @"JLBpmAnalysisResults";
    [self updateSummary];
    return self;
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------

- (NSTableColumn *)columnFor:(const ReviewColumnInfo &)info {
    NSString *identifier = @(info.id);
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = @(info.title);
    column.width = info.width;
    column.minWidth = info.minWidth;
    if (info.maxWidth > 0) column.maxWidth = info.maxWidth;
    // Window resizes go to the columns that stretch
    column.resizingMask = NSTableColumnUserResizingMask | (info.stretches ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing);
    if (*info.help) column.headerToolTip = @(info.help);
    if (info.sortable) column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:identifier ascending:YES];
    return column;
}

- (NSButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}

- (void)buildContent {
    NSView *content = self.window.contentView;

    _table = [[NSTableView alloc] init];
    _table.dataSource = self;
    _table.delegate = self;
    _table.allowsMultipleSelection = YES;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.style = NSTableViewStyleFullWidth;

    for (const ReviewColumnInfo &column : jl::bpm::reviewColumns()) [_table addTableColumn:[self columnFor:column]];

    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    [content addSubview:scroll];

    _summary = [NSTextField wrappingLabelWithString:@""];
    _summary.translatesAutoresizingMaskIntoConstraints = NO;
    _summary.textColor = NSColor.secondaryLabelColor;
    _summary.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    [_summary setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    [content addSubview:_summary];

    NSButton *doubleButton = [self buttonWithTitle:@(ReviewWindow::kDouble) action:@selector(doubleSelected:)];
    doubleButton.toolTip = @(ReviewWindow::kDoubleHelp);
    NSButton *halveButton = [self buttonWithTitle:@(ReviewWindow::kHalve) action:@selector(halveSelected:)];
    halveButton.toolTip = @(ReviewWindow::kHalveHelp);
    NSButton *cancelButton = [self buttonWithTitle:@(ReviewWindow::kCancel) action:@selector(cancel:)];
    cancelButton.keyEquivalent = @"\e";
    _writeButton = [self buttonWithTitle:jl::ns(_model->writeTitle()) action:@selector(writeTags:)];
    _writeButton.keyEquivalent = @"\r";
    for (NSButton *b in @[ doubleButton, halveButton, cancelButton, _writeButton ]) [content addSubview:b];

    const CGFloat margin = ReviewWindow::kMargin;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:content.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_writeButton.topAnchor constant:-ReviewWindow::kTableGap],

        [_writeButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-margin],
        [_writeButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-margin],
        [cancelButton.trailingAnchor constraintEqualToAnchor:_writeButton.leadingAnchor constant:-ReviewWindow::kButtonGap],
        [cancelButton.centerYAnchor constraintEqualToAnchor:_writeButton.centerYAnchor],
        [halveButton.trailingAnchor constraintEqualToAnchor:cancelButton.leadingAnchor constant:-ReviewWindow::kButtonGroupGap],
        [halveButton.centerYAnchor constraintEqualToAnchor:_writeButton.centerYAnchor],
        [doubleButton.trailingAnchor constraintEqualToAnchor:halveButton.leadingAnchor constant:-ReviewWindow::kButtonGap],
        [doubleButton.centerYAnchor constraintEqualToAnchor:_writeButton.centerYAnchor],

        [_summary.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:margin],
        [_summary.trailingAnchor constraintLessThanOrEqualToAnchor:doubleButton.leadingAnchor constant:-ReviewWindow::kSummaryGap],
        [_summary.centerYAnchor constraintEqualToAnchor:_writeButton.centerYAnchor],
    ]];
}

// ---------------------------------------------------------------------------
// Table
// ---------------------------------------------------------------------------

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_model->rowCount();
}

- (NSTextField *)labelForTable:(NSTableView *)tableView identifier:(NSString *)identifier {
    NSTextField *label = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!label) {
        label = [NSTextField labelWithString:@""];
        label.identifier = identifier;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.cell.truncatesLastVisibleLine = YES;
    }
    return label;
}

- (nullable NSView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(nullable NSTableColumn *)tableColumn
                           row:(NSInteger)row {
    const ReviewColumnInfo *column = columnWithID(tableColumn.identifier);
    if (!column) return nil;
    const std::size_t index = static_cast<std::size_t>(row);

    if (column->column == ReviewColumn::Write) {
        NSButton *box = [tableView makeViewWithIdentifier:tableColumn.identifier owner:self];
        if (!box) {
            box = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggleChecked:)];
            box.identifier = tableColumn.identifier;
        }
        box.state = _model->checked(index) ? NSControlStateValueOn : NSControlStateValueOff;
        box.enabled = _model->canCheck(index);
        return box;
    }

    const jl::bpm::ReviewCell cell = _model->cell(index, column->column);
    NSTextField *label = [self labelForTable:tableView identifier:tableColumn.identifier];
    label.stringValue = jl::ns(cell.text);
    label.toolTip = cell.help.empty() ? nil : jl::ns(cell.help);
    label.alignment = cell.align == jl::Align::Right ? NSTextAlignmentRight : NSTextAlignmentLeft;
    label.textColor = jl::colour({ cell.role }, nil);
    return label;
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors {
    std::vector<jl::bpm::ReviewSort> keys;
    for (NSSortDescriptor *descriptor in tableView.sortDescriptors) {
        if (const ReviewColumnInfo *column = columnWithID(descriptor.key)) keys.push_back({ column->column, descriptor.ascending == YES });
    }
    _model->sort(keys);
    [tableView reloadData];
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

- (void)toggleChecked:(NSButton *)sender {
    const NSInteger row = [_table rowForView:sender];
    if (row < 0) return;
    _model->setChecked(static_cast<std::size_t>(row), sender.state == NSControlStateValueOn);
    [self updateSummary];
}

- (void)scaleSelectedBy:(double)factor {
    NSIndexSet *rows = _table.selectedRowIndexes;
    if (rows.count == 0) {
        NSBeep();
        return;
    }
    _model->scale(jl::indexSet(rows), factor);
    [_table reloadDataForRowIndexes:rows
                      columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)_table.numberOfColumns)]];
    [self updateSummary];
}

- (void)doubleSelected:(id)sender {
    [self scaleSelectedBy:2.0];
}

- (void)halveSelected:(id)sender {
    [self scaleSelectedBy:0.5];
}

- (void)cancel:(id)sender {
    [self.window performClose:sender];
}

- (void)writeTags:(id)sender {
    const std::vector<jl::bpm::ReviewModel::Tag> tags = _model->tagsToWrite();
    if (!tags.empty()) _write(tags);
    [self.window performClose:sender];
}

- (void)updateSummary {
    _summary.stringValue = jl::ns(_model->summary());
    _writeButton.title = jl::ns(_model->writeTitle());
    _writeButton.enabled = _model->canWrite();
}

// ---------------------------------------------------------------------------
// NSWindowDelegate
// ---------------------------------------------------------------------------

- (void)windowWillClose:(NSNotification *)notification {
    _table.dataSource = nil;
    _table.delegate = nil;
    [g_openWindows removeObject:self];
}

@end
