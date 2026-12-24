//
//  IntakeTagReviewWindow.mm
//  foo_jl_intake
//

#import "IntakeTagReviewWindow.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

using namespace intake;

namespace {

NSString *NS(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

std::string STD(NSString *_Nullable s) {
    const char *utf8 = s.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

// The session's window frame (size and position, no setting).
NSRect g_sessionFrame = NSZeroRect;

const CGFloat kMargin = 16;
const CGFloat kRowHeight = 22;
const CGFloat kGroupRowHeight = 26;
const CGFloat kListHeight = 76;  // the notice's lists

NSString *const kColField = @"field";
NSString *const kColCurrent = @"current";
NSString *const kColMb = @"mb";
NSString *const kColDiscogs = @"discogs";
NSString *const kColCanonical = @"canonical";
NSString *const kColNew = @"new";

NSString *columnId(TagColumn c) {
    switch (c) {
        case TagColumn::Field: return kColField;
        case TagColumn::Current: return kColCurrent;
        case TagColumn::Mb: return kColMb;
        case TagColumn::Discogs: return kColDiscogs;
        case TagColumn::Canonical: return kColCanonical;
        case TagColumn::NewValue: return kColNew;
    }
    return kColField;
}

bool columnFromId(NSString *ident, TagColumn &out) {
    for (TagColumn c : {TagColumn::Field, TagColumn::Current, TagColumn::Mb, TagColumn::Discogs, TagColumn::Canonical,
                        TagColumn::NewValue}) {
        if ([ident isEqualToString:columnId(c)]) {
            out = c;
            return true;
        }
    }
    return false;
}

NSColor *hintColour(TagHintColour c) {
    switch (c) {
        case TagHintColour::Green: return [NSColor systemGreenColor];
        case TagHintColour::Red: return [NSColor systemRedColor];
        case TagHintColour::Grey: return [NSColor secondaryLabelColor];
        case TagHintColour::Orange: return [NSColor systemOrangeColor];
        case TagHintColour::None: break;
    }
    return [NSColor secondaryLabelColor];
}

NSTextField *makeLabel(CGFloat size, NSFontWeight weight, NSColor *colour) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = colour;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    // Long lines truncate (the full text is the tooltip) rather than widen
    // the window.
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

NSButton *makeButton(NSString *title, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                forOrientation:NSLayoutConstraintOrientationHorizontal];
    return b;
}

NSStackView *makeRow(NSArray<NSView *> *views, CGFloat spacing) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = spacing;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    return row;
}

// A read-only, selectable text in a scroll view, kListHeight tall (its
// height constraint returned): the notice's listed rows and the CLI's msg.
NSScrollView *makeTextList(NSTextView *__strong *outText, NSLayoutConstraint *__strong *outHeight) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, kListHeight)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, kListHeight)];
    text.editable = NO;
    text.selectable = YES;
    text.richText = NO;
    text.font = [NSFont systemFontOfSize:11];
    text.textColor = [NSColor labelColor];
    text.drawsBackground = NO;
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.autoresizingMask = NSViewWidthSizable;
    text.textContainer.widthTracksTextView = YES;
    text.textContainerInset = NSMakeSize(2, 3);
    scroll.documentView = text;
    scroll.drawsBackground = NO;
    NSLayoutConstraint *height = [scroll.heightAnchor constraintEqualToConstant:kListHeight];
    height.active = YES;
    *outText = text;
    if (outHeight) *outHeight = height;
    return scroll;
}

} // anonymous namespace

#pragma mark - Small types

// A wrapping label whose wrap width is its own alignment-rect width, taken
// at each layout: the notice's line, which may be long and must not be cut
// off. (preferredMaxLayoutWidth is the alignment rect's width; a frame is
// 4 pt wider, see UI/IntakePrefsCards.h.)
@interface IntakeTagWrapLabel : NSTextField
@end
@implementation IntakeTagWrapLabel
- (void)layout {
    [super layout];
    const CGFloat width = NSWidth([self alignmentRectForFrame:self.frame]);
    if (width > 0 && std::fabs(self.preferredMaxLayoutWidth - width) > 0.5) {
        self.preferredMaxLayoutWidth = width;
        [self invalidateIntrinsicContentSize];
    }
}
@end

@implementation IntakeTagNotice
+ (instancetype)noticeWithText:(NSString *)text error:(BOOL)error {
    IntakeTagNotice *n = [[IntakeTagNotice alloc] init];
    n.text = text;
    n.error = error;
    return n;
}
- (instancetype)init {
    if ((self = [super init])) _text = @"";
    return self;
}
@end

@implementation IntakeTagPrompt
- (instancetype)init {
    if ((self = [super init])) {
        _message = @"";
        _info = @"";
        _lines = @[];
        _buttons = @[];
    }
    return self;
}
@end

// A group row (Album, a track, IDs).
@interface IntakeTagGroupItem : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic) size_t index;  // into the window's groups
@property (nonatomic, copy) NSArray *children;
@end
@implementation IntakeTagGroupItem
@end

// A field row of a group. Children (IntakeTagValueItem): a mixed album
// field's values.
@interface IntakeTagRowItem : NSObject {
@public
    std::string path, field, label;
}
@property (nonatomic, copy) NSArray *children;
@end
@implementation IntakeTagRowItem
@end

// One value of a mixed album field, with its files: only shown.
@interface IntakeTagValueItem : NSObject {
@public
    TagCurrentLine line;
}
@property (nonatomic, copy) NSString *key;
@end
@implementation IntakeTagValueItem
@end

// A column pick offered by the right-click menu.
@interface IntakeTagColumnChoice : NSObject {
@public
    TagSource source;
    std::string field;
}
@end
@implementation IntakeTagColumnChoice
@end

#pragma mark - Cells

@interface IntakeTagTextCell : NSTableCellView
@end
@implementation IntakeTagTextCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *field = makeLabel(12, NSFontWeightRegular, [NSColor labelColor]);
        [self addSubview:field];
        self.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [field.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-2],
            [field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}
@end

// A source's cell: the value, its hint word in its colour, "+N" when other
// sources agree. Picked: a tinted background; focused (the keyboard's cell
// in the selected row): a ring.
@interface IntakeTagCandidateCell : NSTableCellView
@property (nonatomic, strong) NSTextField *hintField;
@property (nonatomic, strong) NSTextField *agreeField;
@property (nonatomic) BOOL picked;
@property (nonatomic) BOOL focused;
@end
@implementation IntakeTagCandidateCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *value = makeLabel(12, NSFontWeightRegular, [NSColor labelColor]);
        _hintField = makeLabel(10, NSFontWeightMedium, [NSColor secondaryLabelColor]);
        _agreeField = makeLabel(10, NSFontWeightRegular, [NSColor tertiaryLabelColor]);
        for (NSTextField *f in @[ _hintField, _agreeField ]) {
            [f setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
            [f setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        }
        NSStackView *row = makeRow(@[ value, _hintField, _agreeField ], 4);
        row.detachesHiddenViews = YES;
        [self addSubview:row];
        self.textField = value;
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
            [row.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [row.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}
- (void)setPicked:(BOOL)picked {
    if (_picked == picked) return;
    _picked = picked;
    self.needsDisplay = YES;
}
- (void)setFocused:(BOOL)focused {
    if (_focused == focused) return;
    _focused = focused;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect box = NSInsetRect(self.bounds, 1, 1);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:4 yRadius:4];
    if (_picked) {
        [[[NSColor controlAccentColor] colorWithAlphaComponent:0.22] setFill];
        [path fill];
    }
    if (_focused) {
        [[NSColor keyboardFocusIndicatorColor] setStroke];
        path.lineWidth = 2;
        [path stroke];
    }
}
@end

@class IntakeTagReviewWindow;

// New value's text field, which is also where a value is typed. It tells
// the window itself when the typing ends and when Escape cancels it: a text
// field in a view-based table may get the table as its delegate while it is
// edited, so the window can't rely on being the delegate. Escape must not
// reach the window either (it would close it).
@interface IntakeTagEditField : NSTextField
@property (nonatomic, weak) IntakeTagReviewWindow *owner;
@end

// NSTextField is the field editor's delegate and implements this (it asks
// its own delegate's control:textView:doCommandBySelector:); not declared in
// the SDK's headers.
@interface NSTextField (IntakeFieldEditorDelegate)
- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)command;
@end

@interface IntakeTagReviewWindow (Typing)
- (void)typingEnded:(IntakeTagEditField *)field movement:(NSInteger)movement;
- (void)typingCancelled:(IntakeTagEditField *)field;
@end

@implementation IntakeTagEditField
- (void)textDidEndEditing:(NSNotification *)notification {
    [super textDidEndEditing:notification];
    [self.owner typingEnded:self movement:[notification.userInfo[@"NSTextMovement"] integerValue]];
}
- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(cancelOperation:) && self.owner) {
        [self.owner typingCancelled:self];
        return YES;
    }
    if (![NSTextField instancesRespondToSelector:_cmd]) return NO;
    return [super textView:textView doCommandBySelector:command];
}
@end

