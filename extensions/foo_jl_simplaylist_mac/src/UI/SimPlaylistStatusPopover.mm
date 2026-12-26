//
//  SimPlaylistStatusPopover.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStatusPopover.h.
//

#import "SimPlaylistStatusPopover.h"

#import "SimPlaylistStatusPill.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"

using jl::cg, jl::ns;
using simplaylist::status::Item;
using simplaylist::status::kListInset;
using simplaylist::status::kListRowHeight;
using simplaylist::status::kListWidth;
using simplaylist::status::ListRow;
using simplaylist::status::State;
using simplaylist::status::TextPiece;

namespace {

NSString *const kCellIdentifier = @"SimPlaylistStatusRow";

NSParagraphStyle *styleFor(NSTextAlignment alignment) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    style.alignment = alignment;
    return [style copy];
}

NSParagraphStyle *styleFor(jl::Align align) {
    static NSParagraphStyle *left = styleFor(NSTextAlignmentLeft);
    static NSParagraphStyle *centre = styleFor(NSTextAlignmentCenter);
    static NSParagraphStyle *right = styleFor(NSTextAlignmentRight);
    return align == jl::Align::Right ? right : align == jl::Align::Centre ? centre : left;
}

NSDictionary *attributesOf(const TextPiece &piece) {
    return @{
        NSFontAttributeName: jl::font(piece.font),
        NSForegroundColorAttributeName: SimPlaylistStatusColor(piece.tint),
        NSParagraphStyleAttributeName: styleFor(piece.align),
    };
}

jl::TextMeasurer &measurer() {
    static const std::shared_ptr<jl::TextMeasurer> shared = jl::makeTextMeasurer();
    return *shared;
}

}  // namespace

#pragma mark - A row

@implementation SimPlaylistStatusRow {
    @package
    ListRow _row;
}

- (instancetype)initWithRow:(ListRow)row {
    self = [super init];
    if (self) _row = std::move(row);
    return self;
}

- (BOOL)message {
    return _row.message;
}

- (State)state {
    return _row.state;
}

- (NSString *)glyph {
    return ns(_row.glyph);
}

- (NSString *)title {
    return ns(_row.title);
}

- (NSString *)detail {
    return ns(_row.detail);
}

- (NSString *)progress {
    return ns(_row.progress);
}

- (NSString *)time {
    return ns(_row.time);
}

- (double)barFraction {
    return _row.bar.value_or(-1);
}

- (NSString *)accessibilityText {
    return ns(_row.spoken);
}

@end

static NSArray<SimPlaylistStatusRow *> *rowsOf(std::vector<ListRow> listRows) {
    NSMutableArray<SimPlaylistStatusRow *> *rows = [NSMutableArray array];
    for (ListRow &row : listRows) [rows addObject:[[SimPlaylistStatusRow alloc] initWithRow:std::move(row)]];
    return [rows copy];
}

#pragma mark - A row's cell

// Drawn by itself, from its row, with the colours resolved at each draw so a change of appearance follows. Flipped.
@interface SimPlaylistStatusRowCell : NSView
@property (nonatomic, strong) SimPlaylistStatusRow *row;
@end

@implementation SimPlaylistStatusRowCell

- (BOOL)isFlipped {
    return YES;
}

- (void)setRow:(SimPlaylistStatusRow *)row {
    if (row == _row) return;
    _row = row;
    [self setNeedsDisplayInRect:self.bounds];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplayInRect:self.bounds];
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!_row) return;
    const simplaylist::status::ListRowPlan plan = simplaylist::status::listRowPlan(jl::size(self.bounds.size), _row->_row, measurer());
    if (plan.glyph) [ns(plan.glyph->text) drawAtPoint:cg(plan.glyph->box).origin withAttributes:attributesOf(*plan.glyph)];
    for (const TextPiece &piece : plan.texts) [ns(piece.text) drawInRect:cg(piece.box) withAttributes:attributesOf(piece)];
    if (plan.bar) SimPlaylistStatusDrawBar(*plan.bar);
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityStaticTextRole;
}

- (NSString *)accessibilityLabel {
    return _row.accessibilityText;
}

@end

#pragma mark - The popover

@interface SimPlaylistStatusPopover () <NSPopoverDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation SimPlaylistStatusPopover {
    NSArray<SimPlaylistStatusRow *> *_rows;
    NSPopover *_popover;  // made at the first show
    BOOL _open;
    NSScrollView *_scrollView;
    NSTableView *_tableView;
    NSLocale *_locale;
    NSTimeZone *_timeZone;
    NSDateFormatter *_timeFormatter;      // made at the first clock text, dropped with a new locale or time zone
    NSDateFormatter *_dateTimeFormatter;
    NSCalendar *_calendar;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _rows = rowsOf(simplaylist::status::listRows({}, {}));
        [self makeContent];
    }
    return self;
}

