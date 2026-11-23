//
//  SimPlaylistStatusPopover.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStatusPopover.h.
//

#import "SimPlaylistStatusPopover.h"

#import "IconGlyphs.h"
#import "SimPlaylistStatusPill.h"
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>
#include <string>

using simplaylist::status::Item;
using simplaylist::status::State;

namespace {

const CGFloat kWidth = 340;
const CGFloat kRowHeight = 36;
const CGFloat kVerticalInset = 6;  // above the first row and below the last: 12 in all
const CGFloat kMaxHeight = 360;

// A row: 12 points in from each side, the glyph's 16-point slot, then 6 before the title and the detail; the right
// column (progress over time) no wider than half the row, 8 points clear of the title.
const CGFloat kSideInset = 12;
const CGFloat kGlyphSlot = 16;
const CGFloat kGlyphGap = 6;
const CGFloat kColumnGap = 8;
const CGFloat kMaxColumnShare = 0.5;
const CGFloat kTitleTop = 2;
const CGFloat kDetailTop = 17;
const CGFloat kBarHeight = 2;
const CGFloat kBarBottom = 2;

NSString *const kCellIdentifier = @"SimPlaylistStatusRow";
NSString *const kNoOperations = @"No operations to show.";

NSString *stringFrom(const std::string &utf8) {
    return [[NSString alloc] initWithBytes:utf8.data() length:utf8.size() encoding:NSUTF8StringEncoding] ?: @"";
}

NSParagraphStyle *styleFor(NSTextAlignment alignment) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    style.alignment = alignment;
    return [style copy];
}

NSParagraphStyle *leftStyle() {
    static NSParagraphStyle *style = styleFor(NSTextAlignmentLeft);
    return style;
}

NSParagraphStyle *rightStyle() {
    static NSParagraphStyle *style = styleFor(NSTextAlignmentRight);
    return style;
}

NSParagraphStyle *centreStyle() {
    static NSParagraphStyle *style = styleFor(NSTextAlignmentCenter);
    return style;
}

NSFont *titleFont() {
    return [NSFont systemFontOfSize:12];
}

NSFont *smallFont() {
    return [NSFont systemFontOfSize:11];
}

NSFont *progressFont() {
    return [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
}

CGFloat lineHeight(NSFont *font) {
    return std::ceil(font.ascender - font.descender) + 1;
}

}  // namespace

#pragma mark - A row

@interface SimPlaylistStatusRow ()
@property (nonatomic, readwrite) BOOL message;
@property (nonatomic, readwrite) State state;
@property (nonatomic, readwrite, copy) NSString *glyph;
@property (nonatomic, readwrite, copy) NSString *title;
@property (nonatomic, readwrite, copy) NSString *detail;
@property (nonatomic, readwrite, copy) NSString *progress;
@property (nonatomic, readwrite, copy) NSString *time;
@property (nonatomic, readwrite) double barFraction;
@property (nonatomic, readwrite, copy) NSString *accessibilityText;
@property (nonatomic) BOOL centred;  // a message across the whole row ("No operations to show.")
@end

@implementation SimPlaylistStatusRow

+ (instancetype)messageRow:(NSString *)message centred:(BOOL)centred {
    SimPlaylistStatusRow *row = [[self alloc] init];
    row.message = YES;
    row.centred = centred;
    row.state = State::Running;
    row.glyph = @"";
    row.title = message;
    row.detail = @"";
    row.progress = @"";
    row.time = @"";
    row.barFraction = -1;
    row.accessibilityText = message;
    return row;
}