// New value: a mark (a worse or different pick, or one a reply marked for
// checking), then the value; typing happens in its text field.
@interface IntakeTagNewValueCell : NSTableCellView
@property (nonatomic, strong) NSImageView *markView;
@end
@implementation IntakeTagNewValueCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _markView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 14, 14)];
        _markView.translatesAutoresizingMaskIntoConstraints = NO;
        _markView.imageScaling = NSImageScaleProportionallyDown;
        IntakeTagEditField *field = [[IntakeTagEditField alloc] initWithFrame:NSMakeRect(0, 0, 80, 18)];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.font = [NSFont systemFontOfSize:12];
        field.textColor = [NSColor labelColor];
        field.bezeled = NO;
        field.bordered = NO;
        field.drawsBackground = NO;
        field.editable = NO;
        field.selectable = NO;
        field.usesSingleLineMode = YES;
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.cell.scrollable = NO;
        [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:_markView];
        [self addSubview:field];
        self.textField = field;
        self.imageView = _markView;
        [NSLayoutConstraint activateConstraints:@[
            [_markView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [_markView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_markView.widthAnchor constraintEqualToConstant:14],
            [_markView.heightAnchor constraintEqualToConstant:14],
            [field.leadingAnchor constraintEqualToAnchor:_markView.trailingAnchor constant:4],
            [field.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-2],
            [field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}
@end

// A group row: its title, and a grey note (why a file takes no writes).
@interface IntakeTagGroupCell : NSTableCellView
@property (nonatomic, strong) NSTextField *noteField;
@end
@implementation IntakeTagGroupCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *title = makeLabel(12, NSFontWeightSemibold, [NSColor labelColor]);
        [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        _noteField = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        NSStackView *row = makeRow(@[ title, _noteField ], 10);
        [self addSubview:row];
        self.textField = title;
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [row.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [row.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}
@end

#pragma mark - Window and table

@interface IntakeTagReviewWindow () <NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate,
                                     NSMenuItemValidation>
- (BOOL)stepFocus:(int)direction;
- (BOOL)pickFocused;
- (BOOL)typeSelected;
- (BOOL)toggleSelectedGroup;
@end

// Escape (outside the field editor) closes, with the prompt.
@interface IntakeTagNSWindow : NSWindow
@property (nonatomic, weak) IntakeTagReviewWindow *owner;
@end
@implementation IntakeTagNSWindow
- (void)cancelOperation:(id)sender {
    [self.owner requestClose];
}
@end

// Left and Right between the cells to pick from, Space picks, Return types,
// Escape closes; on a group row the table's own keys.
@interface IntakeTagOutlineView : NSOutlineView
@property (nonatomic, weak) IntakeTagReviewWindow *owner;
@end
@implementation IntakeTagOutlineView
- (void)keyDown:(NSEvent *)event {
    const NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                             NSEventModifierFlagControl | NSEventModifierFlagShift);
    NSString *chars = event.charactersIgnoringModifiers;
    const unichar c = chars.length ? [chars characterAtIndex:0] : 0;
    IntakeTagReviewWindow *owner = self.owner;
    if (owner && mods == 0) {
        if (c == NSLeftArrowFunctionKey && [owner stepFocus:-1]) return;
        if (c == NSRightArrowFunctionKey && [owner stepFocus:1]) return;
        if (c == ' ' && ([owner pickFocused] || [owner toggleSelectedGroup])) return;
        if ((c == '\r' || c == 3) && ([owner typeSelected] || [owner toggleSelectedGroup])) return;
        if (c == 27) {
            [owner requestClose];
            return;
        }
    }
    [super keyDown:event];
}
@end

@implementation IntakeTagReviewWindow {
    TagReviewModel _model;
    BOOL _hasRelease;
    std::string _openedStatus;
    std::vector<TagGroup> _groups;
    NSArray<IntakeTagGroupItem *> *_items;
    NSMutableSet<NSString *> *_expanded;  // keys of the groups and mixed rows shown expanded
    NSMutableSet<NSString *> *_seen;      // group keys shown at least once
    BOOL _reloading;
    BOOL _groupCollapsing;
    TagColumn _focus;
    NSMutableDictionary<NSNumber *, NSString *> *_blocks;

    // typing New value
    IntakeTagRowItem *_editing;
    IntakeTagEditField *_editField;
    NSString *_editStart;
    BOOL _reloadPending;

    // progress
    NSString *_progressActivity;
    NSString *_progressDetail;
    NSTimeInterval _progressStart;
    NSTimer *_timer;

    BOOL _closed;
    BOOL _closing;

    // header
    NSStackView *_header;
    NSTextField *_titleLabel;
    NSTextField *_statusLabel;
    NSTextField *_statusChangeLabel;
    NSStackView *_mbRow;
    NSTextField *_mbLabel;
    NSPopUpButton *_mbPopup;
    NSStackView *_discogsRow;
    NSTextField *_discogsLabel;
    NSPopUpButton *_discogsPopup;
    NSStackView *_issuesStack;
    NSStackView *_recoveryRow;
    NSTextField *_recoveryLabel;
    NSButton *_finishButton;
    NSStackView *_writeRow;
    NSTextField *_writeLabel;
    NSButton *_readAgainButton;
    NSTextField *_headerNoteLabel;
    NSStackView *_progressRow;
    NSTextField *_progressLabel;
    NSButton *_stopButton;
    NSTextField *_progressNoteLabel;

    // table
    NSScrollView *_scroll;
    IntakeTagOutlineView *_outline;
    NSMutableDictionary<NSString *, NSTableColumn *> *_columns;
    NSMutableDictionary<NSString *, NSNumber *> *_preferredWidths;
    NSString *_shownColumns;  // the shown column ids when the widths were last fitted

    // notice
    NSStackView *_noticeBox;
    IntakeTagNotice *_notice;
    NSTextField *_noticeLabel;
    NSScrollView *_noticeLinesScroll;
    NSTextView *_noticeLinesText;
    NSLayoutConstraint *_noticeLinesHeight;
    NSButton *_detailToggle;
    NSScrollView *_detailScroll;
    NSTextView *_detailText;
    NSButton *_noticeButton;

    // footer
    NSButton *_rememberBox;
    NSTextField *_rememberNames;
    NSTextField *_countLabel;
    NSButton *_clearButton;
    NSPopUpButton *_undoPopup;
    NSButton *_allBetterButton;
    NSButton *_previewButton;
    NSButton *_closeButton;
    NSButton *_applyButton;
}

- (instancetype)init {
    IntakeTagNSWindow *window =
        [[IntakeTagNSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1040, 660)
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    window.releasedWhenClosed = NO;  // ARC owns it through the controller
    window.title = @"Review tags";
    window.contentMinSize = NSMakeSize(760, 440);
    window.hidesOnDeactivate = NO;
    self = [super initWithWindow:window];
    if (self) {
        window.owner = self;
        window.delegate = self;
        _expanded = [NSMutableSet set];
        _seen = [NSMutableSet set];
        _blocks = [NSMutableDictionary dictionary];
        _columns = [NSMutableDictionary dictionary];
        _preferredWidths = [NSMutableDictionary dictionary];
        _items = @[];
        _focus = TagColumn::Current;
        _clock = ^NSTimeInterval {
            return [NSProcessInfo processInfo].systemUptime;
        };
        [self buildViews];
        if (!NSIsEmptyRect(g_sessionFrame)) [window setFrame:g_sessionFrame display:NO];
        else [window center];
        [self reloadAll];
    }
    return self;
}

#pragma mark Building

- (void)buildViews {
    NSView *content = self.window.contentView;

    // Header.
    _titleLabel = makeLabel(15, NSFontWeightSemibold, [NSColor labelColor]);
    _statusLabel = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    _statusChangeLabel = makeLabel(11, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _mbLabel = makeLabel(11, NSFontWeightRegular, [NSColor labelColor]);
    _mbPopup = [self releasePopup];
    _mbRow = makeRow(@[ _mbLabel, _mbPopup ], 8);
    _discogsLabel = makeLabel(11, NSFontWeightRegular, [NSColor labelColor]);
    _discogsPopup = [self releasePopup];
    _discogsRow = makeRow(@[ _discogsLabel, _discogsPopup ], 8);
    _issuesStack = [NSStackView stackViewWithViews:@[]];
    _issuesStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _issuesStack.alignment = NSLayoutAttributeLeading;
    _issuesStack.spacing = 2;
    _issuesStack.translatesAutoresizingMaskIntoConstraints = NO;
    _recoveryLabel = makeLabel(11, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _finishButton = makeButton(@"Finish the interrupted write", self, @selector(finishClicked:));
    _finishButton.controlSize = NSControlSizeSmall;
    _recoveryRow = makeRow(@[ _recoveryLabel, _finishButton ], 8);
    _writeLabel = makeLabel(11, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _readAgainButton = makeButton(@"Read again", self, @selector(readAgainClicked:));
    _readAgainButton.controlSize = NSControlSizeSmall;
    _writeRow = makeRow(@[ _writeLabel, _readAgainButton ], 8);
    _headerNoteLabel = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    _progressLabel = makeLabel(11, NSFontWeightRegular, [NSColor labelColor]);
    _progressLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _stopButton = makeButton(@"Stop", self, @selector(stopClicked:));
    _stopButton.controlSize = NSControlSizeSmall;
    _progressRow = makeRow(@[ _progressLabel, _stopButton ], 8);
    _progressNoteLabel = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);

    _header = [NSStackView stackViewWithViews:@[
        _titleLabel, _statusLabel, _statusChangeLabel, _mbRow, _discogsRow, _issuesStack, _recoveryRow, _writeRow,
        _headerNoteLabel, _progressRow, _progressNoteLabel
    ]];
    _header.orientation = NSUserInterfaceLayoutOrientationVertical;
    _header.alignment = NSLayoutAttributeLeading;
    _header.spacing = 3;
    _header.detachesHiddenViews = YES;
    _header.translatesAutoresizingMaskIntoConstraints = NO;
    [_header setCustomSpacing:5 afterView:_titleLabel];

    // Table.
    _outline = [[IntakeTagOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 400)];
    _outline.owner = self;
    _outline.style = NSTableViewStyleFullWidth;
    _outline.rowHeight = kRowHeight;
    _outline.indentationPerLevel = 10;
    _outline.floatsGroupRows = NO;
    _outline.allowsMultipleSelection = NO;
    _outline.allowsEmptySelection = YES;
    _outline.allowsColumnReordering = NO;
    _outline.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _outline.autoresizesOutlineColumn = NO;
    _outline.intercellSpacing = NSMakeSize(4, 2);
    _outline.usesAlternatingRowBackgroundColors = NO;
    struct ColumnSpec {
        TagColumn column;
        NSString *title;
        CGFloat width, minWidth;
    };
    const ColumnSpec specs[] = {
        {TagColumn::Field, @"Field", 160, 110},
        {TagColumn::Current, @"Current", 180, 90},
        {TagColumn::Mb, NS(tagSourceTitle(TagSource::Mb)), 180, 90},
        {TagColumn::Discogs, NS(tagSourceTitle(TagSource::Discogs)), 180, 90},
        {TagColumn::Canonical, NS(tagSourceTitle(TagSource::Canonical)), 150, 80},
        {TagColumn::NewValue, @"New value", 190, 100},
    };
    for (const ColumnSpec &spec : specs) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:columnId(spec.column)];
        col.title = spec.title;
        col.width = spec.width;
        col.minWidth = spec.minWidth;
        col.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
        col.editable = NO;
        [_outline addTableColumn:col];
        _columns[columnId(spec.column)] = col;
        _preferredWidths[columnId(spec.column)] = @(spec.width);
    }
    _columns[kColCurrent].headerToolTip = @"What the files say now. Click a cell to keep it (clears the pick).";
    _columns[kColNew].headerToolTip = @"The value picked. Double-click or press Return to type one; "
                                      @"an empty value removes the field.";
    _outline.outlineTableColumn = _columns[kColField];
    _outline.dataSource = self;
    _outline.delegate = self;
    _outline.target = self;
    _outline.action = @selector(outlineClicked:);
    _outline.doubleAction = @selector(outlineDoubleClicked:);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.delegate = self;
    _outline.menu = menu;

    _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 400)];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.documentView = _outline;
    _scroll.hasVerticalScroller = YES;
    _scroll.hasHorizontalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSBezelBorder;
    [_scroll setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    [_scroll setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationVertical];
    [_scroll.heightAnchor constraintGreaterThanOrEqualToConstant:160].active = YES;

    // Notice.
    _noticeLabel = [IntakeTagWrapLabel wrappingLabelWithString:@""];
    _noticeLabel.font = [NSFont systemFontOfSize:12];
    _noticeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _noticeLabel.selectable = YES;
    _noticeLinesScroll = makeTextList(&_noticeLinesText, &_noticeLinesHeight);
    _detailToggle = [NSButton buttonWithTitle:@"Details" target:self action:@selector(detailToggled:)];
    _detailToggle.bezelStyle = NSBezelStyleDisclosure;
    [_detailToggle setButtonType:NSButtonTypePushOnPushOff];
    _detailToggle.title = @"";
    _detailToggle.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *detailTitle = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detailTitle.stringValue = @"Details from intake";
    NSStackView *detailRow = makeRow(@[ _detailToggle, detailTitle ], 2);
    _detailScroll = makeTextList(&_detailText, nullptr);
    _detailText.font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular];
    _noticeButton = makeButton(@"", self, @selector(noticeButtonClicked:));
    _noticeBox = [NSStackView stackViewWithViews:@[ _noticeLabel, _noticeLinesScroll, detailRow, _detailScroll, _noticeButton ]];
    _noticeBox.orientation = NSUserInterfaceLayoutOrientationVertical;
    _noticeBox.alignment = NSLayoutAttributeLeading;
    _noticeBox.spacing = 4;
    _noticeBox.detachesHiddenViews = YES;
    _noticeBox.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *v in @[ _noticeLabel, _noticeLinesScroll, _detailScroll ]) {
        [v.widthAnchor constraintEqualToAnchor:_noticeBox.widthAnchor].active = YES;
    }

    // Footer.
    _rememberBox = [NSButton checkboxWithTitle:@"Remember these artist spellings" target:nil action:nil];
    _rememberBox.translatesAutoresizingMaskIntoConstraints = NO;
    _rememberNames = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    NSStackView *rememberRow = makeRow(@[ _rememberBox, _rememberNames ], 8);
    _countLabel = makeLabel(12, NSFontWeightRegular, [NSColor labelColor]);
    _clearButton = makeButton(@"Clear stored picks", self, @selector(clearClicked:));
    _undoPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    _undoPopup.translatesAutoresizingMaskIntoConstraints = NO;
    _undoPopup.target = self;
    _undoPopup.action = @selector(undoChosen:);
    _allBetterButton = makeButton(@"Pick all better", self, @selector(allBetterClicked:));
    _previewButton = makeButton(@"Preview…", self, @selector(previewClicked:));
    _closeButton = makeButton(@"Close", self, @selector(closeClicked:));
    _applyButton = makeButton(@"Store for Execute", self, @selector(applyClicked:));
    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *buttonRow = makeRow(@[
        _countLabel, spacer, _clearButton, _undoPopup, _allBetterButton, _previewButton, _closeButton, _applyButton
    ], 8);
    buttonRow.detachesHiddenViews = YES;

    NSStackView *main = [NSStackView stackViewWithViews:@[ _header, _scroll, _noticeBox, rememberRow, buttonRow ]];
    main.orientation = NSUserInterfaceLayoutOrientationVertical;
    main.alignment = NSLayoutAttributeLeading;
    main.spacing = 10;
    main.detachesHiddenViews = YES;
    main.translatesAutoresizingMaskIntoConstraints = NO;
    [main setCustomSpacing:6 afterView:rememberRow];
    [content addSubview:main];
    [NSLayoutConstraint activateConstraints:@[
        [main.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [main.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [main.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [main.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kMargin],
    ]];
    for (NSView *v in @[ _header, _scroll, _noticeBox, buttonRow ]) {
        [v.widthAnchor constraintEqualToAnchor:main.widthAnchor].active = YES;
    }
    for (NSView *v in @[ _titleLabel, _statusLabel, _statusChangeLabel, _headerNoteLabel, _progressNoteLabel ]) {
        [v.widthAnchor constraintLessThanOrEqualToAnchor:_header.widthAnchor].active = YES;
    }
    for (NSStackView *row in @[ _mbRow, _discogsRow, _issuesStack, _recoveryRow, _writeRow, _progressRow ]) {
        [row.widthAnchor constraintLessThanOrEqualToAnchor:_header.widthAnchor].active = YES;
    }
    [rememberRow.widthAnchor constraintLessThanOrEqualToAnchor:main.widthAnchor].active = YES;

    _noticeBox.hidden = YES;
    _progressRow.hidden = YES;
    _progressNoteLabel.hidden = YES;
    _detailScroll.hidden = YES;
}

- (NSPopUpButton *)releasePopup {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    popup.controlSize = NSControlSizeSmall;
    popup.font = [NSFont systemFontOfSize:11];
    popup.target = self;
    popup.action = @selector(releaseChosen:);
    [popup setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return popup;
}

#pragma mark The model

- (TagReviewModel *)model {
    return &_model;
}

- (BOOL)hasRelease {
    return _hasRelease;
}

- (TagMergeSummary)openRelease:(TagRelease)release {
    _openedStatus = release.status;
    _hasRelease = YES;
    const TagMergeSummary s = _model.open(std::move(release));
    [self modelDidChange];
    return s;
}

- (TagMergeSummary)mergeRelease:(TagRelease)release kind:(TagReviewModel::MergeKind)kind {
    if (!_hasRelease) return [self openRelease:std::move(release)];
    const TagMergeSummary s = _model.merge(std::move(release), kind);
    [self modelDidChange];
    return s;
}

- (void)modelDidChange {
    if (_closed) return;
    if (_editing) {
        _reloadPending = YES;
        return;
    }
    [self reloadAll];
}

#pragma mark Reloading

// A row's or group's key, kept across reloads (expansion, selection).
static NSString *rowKey(const std::string &path, const std::string &field) {
    return [NSString stringWithFormat:@"row:%@\n%@", NS(path), NS(field)];
}

static NSString *groupKey(const TagGroup &g) {
    switch (g.kind) {
        case TagGroupKind::Album: return @"album";
        case TagGroupKind::Ids: return @"ids";
        case TagGroupKind::Track: break;
    }
    return [@"track:" stringByAppendingString:NS(g.trackPath)];
}

- (NSString *)keyForItem:(id)item {
    if ([item isKindOfClass:[IntakeTagGroupItem class]]) return ((IntakeTagGroupItem *)item).key;
    if ([item isKindOfClass:[IntakeTagRowItem class]]) {
        IntakeTagRowItem *r = item;
        return rowKey(r->path, r->field);
    }
    if ([item isKindOfClass:[IntakeTagValueItem class]]) return ((IntakeTagValueItem *)item).key;
    return nil;
}

// The values under a mixed album field's row; none when its files agree.
- (NSArray *)valueItemsFor:(IntakeTagRowItem *)item {
    const TagFieldRow *row = item->path.empty() ? _model.release().row("", item->field) : nullptr;
    if (!row) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (TagCurrentLine &line : tagCurrentLines(*row)) {
        IntakeTagValueItem *value = [[IntakeTagValueItem alloc] init];
        value.key = [NSString stringWithFormat:@"%@ value %lu", [self keyForItem:item], (unsigned long)out.count];
        value->line = std::move(line);
        [out addObject:value];
    }
    return out;
}

// The mixed rows of a shown group that were left expanded.
- (void)expandRowsOf:(IntakeTagGroupItem *)group {
    for (IntakeTagRowItem *row in group.children) {
        if (row.children.count && [_expanded containsObject:[self keyForItem:row]]) [_outline expandItem:row];
    }
}

- (void)reloadAll {
    if (_closed) return;
    if (_editing) {  // a reload would drop the typing: after it
        _reloadPending = YES;
        [self updateFooter];
        return;
    }
    _reloadPending = NO;
    const TagRelease &r = _model.release();
    NSString *selectedKey = nil;
    if (_outline.selectedRow >= 0) selectedKey = [self keyForItem:[_outline itemAtRow:_outline.selectedRow]];

    _groups = _hasRelease ? tagGroups(r) : std::vector<TagGroup>();
    NSMutableArray<IntakeTagGroupItem *> *items = [NSMutableArray array];
    for (size_t i = 0; i < _groups.size(); i++) {
        const TagGroup &g = _groups[i];
        if (g.rows.empty()) continue;  // an IDs group with no ID fields
        IntakeTagGroupItem *item = [[IntakeTagGroupItem alloc] init];
        item.key = groupKey(g);
        item.index = i;
        NSMutableArray *children = [NSMutableArray array];
        for (const TagRowRef &ref : g.rows) {
            IntakeTagRowItem *row = [[IntakeTagRowItem alloc] init];
            row->path = ref.path;
            row->field = ref.field;
            row->label = ref.label;
            row.children = [self valueItemsFor:row];
            [children addObject:row];
        }
        item.children = children;
        if (![_seen containsObject:item.key]) {
            [_seen addObject:item.key];
            if (!g.collapsed) [_expanded addObject:item.key];
        }
        [items addObject:item];
    }
    _items = items;

    const TagColumns cols = tagColumns(r);
    _columns[kColCurrent].title = NS(cols.currentTitle);
    _columns[kColMb].hidden = !cols.mb;
    _columns[kColDiscogs].hidden = !cols.discogs;
    _columns[kColCanonical].hidden = !cols.canonical;
    const std::vector<TagColumn> shown = tagVisibleColumns(cols);
    if (std::find(shown.begin(), shown.end(), _focus) == shown.end() || _focus == TagColumn::Field ||
        _focus == TagColumn::NewValue) {
        _focus = TagColumn::Current;
    }

    [self fitColumnsIfShownChanged:shown];
    _reloading = YES;
    [_outline reloadData];
    for (IntakeTagGroupItem *item in _items) {
        if ([_expanded containsObject:item.key]) {
            [_outline expandItem:item];
            [self expandRowsOf:item];
        } else {
            [_outline collapseItem:item];
        }
    }
    _reloading = NO;
    if (selectedKey) {
        const NSInteger row = [self rowForKey:selectedKey];
        if (row >= 0) [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:NSUInteger(row)] byExtendingSelection:NO];
        else [_outline deselectAll:nil];
    }
    [self updateHeader];
    [self updateFooter];
}

// When a column is shown or hidden, the shown ones share the table's width
// in their preferred proportions (hiding and showing columns in a table that
// resizes them uniformly leaves the others at odd widths). A user's column
// widths are kept otherwise.
- (void)fitColumnsIfShownChanged:(const std::vector<TagColumn> &)shown {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (TagColumn c : shown) [ids addObject:columnId(c)];
    NSString *key = [ids componentsJoinedByString:@","];
    if ([key isEqualToString:_shownColumns]) return;
    _shownColumns = key;
    const CGFloat available = NSWidth(_scroll.contentView.bounds) - _outline.intercellSpacing.width * CGFloat(ids.count);
    CGFloat total = 0;
    for (NSString *ident in ids) total += _preferredWidths[ident].doubleValue;
    if (available <= 0 || total <= 0) return;
    for (NSString *ident in ids) {
        NSTableColumn *col = _columns[ident];
        col.width = std::max(col.minWidth, std::floor(_preferredWidths[ident].doubleValue * available / total));
    }
}

- (NSInteger)rowForKey:(NSString *)key {
    for (NSInteger row = 0; row < _outline.numberOfRows; row++) {
        if ([[self keyForItem:[_outline itemAtRow:row]] isEqualToString:key]) return row;
    }
    return -1;
}

- (NSInteger)rowForPath:(const std::string &)path field:(const std::string &)field {
    return [self rowForKey:rowKey(path, field)];
}

- (NSInteger)rowForGroup:(NSString *)key {
    return [self rowForKey:key];
}

// Redraws the rows whose picks or focus may have changed.
- (void)reloadRows:(NSIndexSet *)rows {
    NSMutableIndexSet *valid = [NSMutableIndexSet indexSet];
    // The row being typed in keeps its view (a reload would drop the typing).
    const NSInteger typing = _editing ? [_outline rowForItem:_editing] : -1;
    [rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *) {
        if (row < NSUInteger(self->_outline.numberOfRows) && NSInteger(row) != typing) [valid addIndex:row];
    }];
    if (valid.count == 0) return;
    [_outline reloadDataForRowIndexes:valid
                        columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _outline.numberOfColumns)]];
}

#pragma mark Header

- (void)setLabel:(NSTextField *)label text:(const std::string &)text {
    NSString *s = NS(text);
    label.stringValue = s;
    label.toolTip = s.length ? s : nil;
    label.hidden = s.length == 0;
}

- (void)updateHeader {
    const TagRelease &r = _model.release();
    NSString *placeholder = self.placeholderTitle;
    if (_hasRelease) {
        self.window.title = NS(tagWindowTitle(r));
        [self setLabel:_titleLabel text:tagReleaseTitle(r)];
        [self setLabel:_statusLabel text:tagStatusLine(r)];
    } else {
        self.window.title = placeholder.length ? placeholder : @"Review tags";
        [self setLabel:_titleLabel text:STD(placeholder)];
        _statusLabel.hidden = YES;
    }
    [self setLabel:_statusChangeLabel text:tagStatusChangeLine(_openedStatus, STD(self.liveStatus))];
    [self updateSource:TagSource::Mb row:_mbRow label:_mbLabel popup:_mbPopup];
    [self updateSource:TagSource::Discogs row:_discogsRow label:_discogsLabel popup:_discogsPopup];

    for (NSView *v in [_issuesStack.arrangedSubviews copy]) {
        [_issuesStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    if (_hasRelease) {
        for (const std::string &line : tagHeaderIssueLines(r)) {
            NSTextField *label = makeLabel(11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
            [self setLabel:label text:line];
            [_issuesStack addArrangedSubview:label];
            [label.widthAnchor constraintLessThanOrEqualToAnchor:_issuesStack.widthAnchor].active = YES;
        }
    }
    _issuesStack.hidden = _issuesStack.arrangedSubviews.count == 0;

    [self setLabel:_recoveryLabel text:tagIssueText("recovery_pending")];
    _recoveryRow.hidden = !(_hasRelease && r.recoveryPending);
    [self setLabel:_writeLabel text:tagIssueText("write_in_progress")];
    _writeRow.hidden = !(_hasRelease && r.writeInProgress);
    [self setLabel:_headerNoteLabel text:STD(self.headerNote)];
    [self updateControls];
}

- (void)updateSource:(TagSource)source row:(NSStackView *)row label:(NSTextField *)label popup:(NSPopUpButton *)popup {
    const TagRelease &r = _model.release();
    const std::string line = _hasRelease ? tagSourceLine(r, source) : std::string();
    [self setLabel:label text:line];
    row.hidden = line.empty();
    [popup removeAllItems];
    const TagSourceRelease &s = source == TagSource::Mb ? r.mb : r.discogs;
    [popup addItemWithTitle:@"Other release"];  // a pull-down's title item
    size_t others = 0;
    for (const TagAlternative &a : s.alternatives) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NS(tagAlternativeLabel(a)) action:nil keyEquivalent:@""];
        item.representedObject = NS(a.releaseId);
        if (a.releaseId == s.releaseId) item.state = NSControlStateValueOn;
        else others++;
        [popup.menu addItem:item];
    }
    popup.hidden = line.empty() || others == 0;
    popup.tag = NSInteger(source);
}

#pragma mark Footer and controls

- (BOOL)blocked:(IntakeTagControls)control {
    return _blocks[@(control)] != nil;
}

- (NSString *)blockReason:(IntakeTagControls)control {
    return _blocks[@(control)];
}

- (void)blockControls:(IntakeTagControls)controls reason:(NSString *)why {
    for (NSUInteger bit = 1; bit <= IntakeTagControlSwitchRelease; bit <<= 1) {
        if (!(controls & bit)) continue;
        if (why) _blocks[@(bit)] = [why copy];
        else [_blocks removeObjectForKey:@(bit)];
    }
    [self updateControls];
}

- (void)setButton:(NSButton *)button enabled:(BOOL)enabled why:(NSString *)why {
    button.enabled = enabled;
    button.toolTip = enabled ? nil : why;
}

- (BOOL)picksAllowed {
    return _hasRelease && _model.picksEnabled() && ![self blocked:IntakeTagControlPicks];
}

- (void)updateControls {
    const TagRelease &r = _model.release();
    const TagApplyState apply = _model.applyState();
    _applyButton.title = NS(apply.title);
    NSString *applyWhy = !_hasRelease ? @"No album read yet" : [self blockReason:IntakeTagControlApply] ?: NS(apply.why);
    [self setButton:_applyButton enabled:_hasRelease && apply.enabled && ![self blocked:IntakeTagControlApply] why:applyWhy];

    const TagCounts counts = _model.counts();
    NSString *previewWhy = [self blockReason:IntakeTagControlPreview];
    if (!previewWhy && counts.picked == 0) previewWhy = @"No changes picked";
    if (!previewWhy && r.filesFrom == TagFilesFrom::Unknown) previewWhy = @"Intake named no files to write";
    [self setButton:_previewButton enabled:_hasRelease && !previewWhy why:previewWhy];

    NSString *betterWhy = [self blockReason:IntakeTagControlAllBetter] ?: [self blockReason:IntakeTagControlPicks];
    if (!betterWhy && _hasRelease && !_model.picksEnabled()) betterWhy = @"An earlier tag write was interrupted: finish it first";
    [self setButton:_allBetterButton enabled:_hasRelease && !betterWhy why:betterWhy];

    _clearButton.hidden = !(_hasRelease && r.choices.present && !r.choices.written);
    [self setButton:_clearButton enabled:![self blocked:IntakeTagControlClear] why:[self blockReason:IntakeTagControlClear]];

    const std::vector<TagUndoRecord> undo = _hasRelease ? tagUndoMenu(r) : std::vector<TagUndoRecord>();
    [_undoPopup removeAllItems];
    [_undoPopup addItemWithTitle:@"Undo…"];
    for (const TagUndoRecord &u : undo) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NS(tagUndoLabel(u)) action:nil keyEquivalent:@""];
        item.representedObject = NS(u.undoId);
        [_undoPopup.menu addItem:item];
    }
    _undoPopup.hidden = undo.empty();
    _undoPopup.enabled = ![self blocked:IntakeTagControlUndo];
    _undoPopup.toolTip = [self blockReason:IntakeTagControlUndo] ?: @"Undo a tag write: the records are kept";

    [self setButton:_finishButton enabled:![self blocked:IntakeTagControlFinish] why:[self blockReason:IntakeTagControlFinish]];
    [self setButton:_readAgainButton
            enabled:![self blocked:IntakeTagControlReadAgain]
                why:[self blockReason:IntakeTagControlReadAgain]];
    for (NSPopUpButton *p in @[ _mbPopup, _discogsPopup ]) {
        p.enabled = ![self blocked:IntakeTagControlSwitchRelease];
        p.toolTip = [self blockReason:IntakeTagControlSwitchRelease] ?: @"Compare with another release";
    }
}

- (void)updateFooter {
    _countLabel.stringValue = _hasRelease ? NS(_model.footerText()) : @"";
    const std::string names = tagRememberNamesText(_model.rememberArtistNames());
    _rememberNames.stringValue = NS(names);
    _rememberNames.toolTip = names.empty() ? nil : NS(names);
    _rememberNames.hidden = names.empty();
    _rememberBox.enabled = !names.empty();
    if (names.empty()) _rememberBox.state = NSControlStateValueOff;
    [self updateControls];
}

- (BOOL)rememberArtist {
    return _rememberBox.enabled && _rememberBox.state == NSControlStateValueOn;
}

- (void)setPlaceholderTitle:(NSString *)placeholderTitle {
    _placeholderTitle = [placeholderTitle copy];
    [self updateHeader];
}

- (void)setLiveStatus:(NSString *)liveStatus {
    _liveStatus = [liveStatus copy];
    [self updateHeader];
}

- (void)setHeaderNote:(NSString *)headerNote {
    _headerNote = [headerNote copy];
    [self updateHeader];
}

#pragma mark Progress and notices

- (void)showProgress:(NSString *)activity detail:(NSString *)detail startedAt:(NSTimeInterval)start stoppable:(BOOL)stoppable {
    if (_closed) return;
    _progressActivity = [activity copy];
    _progressDetail = [detail copy];
    _progressStart = start;
    _stopButton.hidden = !stoppable;
    _progressRow.hidden = NO;
    [self tickProgress];
    if (!_timer) {
        __weak IntakeTagReviewWindow *weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:1.0
                                        repeats:YES
                                          block:^(NSTimer *) {
                                              [weakSelf tickProgress];
                                          }];
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    }
}