- (void)makeContent {
    _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, kListWidth, kListRowHeight)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"operation"];
    column.width = kListWidth;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_tableView addTableColumn:column];
    _tableView.headerView = nil;
    _tableView.style = NSTableViewStylePlain;
    _tableView.rowHeight = kListRowHeight;
    _tableView.intercellSpacing = NSZeroSize;
    _tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _tableView.allowsEmptySelection = YES;
    _tableView.allowsMultipleSelection = NO;
    _tableView.allowsColumnSelection = NO;
    _tableView.usesAlternatingRowBackgroundColors = NO;
    _tableView.backgroundColor = [NSColor clearColor];
    _tableView.gridStyleMask = NSTableViewGridNone;
    _tableView.focusRingType = NSFocusRingTypeNone;
    _tableView.refusesFirstResponder = YES;
    _tableView.dataSource = self;
    _tableView.delegate = self;

    const NSSize size = self.contentSize;
    _scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = NO;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;
    _scrollView.automaticallyAdjustsContentInsets = NO;
    _scrollView.contentInsets = NSEdgeInsetsMake(kListInset, 0, kListInset, 0);
    _scrollView.documentView = _tableView;
    [_tableView reloadData];
}

#pragma mark - Rows

- (NSArray<SimPlaylistStatusRow *> *)rows {
    return _rows;
}

- (NSScrollView *)scrollView {
    return _scrollView;
}

- (NSTableView *)tableView {
    return _tableView;
}

- (NSSize)contentSize {
    return cg(simplaylist::status::listSize(_rows.count));
}

- (void)setItems:(const std::vector<Item> &)items {
    [self setListRows:simplaylist::status::listRows(items, [&](int64_t ms) { return jl::str([self clockText:ms]); })];
}

- (void)setListRows:(std::vector<ListRow>)listRows {
    _rows = rowsOf(std::move(listRows));
    [_tableView reloadData];
    [self applyContentSize];
}

- (void)applyContentSize {
    const NSSize size = self.contentSize;
    if (!NSEqualSizes(_scrollView.frame.size, size)) [_scrollView setFrameSize:size];
    if (_popover && !NSEqualSizes(_popover.contentSize, size)) _popover.contentSize = size;
}

#pragma mark - The clock

- (NSLocale *)locale {
    return _locale ?: [NSLocale autoupdatingCurrentLocale];
}

- (void)setLocale:(NSLocale *)locale {
    _locale = locale;
    [self dropFormatters];
}

- (NSTimeZone *)timeZone {
    return _timeZone ?: [NSTimeZone localTimeZone];
}

- (void)setTimeZone:(NSTimeZone *)timeZone {
    _timeZone = timeZone;
    [self dropFormatters];
}

- (void)dropFormatters {
    _timeFormatter = nil;
    _dateTimeFormatter = nil;
    _calendar = nil;
}

- (NSDateFormatter *)formatterWithDate:(BOOL)withDate {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = self.locale;
    formatter.timeZone = self.timeZone;
    formatter.dateStyle = withDate ? NSDateFormatterShortStyle : NSDateFormatterNoStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    return formatter;
}

- (NSString *)clockText:(int64_t)epochMs {
    if (!_timeFormatter) {
        _timeFormatter = [self formatterWithDate:NO];
        _dateTimeFormatter = [self formatterWithDate:YES];
        _calendar = [[NSCalendar currentCalendar] copy];
        _calendar.locale = self.locale;
        _calendar.timeZone = self.timeZone;
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)epochMs / 1000.0];
    const BOOL today = [_calendar isDate:date inSameDayAsDate:_fixedNow ?: [NSDate date]];
    return [(today ? _timeFormatter : _dateTimeFormatter) stringFromDate:date];
}

#pragma mark - Showing

- (BOOL)shown {
    return _open;
}

- (BOOL)showRelativeToView:(NSView *)view {
    if (_open) return YES;
    if (![self canPresentRelativeToView:view]) return NO;
    [self applyContentSize];
    [self presentRelativeToView:view];
    _open = YES;
    return YES;
}

- (void)close {
    if (!_open) return;
    [self dismiss];
    [self didClose];
}

- (void)didClose {
    if (!_open) return;
    _open = NO;
    [_delegate statusPopoverDidClose:self];
}

- (BOOL)canPresentRelativeToView:(NSView *)view {
    return view.window != nil && !view.isHiddenOrHasHiddenAncestor;
}

// Above the view: its top edge is MinY when it's flipped, as the pill is.
- (void)presentRelativeToView:(NSView *)view {
    if (!_popover) {
        NSViewController *content = [[NSViewController alloc] init];
        content.view = _scrollView;
        _popover = [[NSPopover alloc] init];
        _popover.behavior = NSPopoverBehaviorTransient;
        _popover.contentViewController = content;
        _popover.delegate = self;
    }
    _popover.contentSize = self.contentSize;
    [_popover showRelativeToRect:view.bounds ofView:view preferredEdge:view.isFlipped ? NSRectEdgeMinY : NSRectEdgeMaxY];
}

- (void)dismiss {
    [_popover close];
}

// An outside click, Escape, or -dismiss: told once, however many of these come. A late one for a popover shown again
// meanwhile changes nothing.
- (void)popoverDidClose:(NSNotification *)notification {
    if (_popover.shown) return;
    [self didClose];
}

#pragma mark - The table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_rows.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_rows.count) return nil;
    SimPlaylistStatusRowCell *cell = [tableView makeViewWithIdentifier:kCellIdentifier owner:self];
    if (!cell) {
        cell = [[SimPlaylistStatusRowCell alloc] initWithFrame:NSMakeRect(0, 0, kListWidth, kListRowHeight)];
        cell.identifier = kCellIdentifier;
    }
    cell.row = _rows[(NSUInteger)row];
    return cell;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    return NO;
}

@end