@end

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
    SimPlaylistStatusRow *row = _row;
    if (!row) return;
    const CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    const CGFloat textX = kSideInset + kGlyphSlot + kGlyphGap;

    if (row.message) {
        NSFont *font = smallFont();
        const BOOL centred = row.centred;
        const CGFloat x = centred ? kSideInset : textX;
        [row.title drawInRect:NSMakeRect(x, std::round((height - lineHeight(font)) / 2), width - kSideInset - x,
                                         lineHeight(font))
               withAttributes:@{
                   NSFontAttributeName: font,
                   NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor(),
                   NSParagraphStyleAttributeName: centred ? centreStyle() : leftStyle(),
               }];
        return;
    }

    if (row.glyph.length > 0) {
        NSFont *font = titleFont();
        NSDictionary *attributes = @{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: SimPlaylistStatusGlyphColor(row.state),
        };
        const NSSize size = [row.glyph sizeWithAttributes:attributes];
        [row.glyph drawAtPoint:NSMakePoint(kSideInset + std::round((kGlyphSlot - size.width) / 2),
                                           std::round((height - size.height) / 2))
                withAttributes:attributes];
    }

    // The right column, as wide as its wider line.
    NSDictionary *progressAttributes = @{
        NSFontAttributeName: progressFont(),
        NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor(),
        NSParagraphStyleAttributeName: rightStyle(),
    };
    NSDictionary *timeAttributes = @{
        NSFontAttributeName: smallFont(),
        NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor(),
        NSParagraphStyleAttributeName: rightStyle(),
    };
    const CGFloat wanted = std::ceil(std::max(row.progress.length ? [row.progress sizeWithAttributes:progressAttributes].width : 0,
                                              row.time.length ? [row.time sizeWithAttributes:timeAttributes].width : 0));
    const CGFloat column = std::min(wanted, std::floor(width * kMaxColumnShare));
    const CGFloat columnX = width - kSideInset - column;
    if (column > 0) {
        if (row.progress.length) {
            [row.progress drawInRect:NSMakeRect(columnX, kTitleTop, column, lineHeight(progressFont()))
                      withAttributes:progressAttributes];
        }
        if (row.time.length) {
            [row.time drawInRect:NSMakeRect(columnX, kDetailTop, column, lineHeight(smallFont()))
                  withAttributes:timeAttributes];
        }
    }

    const CGFloat textRight = column > 0 ? columnX - kColumnGap : width - kSideInset;
    if (textRight > textX) {
        // With no detail, the title sits in the middle.
        const BOOL hasDetail = row.detail.length > 0;
        const CGFloat titleTop = hasDetail ? kTitleTop : std::round((height - lineHeight(titleFont())) / 2);
        [row.title drawInRect:NSMakeRect(textX, titleTop, textRight - textX, lineHeight(titleFont()))
               withAttributes:@{
                   NSFontAttributeName: titleFont(),
                   NSForegroundColorAttributeName: fb2k_ui::textColor(),
                   NSParagraphStyleAttributeName: leftStyle(),
               }];
        if (hasDetail) {
            [row.detail drawInRect:NSMakeRect(textX, kDetailTop, textRight - textX, lineHeight(smallFont()))
                    withAttributes:@{
                        NSFontAttributeName: smallFont(),
                        NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor(),
                        NSParagraphStyleAttributeName: leftStyle(),
                    }];
        }
    }

    if (row.barFraction >= 0) {
        SimPlaylistStatusDrawBar(NSMakeRect(kSideInset, height - kBarBottom - kBarHeight, width - 2 * kSideInset, kBarHeight),
                                 row.barFraction, row.state);
    }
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
        _rows = @[[SimPlaylistStatusRow messageRow:kNoOperations centred:YES]];
        [self makeContent];
    }
    return self;
}

- (void)makeContent {
    _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kRowHeight)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"operation"];
    column.width = kWidth;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_tableView addTableColumn:column];
    _tableView.headerView = nil;
    _tableView.style = NSTableViewStylePlain;
    _tableView.rowHeight = kRowHeight;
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
    _scrollView.contentInsets = NSEdgeInsetsMake(kVerticalInset, 0, kVerticalInset, 0);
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
    const CGFloat rows = (CGFloat)std::max<NSUInteger>(_rows.count, 1);
    return NSMakeSize(kWidth, std::min(rows * kRowHeight + 2 * kVerticalInset, kMaxHeight));
}

- (void)setItems:(const std::vector<Item> &)items {
    NSMutableArray<SimPlaylistStatusRow *> *rows = [NSMutableArray array];
    if (items.empty()) {
        [rows addObject:[SimPlaylistStatusRow messageRow:kNoOperations centred:YES]];
    } else {
        const simplaylist::status::ItemRows counts = simplaylist::status::itemRows(items.size());
        for (size_t i = 0; i < counts.items; i++) [rows addObject:[self rowFor:items[i]]];
        if (counts.more > 0) {
            [rows addObject:[SimPlaylistStatusRow messageRow:stringFrom(simplaylist::status::moreRowText(counts.more))
                                                     centred:NO]];
        }
    }
    _rows = [rows copy];
    [_tableView reloadData];
    [self applyContentSize];
}

- (SimPlaylistStatusRow *)rowFor:(const Item &)item {
    const simplaylist::status::ItemText text = simplaylist::status::itemText(item);
    const std::string clock = text.clockMs ? std::string([self clockText:*text.clockMs].UTF8String ?: "") : std::string();
    SimPlaylistStatusRow *row = [[SimPlaylistStatusRow alloc] init];
    row.message = NO;
    row.state = item.state;
    row.glyph = glyphForIconId(static_cast<uint32_t>(text.glyph)) ?: @"";
    row.title = stringFrom(item.title);
    row.detail = stringFrom(item.detail);
    row.progress = stringFrom(text.progress);
    row.time = stringFrom(simplaylist::status::timeLine(text, clock));
    const auto fraction = simplaylist::status::barFraction(item.done, item.total);
    row.barFraction = fraction ? *fraction : -1;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    // With no clock time, the time line is the state word again: said once.
    NSString *stateWord = stringFrom(text.stateWord);
    for (NSString *part in @[row.title, row.detail, stateWord, row.progress, text.clockMs ? row.time : @""]) {
        if (part.length > 0) [parts addObject:part];
    }
    row.accessibilityText = [parts componentsJoinedByString:@", "];
    return row;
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
        cell = [[SimPlaylistStatusRowCell alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kRowHeight)];
        cell.identifier = kCellIdentifier;
    }
    cell.row = _rows[(NSUInteger)row];
    return cell;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    return NO;
}

@end