- (void)tickProgress {
    if (!_progressActivity) return;
    const NSTimeInterval now = self.clock ? self.clock() : _progressStart;
    _progressLabel.stringValue =
        NS(tagProgressText(STD(_progressActivity), now - _progressStart, STD(_progressDetail)));
}

- (void)setProgressNote:(NSString *)note {
    [self setLabel:_progressNoteLabel text:STD(note)];
}

- (void)hideProgress {
    [_timer invalidate];
    _timer = nil;
    _progressActivity = nil;
    _progressDetail = nil;
    _progressLabel.stringValue = @"";
    _progressRow.hidden = YES;
    [self setProgressNote:nil];
}

- (void)showNotice:(IntakeTagNotice *)notice {
    _notice = notice;
    if (!notice) {
        _noticeBox.hidden = YES;
        return;
    }
    _noticeLabel.stringValue = notice.text ?: @"";
    _noticeLabel.textColor = notice.error ? [NSColor systemRedColor] : [NSColor labelColor];
    _noticeLabel.hidden = _noticeLabel.stringValue.length == 0;
    NSString *lines = notice.lines.count ? [notice.lines componentsJoinedByString:@"\n"] : @"";
    _noticeLinesText.string = lines;
    _noticeLinesScroll.hidden = lines.length == 0;
    // As tall as its lines, up to kListHeight (then it scrolls).
    _noticeLinesHeight.constant = std::min<CGFloat>(kListHeight, 10 + 14 * CGFloat(notice.lines.count));
    _detailText.string = notice.detail ?: @"";
    _detailToggle.superview.hidden = notice.detail.length == 0;
    _detailToggle.state = NSControlStateValueOff;
    _detailScroll.hidden = YES;
    _noticeButton.title = notice.buttonTitle ?: @"";
    _noticeButton.hidden = notice.buttonTitle.length == 0 || notice.buttonRequest == IntakeTagRequestNone;
    _noticeBox.hidden = NO;
}

- (void)showPreview:(const TagApplyReply &)reply {
    const TagPreview p = tagPreview(reply, _model.release());
    IntakeTagPrompt *prompt = [[IntakeTagPrompt alloc] init];
    prompt.message = NS(p.title);
    prompt.info = p.changes ? NS(p.info) : @"";
    NSMutableArray *lines = [NSMutableArray array];
    for (const std::string &line : p.lines) [lines addObject:NS(line)];
    prompt.lines = lines;
    prompt.buttons = @[ @"OK" ];
    [self runPrompt:prompt done:^(NSInteger) {
    }];
}

#pragma mark Prompts

- (void)runPrompt:(IntakeTagPrompt *)prompt done:(void (^)(NSInteger chosen))done {
    if (self.prompter) {
        self.prompter(prompt, done);
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = prompt.message;
    alert.informativeText = prompt.info;
    for (NSString *title in prompt.buttons) [alert addButtonWithTitle:title];
    if (prompt.lines.count) {
        NSTextView *text = nil;
        NSScrollView *list = makeTextList(&text, nullptr);
        list.translatesAutoresizingMaskIntoConstraints = YES;
        const CGFloat height = std::min<CGFloat>(260, 18 + 15 * CGFloat(prompt.lines.count));
        for (NSLayoutConstraint *c in [list.constraints copy]) [list removeConstraint:c];
        list.frame = NSMakeRect(0, 0, 460, height);
        text.frame = NSMakeRect(0, 0, 460, height);
        text.string = [prompt.lines componentsJoinedByString:@"\n"];
        alert.accessoryView = list;
    }
    if (self.window.visible) {
        [alert beginSheetModalForWindow:self.window
                      completionHandler:^(NSModalResponse response) {
                          done(NSInteger(response - NSAlertFirstButtonReturn));
                      }];
    } else {
        done(NSInteger([alert runModal] - NSAlertFirstButtonReturn));
    }
}

#pragma mark Showing and closing

- (void)showAndFocus {
    if (_closed) return;
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:_outline];
}

- (BOOL)closed {
    return _closed;
}

- (void)requestClose {
    if (_closed || _closing) return;
    [self commitTyping];
    if (_model.picksLostOnClose(self.runningWrite) == 0) {
        [self closeNow];
        return;
    }
    [self askDiscardThenClose];
}

- (void)askDiscardThenClose {
    const size_t lost = _model.picksLostOnClose(self.runningWrite);
    const BOOL writing = self.runningWrite != TagRunningWrite::None;
    IntakeTagPrompt *prompt = [[IntakeTagPrompt alloc] init];
    prompt.message = writing ? @"Close without applying all picked changes?"
                             : @"Close without applying the picked changes?";
    NSString *what = writing ? @"part of the running tag write" : @"stored or written";
    prompt.info =
        lost == 1
            ? [NSString stringWithFormat:@"1 picked change is not %@. It is lost when the window closes.", what]
            : [NSString stringWithFormat:@"%zu picked changes are not %@. They are lost when the window closes.",
                                         lost, what];
    prompt.buttons = @[ @"Discard and close", @"Cancel" ];
    __weak IntakeTagReviewWindow *weakSelf = self;
    [self runPrompt:prompt done:^(NSInteger chosen) {
        if (chosen == 0) [weakSelf closeNow];
    }];
}

- (void)closeWithoutAsking {
    if (_closed) return;
    if (_editing) [self cancelTyping];
    [self closeNow];
}

- (void)closeNow {
    if (_closed || _closing) return;
    _closing = YES;
    [self.window close];  // windowWillClose: tears down
    if (!_closed) [self tearDown];  // a window never shown
}

// The close box and Cmd-W.
- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (_closing) return YES;
    if (_closed) return YES;
    [self commitTyping];
    if (_model.picksLostOnClose(self.runningWrite) == 0) {
        _closing = YES;
        return YES;
    }
    [self askDiscardThenClose];
    return NO;
}

- (void)windowWillClose:(NSNotification *)notification {
    [self tearDown];
}

- (void)tearDown {
    if (_closed) return;
    _closed = YES;
    // The delegate may drop its reference in its callback below; the
    // controller and its window live until AppKit has finished the close.
    IntakeTagReviewWindow *keep = self;
    NSWindow *keepWindow = self.window;
    dispatch_async(dispatch_get_main_queue(), ^{
        (void)keep;
        (void)keepWindow;
    });
    g_sessionFrame = self.window.frame;
    [_timer invalidate];
    _timer = nil;
    _outline.delegate = nil;
    _outline.dataSource = nil;
    _outline.target = nil;
    _outline.menu.delegate = nil;
    _outline.owner = nil;
    ((IntakeTagNSWindow *)self.window).owner = nil;
    self.window.delegate = nil;
    [self.delegate tagReviewWindowDidClose:self];
}

#pragma mark Buttons

- (void)request:(IntakeTagRequest)request {
    if (_closed) return;
    [self commitTyping];
    [self.delegate tagReviewWindow:self request:request];
}

- (void)previewClicked:(id)sender {
    [self request:IntakeTagRequestPreview];
}
- (void)allBetterClicked:(id)sender {
    [self request:IntakeTagRequestAllBetter];
}
- (void)applyClicked:(id)sender {
    [self commitTyping];  // the typed value counts
    if (!_applyButton.enabled) return;
    [self request:IntakeTagRequestApply];
}
- (void)clearClicked:(id)sender {
    [self request:IntakeTagRequestClear];
}
- (void)finishClicked:(id)sender {
    [self request:IntakeTagRequestFinish];
}
- (void)readAgainClicked:(id)sender {
    [self request:IntakeTagRequestReadAgain];
}
- (void)stopClicked:(id)sender {
    [self request:IntakeTagRequestStop];
}
- (void)closeClicked:(id)sender {
    [self requestClose];
}
- (void)noticeButtonClicked:(id)sender {
    if (_notice && _notice.buttonRequest != IntakeTagRequestNone) [self request:_notice.buttonRequest];
}
- (void)detailToggled:(id)sender {
    _detailScroll.hidden = _detailToggle.state != NSControlStateValueOn;
}

- (void)undoChosen:(NSPopUpButton *)sender {
    NSString *undoId = sender.selectedItem.representedObject;
    if (![undoId isKindOfClass:[NSString class]] || _closed) return;
    [self.delegate tagReviewWindow:self undo:undoId];
}

- (void)releaseChosen:(NSPopUpButton *)sender {
    NSMenuItem *item = sender.selectedItem;
    NSString *releaseId = item.representedObject;
    if (![releaseId isKindOfClass:[NSString class]] || item.state == NSControlStateValueOn || _closed) return;
    const TagSource source = sender == _mbPopup ? TagSource::Mb : TagSource::Discogs;
    [self.delegate tagReviewWindow:self switchSource:source toRelease:releaseId];
}

#pragma mark Picking

- (IntakeTagRowItem *)rowItemAt:(NSInteger)row {
    if (row < 0 || row >= _outline.numberOfRows) return nil;
    id item = [_outline itemAtRow:row];
    return [item isKindOfClass:[IntakeTagRowItem class]] ? item : nil;
}

- (void)picksChanged:(NSIndexSet *)rows {
    if (rows) [self reloadRows:rows];
    else [self reloadAll];
    [self updateFooter];
    id<IntakeTagReviewWindowDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(tagReviewWindowPicksDidChange:)]) [d tagReviewWindowPicksDidChange:self];
}

- (BOOL)pickAtRow:(NSInteger)row column:(TagColumn)column {
    IntakeTagRowItem *item = [self rowItemAt:row];
    if (!item || ![self picksAllowed]) return NO;
    const TagPick *before = _model.pick(item->path, item->field);
    const TagPick old = before ? *before : TagPick();
    const bool had = before != nullptr;
    TagPickStatus status = TagPickStatus::NoCandidate;
    if (column == TagColumn::Current) {
        status = _model.pickCurrent(item->path, item->field);
    } else if (tagColumnSource(column) != TagSource::Unknown) {
        status = _model.pickCandidate(item->path, item->field, tagColumnSource(column));
    }
    if (status != TagPickStatus::Ok) return NO;
    _focus = column;
    const TagPick *after = _model.pick(item->path, item->field);
    const bool changed = had != (after != nullptr) ||
                         (after && (after->source != old.source || after->value != old.value || after->check != old.check));
    [self picksChanged:[NSIndexSet indexSetWithIndex:NSUInteger(row)]];
    return changed;
}

- (void)outlineClicked:(id)sender {
    const NSInteger row = _outline.clickedRow, col = _outline.clickedColumn;
    if (row < 0 || col < 0 || col >= NSInteger(_outline.tableColumns.count)) return;
    TagColumn column = TagColumn::Field;
    if (!columnFromId(_outline.tableColumns[NSUInteger(col)].identifier, column)) return;
    if (column == TagColumn::Field || column == TagColumn::NewValue) return;
    if (![self rowItemAt:row]) return;
    const TagColumn old = _focus;
    if (![self pickAtRow:row column:column] && old != column && tagColumnSource(column) != TagSource::Unknown) {
        // A cell with no candidate: the focus stays where it was.
        _focus = old;
    }
}

- (void)outlineDoubleClicked:(id)sender {
    const NSInteger row = _outline.clickedRow, col = _outline.clickedColumn;
    if (row < 0) return;
    id item = [_outline itemAtRow:row];
    if ([item isKindOfClass:[IntakeTagGroupItem class]]) {
        if ([_outline isItemExpanded:item]) [_outline collapseItem:item];
        else [_outline expandItem:item];
        return;
    }
    if (col < 0 || col >= NSInteger(_outline.tableColumns.count)) return;
    TagColumn column = TagColumn::Field;
    if (columnFromId(_outline.tableColumns[NSUInteger(col)].identifier, column) && column == TagColumn::NewValue) {
        [self beginTypingAtRow:row];
    }
}

- (TagColumn)focusColumn {
    return _focus;
}

- (BOOL)stepFocus:(int)direction {
    IntakeTagRowItem *item = [self rowItemAt:_outline.selectedRow];
    if (!item) return NO;
    const TagFieldRow *row = _model.release().row(item->path, item->field);
    if (!row) return YES;
    _focus = tagStepCell(*row, tagColumns(_model.release()), _focus, direction);
    [self reloadRows:[NSIndexSet indexSetWithIndex:NSUInteger(_outline.selectedRow)]];
    return YES;
}

- (BOOL)pickFocused {
    IntakeTagRowItem *item = [self rowItemAt:_outline.selectedRow];
    if (!item) return NO;
    [self pickAtRow:_outline.selectedRow column:_focus];
    return YES;
}

- (BOOL)typeSelected {
    if (![self rowItemAt:_outline.selectedRow]) return NO;
    [self beginTypingAtRow:_outline.selectedRow];
    return YES;
}

- (BOOL)toggleSelectedGroup {
    const NSInteger row = _outline.selectedRow;
    if (row < 0) return NO;
    id item = [_outline itemAtRow:row];
    if (![item isKindOfClass:[IntakeTagGroupItem class]]) return NO;
    if ([_outline isItemExpanded:item]) [_outline collapseItem:item];
    else [_outline expandItem:item];
    return YES;
}

#pragma mark Typing New value

- (NSInteger)columnIndex:(TagColumn)column {
    return [_outline columnWithIdentifier:columnId(column)];
}

- (BOOL)beginTypingAtRow:(NSInteger)row {
    IntakeTagRowItem *item = [self rowItemAt:row];
    if (!item || ![self picksAllowed] || _editing) return NO;
    const TagFieldRow *fieldRow = _model.release().row(item->path, item->field);
    if (!fieldRow || !fieldRow->writable) return NO;
    // Selected first: the selection change redraws the shown rows.
    [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:NSUInteger(row)] byExtendingSelection:NO];
    [_outline scrollRowToVisible:row];
    IntakeTagNewValueCell *cell = [_outline viewAtColumn:[self columnIndex:TagColumn::NewValue]
                                                     row:row
                                         makeIfNecessary:YES];
    if (![cell isKindOfClass:[IntakeTagNewValueCell class]]) return NO;
    const TagPick *pick = _model.pick(item->path, item->field);
    std::string start;
    if (pick) start = tagValueText(pick->value);
    else if (fieldRow->current.size() == 1) start = tagValueText(fieldRow->current[0].value);
    _editing = item;
    _editStart = NS(start);
    _editField = (IntakeTagEditField *)cell.textField;
    _editField.owner = self;
    _editField.editable = YES;
    _editField.selectable = YES;
    _editField.drawsBackground = YES;
    _editField.backgroundColor = [NSColor textBackgroundColor];
    _editField.textColor = [NSColor labelColor];
    _editField.stringValue = _editStart;
    _editField.placeholderString = @"(removes the field)";
    _editField.cell.scrollable = YES;  // a long value scrolls while typed
    _editField.lineBreakMode = NSLineBreakByClipping;
    // Becoming first responder selects the whole text. (selectText: here
    // would make it first responder again: the typing would end and start
    // over without the window.)
    if (![self.window makeFirstResponder:_editField]) {
        [self finishTyping:NO];
        return NO;
    }
    return YES;
}

// Escape in the field editor, or a close that doesn't ask: the typing is
// dropped and the table gets the keyboard back.
- (void)cancelTyping {
    NSTextField *field = _editField;
    if (!_editing) return;
    [field abortEditing];
    [self finishTyping:NO];
    if (!_closed) [self.window makeFirstResponder:_outline];
}

// Commits the typing (Apply, Preview, Close, ... clicked while typing: a
// button click leaves the field editor where it is).
- (void)commitTyping {
    if (_editing) [self.window makeFirstResponder:_outline];  // ends it: typingEnded
    if (_editing) [self finishTyping:YES];                    // the field kept the editor
}

// Ends the typing: keep picks the text, unless it is the text it started
// with (a pick there stays as it was, with its source); otherwise drops it.
- (void)finishTyping:(BOOL)keep {
    IntakeTagRowItem *item = _editing;
    IntakeTagEditField *field = _editField;
    if (!item) return;
    NSString *text = [field.stringValue copy] ?: @"";
    _editing = nil;
    _editField = nil;
    field.owner = nil;
    field.editable = NO;
    field.selectable = NO;
    field.drawsBackground = NO;
    field.placeholderString = nil;
    field.cell.scrollable = NO;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    BOOL changed = NO;
    if (keep && ![text isEqualToString:_editStart ?: @""] && [self picksAllowed]) {
        changed = _model.pickTyped(item->path, item->field, STD(text)) == TagPickStatus::Ok;
    }
    if (_reloadPending) {
        if (changed) [self picksChanged:nil];  // reloads everything
        else [self reloadAll];
        return;
    }
    const NSInteger row = [self rowForPath:item->path field:item->field];
    if (changed) [self picksChanged:row >= 0 ? [NSIndexSet indexSetWithIndex:NSUInteger(row)] : nil];
    else if (row >= 0) [self reloadRows:[NSIndexSet indexSetWithIndex:NSUInteger(row)]];
}

- (void)typingEnded:(IntakeTagEditField *)field movement:(NSInteger)movement {
    if (field != _editField || !_editing) return;
    [self finishTyping:YES];
    // Return or Tab: the keyboard goes back to the table, after the field
    // editor has finished leaving.
    if (movement == NSTextMovementReturn || movement == NSTextMovementTab || movement == NSTextMovementBacktab) {
        __weak IntakeTagReviewWindow *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            IntakeTagReviewWindow *strong = weakSelf;
            if (strong && !strong->_closed && !strong->_editing) [strong.window makeFirstResponder:strong->_outline];
        });
    }
}

- (void)typingCancelled:(IntakeTagEditField *)field {
    if (field == _editField) [self cancelTyping];
}

#pragma mark Column picks (right-click)

- (NSArray<NSMenuItem *> *)columnMenuItemsAtRow:(NSInteger)row column:(TagColumn)column {
    IntakeTagRowItem *item = [self rowItemAt:row];
    const TagSource source = tagColumnSource(column);
    if (!item || source == TagSource::Unknown || source == TagSource::Current || item->path.empty()) return @[];
    const TagColumnPlan plan = _model.planColumn(source, item->field);
    if (plan.paths.empty()) return @[];
    NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:NS(plan.title)
                                                      action:@selector(columnChosen:)
                                               keyEquivalent:@""];
    menuItem.target = self;
    IntakeTagColumnChoice *choice = [[IntakeTagColumnChoice alloc] init];
    choice->source = source;
    choice->field = item->field;
    menuItem.representedObject = choice;
    menuItem.enabled = [self picksAllowed];
    return @[ menuItem ];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    const NSInteger row = _outline.clickedRow, col = _outline.clickedColumn;
    if (row < 0 || col < 0 || col >= NSInteger(_outline.tableColumns.count)) return;
    TagColumn column = TagColumn::Field;
    if (!columnFromId(_outline.tableColumns[NSUInteger(col)].identifier, column)) return;
    for (NSMenuItem *item in [self columnMenuItemsAtRow:row column:column]) [menu addItem:item];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(columnChosen:)) return [self picksAllowed];
    return YES;
}

- (void)columnChosen:(NSMenuItem *)sender {
    IntakeTagColumnChoice *choice = sender.representedObject;
    if (![choice isKindOfClass:[IntakeTagColumnChoice class]] || ![self picksAllowed]) return;
    const TagColumnPlan plan = _model.planColumn(choice->source, choice->field);
    if (plan.paths.empty()) return;
    if (!plan.asksFirst) {
        if (_model.applyColumn(plan)) [self picksChanged:nil];
        return;
    }
    NSString *sourceTitle = NS(tagSourceTitle(plan.source));
    IntakeTagPrompt *prompt = [[IntakeTagPrompt alloc] init];
    prompt.message = [NSString stringWithFormat:@"%@?", NS(plan.title)];
    NSMutableArray *lines = [NSMutableArray array];
    for (const std::string &label : plan.leftOut) [lines addObject:NS(label)];
    prompt.info = lines.count
                      ? [NSString stringWithFormat:@"%@ matched only some tracks of this album. These tracks get no "
                                                   @"%@ value and keep theirs:",
                                                   sourceTitle, sourceTitle]
                      : [NSString stringWithFormat:@"%@ matched only part of this album; check the picks after.",
                                                   sourceTitle];
    prompt.lines = lines;
    prompt.buttons = @[ [NSString stringWithFormat:@"Use %@", sourceTitle], @"Cancel" ];
    const TagSource source = choice->source;
    const std::string field = choice->field;
    __weak IntakeTagReviewWindow *weakSelf = self;
    [self runPrompt:prompt done:^(NSInteger chosen) {
        IntakeTagReviewWindow *strong = weakSelf;
        if (chosen != 0 || !strong || strong->_closed || ![strong picksAllowed]) return;
        // Planned again: a reply may have come while the prompt was open.
        if (strong->_model.applyColumn(strong->_model.planColumn(source, field))) [strong picksChanged:nil];
    }];
}

#pragma mark NSOutlineViewDataSource

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    if (!item) return NSInteger(_items.count);
    return NSInteger([self childrenOf:item].count);
}

- (NSArray *)childrenOf:(id)item {
    if ([item isKindOfClass:[IntakeTagGroupItem class]]) return ((IntakeTagGroupItem *)item).children;
    if ([item isKindOfClass:[IntakeTagRowItem class]]) return ((IntakeTagRowItem *)item).children;
    return nil;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    if (!item) return _items[NSUInteger(index)];
    return [self childrenOf:item][NSUInteger(index)];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    return [self childrenOf:item].count > 0;
}

#pragma mark NSOutlineViewDelegate

- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item {
    return [item isKindOfClass:[IntakeTagGroupItem class]];
}

- (CGFloat)outlineView:(NSOutlineView *)outlineView heightOfRowByItem:(id)item {
    return [item isKindOfClass:[IntakeTagGroupItem class]] ? kGroupRowHeight : kRowHeight;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldEditTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    return NO;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    if (_reloading) return;
    id item = notification.userInfo[@"NSObject"];
    NSString *key = [self keyForItem:item];
    if (key) [_expanded addObject:key];
    if ([item isKindOfClass:[IntakeTagGroupItem class]]) [self expandRowsOf:item];
}

// A group's collapse also reports each expanded row in it, first: those
// stay noted, for when the group is expanded again.
- (void)outlineViewItemWillCollapse:(NSNotification *)notification {
    if ([notification.userInfo[@"NSObject"] isKindOfClass:[IntakeTagGroupItem class]]) _groupCollapsing = YES;
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    id item = notification.userInfo[@"NSObject"];
    const BOOL group = [item isKindOfClass:[IntakeTagGroupItem class]];
    const BOOL withGroup = !group && _groupCollapsing;
    if (group) _groupCollapsing = NO;
    if (_reloading || withGroup) return;
    NSString *key = [self keyForItem:item];
    if (key) [_expanded removeObject:key];
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    if (_reloading) return;
    // The focus ring follows the selected row: redraw every shown row's
    // candidate cells (cheap: only the visible rows have views).
    NSRange visible = [_outline rowsInRect:_outline.visibleRect];
    [self reloadRows:[NSIndexSet indexSetWithIndexesInRange:visible]];
}

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    if ([item isKindOfClass:[IntakeTagGroupItem class]]) {
        if (tableColumn) return nil;  // a group row is one view, full width
        return [self groupCell:item];
    }
    TagColumn column = TagColumn::Field;
    if (!tableColumn || !columnFromId(tableColumn.identifier, column)) return nil;
    if ([item isKindOfClass:[IntakeTagValueItem class]]) return [self valueCell:item column:column];
    IntakeTagRowItem *rowItem = item;
    const TagRelease &r = _model.release();
    const TagFieldRow *row = r.row(rowItem->path, rowItem->field);
    if (!row) return nil;
    const bool writable = row->writable;
    const NSInteger rowIndex = [outlineView rowForItem:item];
    switch (column) {
        case TagColumn::Field: {
            IntakeTagTextCell *cell = [self textCell:@"cell.field"];
            cell.textField.stringValue = NS(rowItem->label);
            cell.textField.textColor = writable ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
            cell.textField.font = [NSFont systemFontOfSize:12];
            NSString *tip = rowItem->label == row->field ? NS(row->field) : NS(row->field + "  " + rowItem->label);
            if (!row->alias.empty() && row->alias != row->field) {
                tip = [tip stringByAppendingFormat:@"\nIn this file: %@", NS(row->alias)];
            }
            cell.toolTip = tip;
            return cell;
        }
        case TagColumn::Current: {
            IntakeTagCandidateCell *cell = [self candidateCell];
            const TagCurrentCell c = tagCurrentCell(*row);
            cell.textField.stringValue = NS(c.text);
            cell.textField.textColor = !writable ? [NSColor tertiaryLabelColor]
                                       : c.mixed ? [NSColor secondaryLabelColor]
                                                 : [NSColor labelColor];
            cell.hintField.hidden = YES;
            cell.agreeField.hidden = YES;
            cell.toolTip = c.mixed ? NS(c.tooltip) : (c.text.empty() ? @"(empty)" : NS(c.text));
            cell.picked = NO;
            cell.focused = rowIndex == outlineView.selectedRow && _focus == TagColumn::Current;
            NSString *label = [NSString
                stringWithFormat:@"%@: %@", NS(tagColumns(r).currentTitle), c.text.empty() ? @"empty" : NS(c.text)];
            cell.accessibilityLabel = label;
            cell.textField.accessibilityLabel = label;
            return cell;
        }
        case TagColumn::Mb:
        case TagColumn::Discogs:
        case TagColumn::Canonical: {
            IntakeTagCandidateCell *cell = [self candidateCell];
            const TagSource source = tagColumnSource(column);
            const TagCandidateCell c = tagCandidateCell(*row, source);
            const TagPick *pick = _model.pick(row->path, row->field);
            const TagCandidate *candidate = row->candidate(source);
            const bool picked = c.present && pick && pick->source == source && candidate && pick->value == candidate->value;
            cell.textField.stringValue = NS(c.text);
            cell.textField.textColor = c.pickable ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
            cell.hintField.stringValue = NS(c.hintWord);
            cell.hintField.textColor = c.pickable ? hintColour(c.colour) : [NSColor tertiaryLabelColor];
            cell.hintField.hidden = c.hintWord.empty();
            size_t others = 0;
            if (candidate) {
                for (TagSource a : candidate->agree) {
                    if (a != source && a != TagSource::Unknown) others++;
                }
            }
            cell.agreeField.stringValue = others ? [NSString stringWithFormat:@"+%zu", others] : @"";
            cell.agreeField.hidden = others == 0;
            // The value first: the cell may cut it off.
            NSString *tip = c.tooltip.empty() ? NS(c.text) : [NSString stringWithFormat:@"%@\n%@", NS(c.text), NS(c.tooltip)];
            if (c.present && !c.pickable) tip = [tip stringByAppendingString:@"\nThis file takes no tag writes"];
            cell.toolTip = c.present ? tip : nil;
            cell.picked = picked;
            cell.focused = c.present && rowIndex == outlineView.selectedRow && _focus == column;
            NSString *label = NS(c.accessibilityLabel);
            if (picked) label = [label stringByAppendingString:@", picked"];
            cell.accessibilityLabel = c.present ? label : nil;
            cell.textField.accessibilityLabel = c.present ? label : nil;
            return cell;
        }
        case TagColumn::NewValue: {
            IntakeTagNewValueCell *cell = [outlineView makeViewWithIdentifier:@"cell.new" owner:self];
            if (!cell) {
                cell = [[IntakeTagNewValueCell alloc] initWithFrame:NSMakeRect(0, 0, 100, kRowHeight)];
                cell.identifier = @"cell.new";
            }
            if (_editing && _editField == cell.textField) return cell;  // being typed in
            const TagPick *pick = _model.pick(row->path, row->field);
            const TagNewValueCell c = tagNewValueCell(pick);
            cell.textField.stringValue = NS(c.text);
            cell.textField.textColor = !writable          ? [NSColor tertiaryLabelColor]
                                       : (pick && pick->applied) ? [NSColor secondaryLabelColor]
                                                                 : [NSColor labelColor];
            NSString *symbol = c.check ? @"questionmark.circle.fill" : c.warning ? @"exclamationmark.triangle.fill" : nil;
            NSImage *image = symbol ? [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] : nil;
            cell.markView.image = image;
            cell.markView.contentTintColor = c.check ? [NSColor systemYellowColor] : [NSColor systemOrangeColor];
            cell.markView.hidden = image == nil;
            NSString *tip = NS(c.tooltip);
            if (pick && pick->applied) {
                NSString *state = r.filesFrom == TagFilesFrom::Library ? @"Written" : @"Stored with the album";
                tip = tip.length ? [tip stringByAppendingFormat:@"\n%@", state] : state;
            }
            if (pick) {
                NSString *from = pick->source == TagSource::User
                                     ? @"Typed"
                                     : [NSString stringWithFormat:@"From %@", NS(tagSourceTitle(pick->source))];
                from = [NSString stringWithFormat:@"%@\n%@", NS(c.text), from];  // the value first: it may be cut off
                tip = tip.length ? [from stringByAppendingFormat:@"\n%@", tip] : from;
            }
            cell.toolTip = tip.length ? tip : nil;
            cell.textField.accessibilityLabel =
                pick ? [NSString stringWithFormat:@"New value: %@%@", NS(c.text), c.warning ? @", warning" : @""]
                     : @"New value: none";
            return cell;
        }
    }
    return nil;
}

// A mixed field's value: the files under Field, the value under Current.
- (NSView *)valueCell:(IntakeTagValueItem *)item column:(TagColumn)column {
    const TagCurrentLine &line = item->line;
    if (column == TagColumn::Field) {
        IntakeTagTextCell *cell = [self textCell:@"cell.field"];
        cell.textField.stringValue = NS(line.files);
        cell.textField.textColor = [NSColor secondaryLabelColor];
        cell.textField.font = [NSFont systemFontOfSize:11];
        cell.toolTip = NS(line.tooltip);
        return cell;
    }
    if (column != TagColumn::Current) return nil;
    IntakeTagCandidateCell *cell = [self candidateCell];
    cell.textField.stringValue = NS(line.text);
    cell.textField.textColor = [NSColor secondaryLabelColor];
    cell.hintField.hidden = YES;
    cell.agreeField.hidden = YES;
    cell.toolTip = NS(line.text);
    cell.picked = NO;
    cell.focused = NO;
    NSString *label = [NSString stringWithFormat:@"%@: %@", NS(line.files), NS(line.text)];
    cell.accessibilityLabel = label;
    cell.textField.accessibilityLabel = label;
    return cell;
}

- (IntakeTagTextCell *)textCell:(NSString *)identifier {
    IntakeTagTextCell *cell = [_outline makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [[IntakeTagTextCell alloc] initWithFrame:NSMakeRect(0, 0, 100, kRowHeight)];
        cell.identifier = identifier;
    }
    return cell;
}

- (IntakeTagCandidateCell *)candidateCell {
    IntakeTagCandidateCell *cell = [_outline makeViewWithIdentifier:@"cell.candidate" owner:self];
    if (!cell) {
        cell = [[IntakeTagCandidateCell alloc] initWithFrame:NSMakeRect(0, 0, 100, kRowHeight)];
        cell.identifier = @"cell.candidate";
    }
    cell.hintField.hidden = NO;
    cell.agreeField.hidden = NO;
    return cell;
}

- (IntakeTagGroupCell *)groupCell:(IntakeTagGroupItem *)item {
    IntakeTagGroupCell *cell = [_outline makeViewWithIdentifier:@"cell.group" owner:self];
    if (!cell) {
        cell = [[IntakeTagGroupCell alloc] initWithFrame:NSMakeRect(0, 0, 400, kGroupRowHeight)];
        cell.identifier = @"cell.group";
    }
    if (item.index >= _groups.size()) return cell;
    const TagGroup &g = _groups[item.index];
    cell.textField.stringValue = NS(g.title);
    std::string note;
    bool greyed = false;
    if (g.kind == TagGroupKind::Track) {
        if (const TagTrack *t = _model.release().trackAt(g.trackPath)) {
            note = tagTrackNote(*t);
            greyed = !t->writable;
        }
        cell.toolTip = NS(g.trackPath);
    } else if (g.kind == TagGroupKind::Ids) {
        note = "filled only where a file has none, unless typed";
        cell.toolTip = nil;
    } else {
        cell.toolTip = nil;
    }
    cell.textField.textColor = greyed ? [NSColor tertiaryLabelColor] : [NSColor labelColor];
    cell.noteField.stringValue = NS(note);
    cell.noteField.toolTip = note.empty() ? nil : NS(note);
    cell.noteField.hidden = note.empty();
    return cell;
}

#pragma mark Inspection

- (NSOutlineView *)outlineView {
    return _outline;
}
- (NSButton *)applyButton {
    return _applyButton;
}
- (NSButton *)previewButton {
    return _previewButton;
}
- (NSButton *)allBetterButton {
    return _allBetterButton;
}
- (NSButton *)clearButton {
    return _clearButton;
}
- (NSButton *)closeButton {
    return _closeButton;
}
- (NSButton *)finishButton {
    return _finishButton;
}
- (NSButton *)readAgainButton {
    return _readAgainButton;
}
- (NSButton *)stopButton {
    return _stopButton;
}
- (NSButton *)rememberBox {
    return _rememberBox;
}
- (NSButton *)noticeButton {
    return _noticeButton;
}
- (NSButton *)detailToggle {
    return _detailToggle;
}
- (NSPopUpButton *)undoPopup {
    return _undoPopup;
}
- (NSPopUpButton *)mbPopup {
    return _mbPopup;
}
- (NSPopUpButton *)discogsPopup {
    return _discogsPopup;
}

- (NSArray<NSString *> *)headerLines {
    NSMutableArray *out = [NSMutableArray array];
    for (NSView *v in _header.arrangedSubviews) {
        if (v.hidden) continue;
        if ([v isKindOfClass:[NSTextField class]]) {
            [out addObject:((NSTextField *)v).stringValue];
        } else if ([v isKindOfClass:[NSStackView class]]) {
            for (NSView *sub in ((NSStackView *)v).arrangedSubviews) {
                if (!sub.hidden && [sub isKindOfClass:[NSTextField class]]) [out addObject:((NSTextField *)sub).stringValue];
            }
        }
    }
    return out;
}

- (NSString *)footerLine {
    return _countLabel.stringValue;
}

- (NSString *)rememberNamesLine {
    return _rememberNames.hidden ? @"" : _rememberNames.stringValue;
}

- (NSString *)progressLine {
    return _progressRow.hidden ? nil : _progressLabel.stringValue;
}

- (NSString *)progressNoteLine {
    return _progressNoteLabel.hidden ? nil : _progressNoteLabel.stringValue;
}

- (NSString *)noticeLine {
    return _noticeBox.hidden ? nil : _noticeLabel.stringValue;
}

- (NSString *)noticeLinesText {
    return _noticeBox.hidden || _noticeLinesScroll.hidden ? nil : _noticeLinesText.string;
}

- (NSString *)noticeDetailText {
    return _noticeBox.hidden || _detailScroll.hidden ? nil : _detailText.string;
}

- (NSTableColumn *)tableColumnFor:(TagColumn)column {
    return _columns[columnId(column)];
}

@end
