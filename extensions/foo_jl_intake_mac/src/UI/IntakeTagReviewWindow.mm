//
//  IntakeTagReviewWindow.mm
//  foo_jl_intake
//

#import "IntakeTagReviewWindow.h"

#include "Bridge.h"
#include "intake/IntakeTagWindowLayout.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <utility>
#include <vector>

using namespace intake;

namespace {

using Layout = TagWindowLayout;

// The session's window frame (size and position, no setting).
NSRect g_sessionFrame = NSZeroRect;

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
    for (const TagColumnSpec &spec : tagColumnSpecs()) {
        if ([ident isEqualToString:columnId(spec.column)]) {
            out = spec.column;
            return true;
        }
    }
    return false;
}

NSColor *colourOf(jl::Role role) {
    return jl::colour(jl::Paint{role}, nil);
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

NSStackView *makeRow(NSArray<NSView *> *views, CGFloat spacing = Layout::kControlSpacing) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = spacing;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    return row;
}

// A read-only, selectable text in a scroll view, Layout::kListHeight
// tall (its height constraint returned): the notice's listed rows and the CLI's msg.
NSScrollView *makeTextList(NSTextView *__strong *outText, NSLayoutConstraint *__strong *outHeight) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, Layout::kListHeight)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, Layout::kListHeight)];
    text.editable = NO;
    text.selectable = YES;
    text.richText = NO;
    text.font = [NSFont systemFontOfSize:Layout::kLineFont];
    text.textColor = [NSColor labelColor];
    text.drawsBackground = NO;
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.autoresizingMask = NSViewWidthSizable;
    text.textContainer.widthTracksTextView = YES;
    text.textContainerInset = NSMakeSize(2, 3);
    scroll.documentView = text;
    scroll.drawsBackground = NO;
    NSLayoutConstraint *height = [scroll.heightAnchor constraintEqualToConstant:Layout::kListHeight];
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

// A row of the table; the outline knows its rows by these.
@interface IntakeTagItem : NSObject {
@public
    TagTableRowPtr row;
}
@property (nonatomic, readonly) BOOL isGroup;
@property (nonatomic, copy) NSArray<IntakeTagItem *> *children;
@end
@implementation IntakeTagItem
- (BOOL)isGroup {
    return row->kind == TagTableRow::Kind::Group;
}
@end

// What the right-click menu's item picks.
@interface IntakeTagColumnItem : NSObject {
@public
    TagSource source;
    std::string field;
}
@end
@implementation IntakeTagColumnItem
@end

#pragma mark - Cells

@interface IntakeTagTextCell : NSTableCellView
@end
@implementation IntakeTagTextCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *field = makeLabel(Layout::kTextFont, NSFontWeightRegular, [NSColor labelColor]);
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
        NSTextField *value = makeLabel(Layout::kTextFont, NSFontWeightRegular, [NSColor labelColor]);
        _hintField = makeLabel(Layout::kHintFont, NSFontWeightMedium, [NSColor secondaryLabelColor]);
        _agreeField = makeLabel(Layout::kHintFont, NSFontWeightRegular, [NSColor tertiaryLabelColor]);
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
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:Layout::kPickedCorner
                                                        yRadius:Layout::kPickedCorner];
    if (_picked) {
        [[[NSColor controlAccentColor] colorWithAlphaComponent:Layout::kPickedAlpha] setFill];
        [path fill];
    }
    if (_focused) {
        [[NSColor keyboardFocusIndicatorColor] setStroke];
        path.lineWidth = Layout::kFocusLine;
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
        _markView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, Layout::kMarkSize, Layout::kMarkSize)];
        _markView.translatesAutoresizingMaskIntoConstraints = NO;
        _markView.imageScaling = NSImageScaleProportionallyDown;
        IntakeTagEditField *field = [[IntakeTagEditField alloc] initWithFrame:NSMakeRect(0, 0, 80, 18)];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.font = [NSFont systemFontOfSize:Layout::kTextFont];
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
            [_markView.widthAnchor constraintEqualToConstant:Layout::kMarkSize],
            [_markView.heightAnchor constraintEqualToConstant:Layout::kMarkSize],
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
        NSTextField *title = makeLabel(Layout::kTextFont, NSFontWeightSemibold, [NSColor labelColor]);
        [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        _noteField = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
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
- (BOOL)takeKey:(NSEvent *)event;
- (void)closePressed;
@end

// Escape (outside the field editor) closes, with the prompt.
@interface IntakeTagNSWindow : NSWindow
@property (nonatomic, weak) IntakeTagReviewWindow *owner;
@end
@implementation IntakeTagNSWindow
- (void)cancelOperation:(id)sender {
    [self.owner closePressed];
}
@end

// The keys go to the window first (TagWindow::key).
@interface IntakeTagOutlineView : NSOutlineView
@property (nonatomic, weak) IntakeTagReviewWindow *owner;
@end
@implementation IntakeTagOutlineView
- (void)keyDown:(NSEvent *)event {
    if (![self.owner takeKey:event]) [super keyDown:event];
}
@end

@implementation IntakeTagReviewWindow {
    std::weak_ptr<TagWindow> _model;
    NSArray<IntakeTagItem *> *_items;
    BOOL _reloading;
    BOOL _groupCollapsing;

    // typing New value
    IntakeTagItem *_editing;
    IntakeTagEditField *_editField;
    std::string _editShown;  // its text before the user typed

    BOOL _tornDown;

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

    // notice
    NSStackView *_noticeBox;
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

- (instancetype)initWithModel:(const std::shared_ptr<TagWindow> &)model {
    IntakeTagNSWindow *window =
        [[IntakeTagNSWindow alloc] initWithContentRect:NSMakeRect(0, 0, Layout::kWidth, Layout::kHeight)
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    window.releasedWhenClosed = NO;  // ARC owns it through the controller
    window.contentMinSize = NSMakeSize(Layout::kMinWidth, Layout::kMinHeight);
    window.hidesOnDeactivate = NO;
    self = [super initWithWindow:window];
    if (self) {
        _model = model;
        window.owner = self;
        window.delegate = self;
        _columns = [NSMutableDictionary dictionary];
        _items = @[];
        [self buildViews];
        if (!NSIsEmptyRect(g_sessionFrame)) [window setFrame:g_sessionFrame display:NO];
        else [window center];
    }
    return self;
}

#pragma mark Building

- (void)buildViews {
    NSView *content = self.window.contentView;

    // Header.
    _titleLabel = makeLabel(Layout::kTitleFont, NSFontWeightSemibold, [NSColor labelColor]);
    _statusLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    _statusChangeLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _mbLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor labelColor]);
    _mbPopup = [self releasePopup];
    _mbRow = makeRow(@[ _mbLabel, _mbPopup ]);
    _discogsLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor labelColor]);
    _discogsPopup = [self releasePopup];
    _discogsRow = makeRow(@[ _discogsLabel, _discogsPopup ]);
    _issuesStack = [NSStackView stackViewWithViews:@[]];
    _issuesStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _issuesStack.alignment = NSLayoutAttributeLeading;
    _issuesStack.spacing = Layout::kIssueSpacing;
    _issuesStack.translatesAutoresizingMaskIntoConstraints = NO;
    _recoveryLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _finishButton = makeButton(@"", self, @selector(finishClicked:));
    _finishButton.controlSize = NSControlSizeSmall;
    _recoveryRow = makeRow(@[ _recoveryLabel, _finishButton ]);
    _writeLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor systemOrangeColor]);
    _readAgainButton = makeButton(@"", self, @selector(readAgainClicked:));
    _readAgainButton.controlSize = NSControlSizeSmall;
    _writeRow = makeRow(@[ _writeLabel, _readAgainButton ]);
    _headerNoteLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    _progressLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor labelColor]);
    _progressLabel.font = [NSFont monospacedDigitSystemFontOfSize:Layout::kLineFont weight:NSFontWeightRegular];
    _stopButton = makeButton(jl::ns(kTagStopTitle), self, @selector(stopClicked:));
    _stopButton.controlSize = NSControlSizeSmall;
    _progressRow = makeRow(@[ _progressLabel, _stopButton ]);
    _progressNoteLabel = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);

    _header = [NSStackView stackViewWithViews:@[
        _titleLabel, _statusLabel, _statusChangeLabel, _mbRow, _discogsRow, _issuesStack, _recoveryRow, _writeRow,
        _headerNoteLabel, _progressRow, _progressNoteLabel
    ]];
    _header.orientation = NSUserInterfaceLayoutOrientationVertical;
    _header.alignment = NSLayoutAttributeLeading;
    _header.spacing = Layout::kHeaderSpacing;
    _header.detachesHiddenViews = YES;
    _header.translatesAutoresizingMaskIntoConstraints = NO;
    [_header setCustomSpacing:Layout::kTitleBelow afterView:_titleLabel];

    // Table.
    _outline = [[IntakeTagOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 400)];
    _outline.owner = self;
    _outline.style = NSTableViewStyleFullWidth;
    _outline.rowHeight = Layout::kRowHeight;
    _outline.indentationPerLevel = Layout::kIndentation;
    _outline.floatsGroupRows = NO;
    _outline.allowsMultipleSelection = NO;
    _outline.allowsEmptySelection = YES;
    _outline.allowsColumnReordering = NO;
    _outline.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _outline.autoresizesOutlineColumn = NO;
    _outline.intercellSpacing = NSMakeSize(Layout::kCellSpacingX, Layout::kCellSpacingY);
    _outline.usesAlternatingRowBackgroundColors = NO;
    for (const TagColumnSpec &spec : tagColumnSpecs()) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:columnId(spec.column)];
        col.title = jl::ns(spec.title);
        col.width = spec.width;
        col.minWidth = spec.minWidth;
        col.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
        col.editable = NO;
        if (*spec.tip) col.headerToolTip = jl::ns(spec.tip);
        [_outline addTableColumn:col];
        _columns[columnId(spec.column)] = col;
    }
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
    [_scroll.heightAnchor constraintGreaterThanOrEqualToConstant:Layout::kTableMinHeight].active = YES;

    // Notice.
    _noticeLabel = [IntakeTagWrapLabel wrappingLabelWithString:@""];
    _noticeLabel.font = [NSFont systemFontOfSize:Layout::kTextFont];
    _noticeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _noticeLabel.selectable = YES;
    _noticeLinesScroll = makeTextList(&_noticeLinesText, &_noticeLinesHeight);
    _detailToggle = [NSButton buttonWithTitle:@"Details" target:self action:@selector(detailToggled:)];
    _detailToggle.bezelStyle = NSBezelStyleDisclosure;
    [_detailToggle setButtonType:NSButtonTypePushOnPushOff];
    _detailToggle.title = @"";
    _detailToggle.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *detailTitle = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detailTitle.stringValue = jl::ns(kTagDetailsTitle);
    NSStackView *detailRow = makeRow(@[ _detailToggle, detailTitle ], Layout::kDetailSpacing);
    _detailScroll = makeTextList(&_detailText, nullptr);
    _detailText.font = [NSFont monospacedSystemFontOfSize:Layout::kDetailFont weight:NSFontWeightRegular];
    _noticeButton = makeButton(@"", self, @selector(noticeButtonClicked:));
    _noticeBox = [NSStackView stackViewWithViews:@[ _noticeLabel, _noticeLinesScroll, detailRow, _detailScroll, _noticeButton ]];
    _noticeBox.orientation = NSUserInterfaceLayoutOrientationVertical;
    _noticeBox.alignment = NSLayoutAttributeLeading;
    _noticeBox.spacing = Layout::kNoticeSpacing;
    _noticeBox.detachesHiddenViews = YES;
    _noticeBox.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *v in @[ _noticeLabel, _noticeLinesScroll, _detailScroll ]) {
        [v.widthAnchor constraintEqualToAnchor:_noticeBox.widthAnchor].active = YES;
    }

    // Footer.
    _rememberBox = [NSButton checkboxWithTitle:jl::ns(kTagRememberTitle)
                                      target:self
                                      action:@selector(rememberClicked:)];
    _rememberBox.translatesAutoresizingMaskIntoConstraints = NO;
    _rememberNames = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    NSStackView *rememberRow = makeRow(@[ _rememberBox, _rememberNames ]);
    _countLabel = makeLabel(Layout::kTextFont, NSFontWeightRegular, [NSColor labelColor]);
    _clearButton = makeButton(@"", self, @selector(clearClicked:));
    _undoPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    _undoPopup.translatesAutoresizingMaskIntoConstraints = NO;
    _undoPopup.target = self;
    _undoPopup.action = @selector(undoChosen:);
    _allBetterButton = makeButton(@"", self, @selector(allBetterClicked:));
    _previewButton = makeButton(@"", self, @selector(previewClicked:));
    _closeButton = makeButton(jl::ns(kTagCloseTitle), self, @selector(closeClicked:));
    _applyButton = makeButton(@"", self, @selector(applyClicked:));
    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *buttonRow = makeRow(@[
        _countLabel, spacer, _clearButton, _undoPopup, _allBetterButton, _previewButton, _closeButton, _applyButton
    ]);
    buttonRow.detachesHiddenViews = YES;

    NSStackView *main = [NSStackView stackViewWithViews:@[ _header, _scroll, _noticeBox, rememberRow, buttonRow ]];
    main.orientation = NSUserInterfaceLayoutOrientationVertical;
    main.alignment = NSLayoutAttributeLeading;
    main.spacing = Layout::kBlockSpacing;
    main.detachesHiddenViews = YES;
    main.translatesAutoresizingMaskIntoConstraints = NO;
    [main setCustomSpacing:Layout::kButtonsAbove afterView:rememberRow];
    [content addSubview:main];
    [NSLayoutConstraint activateConstraints:@[
        [main.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:Layout::kMargin],
        [main.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-Layout::kMargin],
        [main.topAnchor constraintEqualToAnchor:content.topAnchor constant:Layout::kMarginTop],
        [main.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-Layout::kMargin],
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
    popup.font = [NSFont systemFontOfSize:Layout::kLineFont];
    popup.target = self;
    popup.action = @selector(releaseChosen:);
    [popup setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return popup;
}

#pragma mark The table

- (NSString *)keyOf:(IntakeTagItem *)item {
    return jl::ns(item->row->key);
}

- (IntakeTagItem *)itemFor:(const TagTableRowPtr &)row {
    IntakeTagItem *item = [[IntakeTagItem alloc] init];
    item->row = row;
    NSMutableArray *children = [NSMutableArray arrayWithCapacity:row->children.size()];
    for (const TagTableRowPtr &child : row->children) [children addObject:[self itemFor:child]];
    item.children = children;
    return item;
}

// The mixed rows of a shown group that were left expanded.
- (void)expandRowsOf:(IntakeTagItem *)group model:(const TagWindow &)model {
    for (IntakeTagItem *row in group.children) {
        if (row.children.count && model.expanded(row->row->key)) [_outline expandItem:row];
    }
}

- (void)showTable {
    const auto model = _model.lock();
    if (!model || _tornDown) return;
    IntakeTagItem *selected = _outline.selectedRow >= 0 ? [_outline itemAtRow:_outline.selectedRow] : nil;
    NSMutableArray<IntakeTagItem *> *items = [NSMutableArray array];
    for (const TagTableRowPtr &row : model->rows()) [items addObject:[self itemFor:row]];
    _items = items;

    const std::vector<TagColumn> shown = model->columns();
    for (const TagColumnSpec &spec : tagColumnSpecs()) {
        NSTableColumn *col = _columns[columnId(spec.column)];
        col.title = jl::ns(model->columnTitle(spec.column));
        col.hidden = std::find(shown.begin(), shown.end(), spec.column) == shown.end();
    }
    // Hiding and showing columns in a table that resizes them uniformly
    // leaves the others at odd widths.
    const std::vector<double> widths = model->fitColumns(NSWidth(_scroll.contentView.bounds));
    for (size_t i = 0; i < widths.size(); i++) _columns[columnId(shown[i])].width = widths[i];

    _reloading = YES;
    [_outline reloadData];
    for (IntakeTagItem *item in _items) {
        if (model->expanded(item->row->key)) {
            [_outline expandItem:item];
            [self expandRowsOf:item model:*model];
        } else {
            [_outline collapseItem:item];
        }
    }
    _reloading = NO;
    if (!selected) return;
    const NSInteger row = [self rowForKey:selected->row->key];
    if (row >= 0) [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:NSUInteger(row)] byExtendingSelection:NO];
    else [_outline deselectAll:nil];
}

- (NSInteger)rowForKey:(const std::string &)key {
    for (NSInteger row = 0; row < _outline.numberOfRows; row++) {
        IntakeTagItem *item = [_outline itemAtRow:row];
        if (item->row->key == key) return row;
    }
    return -1;
}

- (void)showRowWithKey:(const std::string &)key {
    const NSInteger row = [self rowForKey:key];
    if (row >= 0) [self reloadRows:[NSIndexSet indexSetWithIndex:NSUInteger(row)]];
}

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

#pragma mark Header, controls, footer

- (void)setLabel:(NSTextField *)label text:(const std::string &)text {
    NSString *s = jl::ns(text);
    label.stringValue = s;
    label.toolTip = s.length ? s : nil;
    label.hidden = s.length == 0;
}

- (void)showHeader {
    const auto model = _model.lock();
    if (!model) return;
    const TagHeader h = model->header();
    self.window.title = jl::ns(h.windowTitle);
    [self setLabel:_titleLabel text:h.title];
    [self setLabel:_statusLabel text:h.status];
    [self setLabel:_statusChangeLabel text:h.statusChange];
    [self showSource:h.mb row:_mbRow label:_mbLabel popup:_mbPopup];
    [self showSource:h.discogs row:_discogsRow label:_discogsLabel popup:_discogsPopup];

    for (NSView *v in [_issuesStack.arrangedSubviews copy]) {
        [_issuesStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    for (const std::string &line : h.issues) {
        NSTextField *label = makeLabel(Layout::kLineFont, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        [self setLabel:label text:line];
        [_issuesStack addArrangedSubview:label];
        [label.widthAnchor constraintLessThanOrEqualToAnchor:_issuesStack.widthAnchor].active = YES;
    }
    _issuesStack.hidden = _issuesStack.arrangedSubviews.count == 0;

    [self setLabel:_recoveryLabel text:h.recovery];
    _recoveryRow.hidden = h.recovery.empty();
    [self setLabel:_writeLabel text:h.write];
    _writeRow.hidden = h.write.empty();
    [self setLabel:_headerNoteLabel text:h.note];
}

- (void)showSource:(const TagSourceLine &)source row:(NSStackView *)row label:(NSTextField *)label popup:(NSPopUpButton *)popup {
    [self setLabel:label text:source.text];
    row.hidden = source.text.empty();
    [popup removeAllItems];
    [popup addItemWithTitle:jl::ns(kTagOtherReleaseTitle)];  // a pull-down's title item
    for (const TagSourceLine::Release &r : source.releases) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:jl::ns(r.title) action:nil keyEquivalent:@""];
        item.representedObject = jl::ns(r.id);
        if (r.current) item.state = NSControlStateValueOn;
        [popup.menu addItem:item];
    }
    popup.hidden = !source.hasMenu;
}

- (void)setControl:(NSControl *)control to:(const TagButton &)state {
    control.enabled = state.enabled;
    control.toolTip = state.tip.empty() ? nil : jl::ns(state.tip);
}

- (void)setButton:(NSButton *)button to:(const TagButton &)state {
    button.title = jl::ns(state.title);
    [self setControl:button to:state];
}

- (void)showControls {
    const auto model = _model.lock();
    if (!model) return;
    const TagControlStates c = model->controls();
    [self setButton:_applyButton to:c.apply];
    [self setButton:_previewButton to:c.preview];
    [self setButton:_allBetterButton to:c.allBetter];
    [self setButton:_clearButton to:c.clear];
    _clearButton.hidden = !c.clear.shown;
    [self setButton:_finishButton to:c.finish];
    [self setButton:_readAgainButton to:c.readAgain];
    [_undoPopup removeAllItems];
    [_undoPopup addItemWithTitle:jl::ns(c.undo.title)];
    for (const TagUndoRecord &u : c.undoRecords) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:jl::ns(tagUndoLabel(u)) action:nil keyEquivalent:@""];
        item.representedObject = jl::ns(u.undoId);
        [_undoPopup.menu addItem:item];
    }
    _undoPopup.hidden = !c.undo.shown;
    [self setControl:_undoPopup to:c.undo];
    [self setControl:_mbPopup to:c.switchRelease];
    [self setControl:_discogsPopup to:c.switchRelease];
}

- (void)showFooter {
    const auto model = _model.lock();
    if (!model) return;
    const TagFooter f = model->footer();
    _countLabel.stringValue = jl::ns(f.counts);
    [self setLabel:_rememberNames text:f.rememberNames];
    _rememberBox.enabled = f.rememberEnabled;
    _rememberBox.state = f.remember ? NSControlStateValueOn : NSControlStateValueOff;
}

#pragma mark Progress, notice, prompts

- (void)showProgress {
    const auto model = _model.lock();
    if (!model) return;
    const TagProgress p = model->progress();
    _progressLabel.stringValue = jl::ns(p.text);
    _stopButton.hidden = !p.stoppable;
    _progressRow.hidden = !p.shown;
    [self setLabel:_progressNoteLabel text:p.note];
}

- (void)showNotice {
    const auto model = _model.lock();
    if (!model) return;
    const std::optional<TagNotice> &n = model->notice();
    _noticeBox.hidden = !n;
    if (!n) return;
    _noticeLabel.stringValue = jl::ns(n->text);
    _noticeLabel.textColor = colourOf(n->error ? jl::Role::Red : jl::Role::Text);
    _noticeLabel.hidden = n->text.empty();
    _noticeLinesText.string = [jl::ns(n->lines) componentsJoinedByString:@"\n"];
    _noticeLinesScroll.hidden = n->lines.empty();
    _noticeLinesHeight.constant = tagNoticeListHeight(n->lines.size());
    _detailText.string = jl::ns(n->detail);
    _detailToggle.superview.hidden = n->detail.empty();
    _detailToggle.state = NSControlStateValueOff;
    _detailScroll.hidden = YES;
    _noticeButton.title = jl::ns(n->buttonTitle);
    _noticeButton.hidden = !n->hasButton();
}

- (void)ask:(const TagPrompt &)prompt done:(std::function<void(int)>)done {
    if (self.prompter) {
        self.prompter(prompt, std::move(done));
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = jl::ns(prompt.message);
    alert.informativeText = jl::ns(prompt.info);
    for (const std::string &title : prompt.buttons) [alert addButtonWithTitle:jl::ns(title)];
    if (!prompt.lines.empty()) {
        NSTextView *text = nil;
        NSScrollView *list = makeTextList(&text, nullptr);
        list.translatesAutoresizingMaskIntoConstraints = YES;
        const NSRect frame = NSMakeRect(0, 0, Layout::kPromptListWidth, tagPromptListHeight(prompt.lines.size()));
        for (NSLayoutConstraint *c in [list.constraints copy]) [list removeConstraint:c];
        list.frame = frame;
        text.frame = frame;
        text.string = [jl::ns(prompt.lines) componentsJoinedByString:@"\n"];
        alert.accessoryView = list;
    }
    if (self.window.visible) {
        [alert beginSheetModalForWindow:self.window
                      completionHandler:^(NSModalResponse response) {
                          done(int(response - NSAlertFirstButtonReturn));
                      }];
    } else {
        done(int([alert runModal] - NSAlertFirstButtonReturn));
    }
}

#pragma mark Showing and closing

- (void)bringToFront {
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:_outline];
}

- (void)closePressed {
    if (const auto model = _model.lock()) model->requestClose();
}

- (void)closeNow {
    [self.window close];  // windowWillClose: tears down
    [self tearDown];      // a window never shown
}

// The close box and Cmd-W.
- (BOOL)windowShouldClose:(NSWindow *)sender {
    const auto model = _model.lock();
    return !model || model->mayClose();
}

- (void)windowWillClose:(NSNotification *)notification {
    [self tearDown];
}

- (void)tearDown {
    if (_tornDown) return;
    _tornDown = YES;
    g_sessionFrame = self.window.frame;
    _outline.delegate = nil;
    _outline.dataSource = nil;
    _outline.target = nil;
    _outline.menu.delegate = nil;
    _outline.owner = nil;
    ((IntakeTagNSWindow *)self.window).owner = nil;
    self.window.delegate = nil;
    if (const auto model = _model.lock()) model->windowClosed();
}

#pragma mark Buttons

- (void)press:(TagRequest)request {
    if (const auto model = _model.lock()) model->press(request);
}

- (void)previewClicked:(id)sender {
    [self press:TagRequest::Preview];
}
- (void)allBetterClicked:(id)sender {
    [self press:TagRequest::AllBetter];
}
- (void)applyClicked:(id)sender {
    [self press:TagRequest::Apply];
}
- (void)clearClicked:(id)sender {
    [self press:TagRequest::Clear];
}
- (void)finishClicked:(id)sender {
    [self press:TagRequest::Finish];
}
- (void)readAgainClicked:(id)sender {
    [self press:TagRequest::ReadAgain];
}
- (void)stopClicked:(id)sender {
    [self press:TagRequest::Stop];
}
- (void)closeClicked:(id)sender {
    [self closePressed];
}
- (void)noticeButtonClicked:(id)sender {
    if (const auto model = _model.lock()) model->pressNoticeButton();
}
- (void)detailToggled:(id)sender {
    _detailScroll.hidden = _detailToggle.state != NSControlStateValueOn;
}
- (void)rememberClicked:(id)sender {
    if (const auto model = _model.lock()) model->setRemember(_rememberBox.state == NSControlStateValueOn);
}

- (void)undoChosen:(NSPopUpButton *)sender {
    NSString *undoId = sender.selectedItem.representedObject;
    const auto model = _model.lock();
    if (model && undoId) model->chooseUndo(jl::str(undoId));
}

- (void)releaseChosen:(NSPopUpButton *)sender {
    NSString *releaseId = sender.selectedItem.representedObject;
    const auto model = _model.lock();
    if (model && releaseId) model->chooseRelease(sender == _mbPopup ? TagSource::Mb : TagSource::Discogs, jl::str(releaseId));
}

#pragma mark Clicks and keys

- (IntakeTagItem *)itemAt:(NSInteger)row {
    return row >= 0 && row < _outline.numberOfRows ? [_outline itemAtRow:row] : nil;
}

- (BOOL)clickedColumn:(TagColumn &)column {
    const NSInteger col = _outline.clickedColumn;
    return col >= 0 && col < NSInteger(_outline.tableColumns.count) &&
           columnFromId(_outline.tableColumns[NSUInteger(col)].identifier, column);
}

- (void)outlineClicked:(id)sender {
    IntakeTagItem *item = [self itemAt:_outline.clickedRow];
    TagColumn column = TagColumn::Field;
    const auto model = _model.lock();
    if (model && item && [self clickedColumn:column]) model->click(*item->row, column);
}

- (void)outlineDoubleClicked:(id)sender {
    IntakeTagItem *item = [self itemAt:_outline.clickedRow];
    if (item.isGroup) {
        [self toggle:item];
        return;
    }
    TagColumn column = TagColumn::Field;
    if (item && [self clickedColumn:column] && column == TagColumn::NewValue) [self beginTypingAtRow:_outline.clickedRow];
}

- (void)toggle:(IntakeTagItem *)item {
    if ([_outline isItemExpanded:item]) [_outline collapseItem:item];
    else [_outline expandItem:item];
}

- (BOOL)takeKey:(NSEvent *)event {
    const std::optional<jl::KeyInput> input = jl::key(event);
    const auto model = _model.lock();
    if (!input || !model) return NO;
    IntakeTagItem *item = [self itemAt:_outline.selectedRow];
    switch (model->key(*input, item ? item->row.get() : nullptr)) {
        case TagKeyResult::Pass: return NO;
        case TagKeyResult::Done: break;
        case TagKeyResult::Toggle: [self toggle:item]; break;
        case TagKeyResult::Type: [self beginTypingAtRow:_outline.selectedRow]; break;
    }
    return YES;
}

#pragma mark Typing New value

- (BOOL)beginTypingAtRow:(NSInteger)row {
    IntakeTagItem *item = [self itemAt:row];
    const auto model = _model.lock();
    if (!item || !model || !model->mayType(*item->row)) return NO;
    // Selected first: the selection change redraws the shown rows.
    [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:NSUInteger(row)] byExtendingSelection:NO];
    [_outline scrollRowToVisible:row];
    IntakeTagNewValueCell *cell = [_outline viewAtColumn:[_outline columnWithIdentifier:kColNew]
                                                     row:row
                                         makeIfNecessary:YES];
    if (![cell isKindOfClass:[IntakeTagNewValueCell class]]) return NO;
    const std::optional<std::string> start = model->beginTyping(*item->row);
    if (!start) return NO;
    _editing = item;
    _editField = (IntakeTagEditField *)cell.textField;
    _editField.owner = self;
    _editField.editable = YES;
    _editField.selectable = YES;
    _editField.drawsBackground = YES;
    _editField.backgroundColor = [NSColor textBackgroundColor];
    _editField.textColor = [NSColor labelColor];
    _editField.stringValue = jl::ns(*start);
    _editShown = jl::str(_editField.stringValue);
    _editField.placeholderString = jl::ns(kTagTypingHint);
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

// keep: a button click leaves the field editor where it is, so its text is
// taken here. Otherwise (Escape in the field editor, a close that doesn't
// ask) the typing is dropped.
- (void)endTyping:(BOOL)keep {
    if (!_editing) return;
    if (!keep) {
        [_editField abortEditing];
        [self finishTyping:NO];
        if (!_tornDown) [self.window makeFirstResponder:_outline];
        return;
    }
    [self.window makeFirstResponder:_outline];  // ends it: typingEnded
    if (_editing) [self finishTyping:YES];      // the field kept the editor
}

- (void)finishTyping:(BOOL)keep {
    IntakeTagEditField *field = _editField;
    if (!_editing) return;
    const std::string typed = jl::str(field.stringValue);
    _editing = nil;
    _editField = nil;
    field.owner = nil;
    field.editable = NO;
    field.selectable = NO;
    field.drawsBackground = NO;
    field.placeholderString = nil;
    field.cell.scrollable = NO;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    if (const auto model = _model.lock()) model->endTyping(keep, _editShown, typed);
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
            if (strong && !strong->_tornDown && !strong->_editing) [strong.window makeFirstResponder:strong->_outline];
        });
    }
}

- (void)typingCancelled:(IntakeTagEditField *)field {
    if (field == _editField) [self endTyping:NO];
}

#pragma mark Column picks (right-click)

- (NSArray<NSMenuItem *> *)columnMenuItemsAtRow:(NSInteger)row column:(TagColumn)column {
    IntakeTagItem *item = [self itemAt:row];
    const auto model = _model.lock();
    if (!item || !model) return @[];
    const std::optional<TagColumnChoice> choice = model->columnChoice(*item->row, column);
    if (!choice) return @[];
    NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:jl::ns(choice->title)
                                                      action:@selector(columnChosen:)
                                               keyEquivalent:@""];
    menuItem.target = self;
    IntakeTagColumnItem *represented = [[IntakeTagColumnItem alloc] init];
    represented->source = choice->source;
    represented->field = choice->field;
    menuItem.representedObject = represented;
    menuItem.enabled = choice->enabled;
    return @[ menuItem ];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    TagColumn column = TagColumn::Field;
    if (_outline.clickedRow < 0 || ![self clickedColumn:column]) return;
    for (NSMenuItem *item in [self columnMenuItemsAtRow:_outline.clickedRow column:column]) [menu addItem:item];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action != @selector(columnChosen:)) return YES;
    const auto model = _model.lock();
    return model && model->picksAllowed();
}

- (void)columnChosen:(NSMenuItem *)sender {
    IntakeTagColumnItem *choice = sender.representedObject;
    if (const auto model = _model.lock()) model->chooseColumn(choice->source, choice->field);
}

#pragma mark NSOutlineViewDataSource

- (NSArray<IntakeTagItem *> *)childrenOf:(IntakeTagItem *)item {
    return item ? item.children : _items;
}

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    return NSInteger([self childrenOf:item].count);
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    return [self childrenOf:item][NSUInteger(index)];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    return [self childrenOf:item].count > 0;
}

#pragma mark NSOutlineViewDelegate

- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item {
    return [item isGroup];
}

- (CGFloat)outlineView:(NSOutlineView *)outlineView heightOfRowByItem:(id)item {
    return [item isGroup] ? Layout::kGroupRowHeight : Layout::kRowHeight;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldEditTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    return NO;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    const auto model = _model.lock();
    if (_reloading || !model) return;
    IntakeTagItem *item = notification.userInfo[@"NSObject"];
    model->setExpanded(item->row->key, true);
    if (item.isGroup) [self expandRowsOf:item model:*model];
}

// A group's collapse also reports each expanded row in it, first: those
// stay noted, for when the group is expanded again.
- (void)outlineViewItemWillCollapse:(NSNotification *)notification {
    IntakeTagItem *item = notification.userInfo[@"NSObject"];
    if (item.isGroup) _groupCollapsing = YES;
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    IntakeTagItem *item = notification.userInfo[@"NSObject"];
    const BOOL withGroup = !item.isGroup && _groupCollapsing;
    if (item.isGroup) _groupCollapsing = NO;
    if (_reloading || withGroup) return;
    if (const auto model = _model.lock()) model->setExpanded(item->row->key, false);
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    if (_reloading) return;
    // The focus ring follows the selected row: redraw every shown row's
    // candidate cells (cheap: only the visible rows have views).
    NSRange visible = [_outline rowsInRect:_outline.visibleRect];
    [self reloadRows:[NSIndexSet indexSetWithIndexesInRange:visible]];
}

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)anItem {
    IntakeTagItem *item = anItem;
    const auto model = _model.lock();
    if (!model) return nil;
    if (item.isGroup) return tableColumn ? nil : [self groupCell:model->groupCell(*item->row)];  // one view, full width
    TagColumn column = TagColumn::Field;
    if (!tableColumn || !columnFromId(tableColumn.identifier, column)) return nil;
    const bool selected = [outlineView rowForItem:item] == outlineView.selectedRow;
    const std::optional<TagCell> c = model->cell(*item->row, column, selected);
    if (!c) return nil;
    NSString *tip = c->tip.empty() ? nil : jl::ns(c->tip);
    if (column == TagColumn::Field) {
        IntakeTagTextCell *cell = [self cellOf:[IntakeTagTextCell class] named:@"cell.field"];
        cell.textField.stringValue = jl::ns(c->text);
        cell.textField.textColor = colourOf(c->colour);
        cell.textField.font = [NSFont systemFontOfSize:c->smallFont ? Layout::kLineFont : Layout::kTextFont];
        cell.toolTip = tip;
        return cell;
    }
    if (column == TagColumn::NewValue) {
        IntakeTagNewValueCell *cell = [self cellOf:[IntakeTagNewValueCell class] named:@"cell.new"];
        if (_editing && _editField == cell.textField) return cell;  // being typed in
        cell.textField.stringValue = jl::ns(c->text);
        cell.textField.textColor = colourOf(c->colour);
        const bool check = c->mark == TagMark::Check;
        NSString *symbol = check ? @"questionmark.circle.fill" : @"exclamationmark.triangle.fill";
        cell.markView.image = c->mark == TagMark::None ? nil
                                                       : [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        cell.markView.contentTintColor = check ? [NSColor systemYellowColor] : [NSColor systemOrangeColor];
        cell.markView.hidden = cell.markView.image == nil;
        cell.toolTip = tip;
        cell.textField.accessibilityLabel = jl::ns(c->spoken);
        return cell;
    }
    IntakeTagCandidateCell *cell = [self cellOf:[IntakeTagCandidateCell class] named:@"cell.candidate"];
    cell.textField.stringValue = jl::ns(c->text);
    cell.textField.textColor = colourOf(c->colour);
    cell.hintField.stringValue = jl::ns(c->hint);
    cell.hintField.textColor = c->hintDimmed ? [NSColor tertiaryLabelColor] : hintColour(c->hintColour);
    cell.hintField.hidden = c->hint.empty();
    cell.agreeField.stringValue = jl::ns(c->agree);
    cell.agreeField.hidden = c->agree.empty();
    cell.picked = c->picked;
    cell.focused = c->focused;
    cell.toolTip = tip;
    NSString *spoken = c->spoken.empty() ? nil : jl::ns(c->spoken);
    cell.accessibilityLabel = spoken;
    cell.textField.accessibilityLabel = spoken;
    return cell;
}

- (id)cellOf:(Class)type named:(NSUserInterfaceItemIdentifier)identifier {
    NSView *cell = [_outline makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [[type alloc] initWithFrame:NSMakeRect(0, 0, 100, Layout::kRowHeight)];
        cell.identifier = identifier;
    }
    return cell;
}

- (IntakeTagGroupCell *)groupCell:(const TagGroupCell &)c {
    IntakeTagGroupCell *cell = [self cellOf:[IntakeTagGroupCell class] named:@"cell.group"];
    cell.textField.stringValue = jl::ns(c.title);
    cell.textField.textColor = colourOf(c.dimmed ? jl::Role::TertiaryText : jl::Role::Text);
    cell.toolTip = c.tip.empty() ? nil : jl::ns(c.tip);
    [self setLabel:cell.noteField text:c.note];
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

#pragma mark - The view of a TagWindow

namespace intake JL_HIDDEN {

namespace {

class MacTagWindowView final : public TagWindowView {
public:
    explicit MacTagWindowView(IntakeTagReviewWindow *controller) : controller_(controller) {}
    void showTable() override { [controller_ showTable]; }
    void showRow(const std::string &key) override { [controller_ showRowWithKey:key]; }
    void showHeader() override { [controller_ showHeader]; }
    void showControls() override { [controller_ showControls]; }
    void showFooter() override { [controller_ showFooter]; }
    void showProgress() override { [controller_ showProgress]; }
    void showNotice() override { [controller_ showNotice]; }
    void endTyping(bool keep) override { [controller_ endTyping:keep]; }
    void ask(const TagPrompt &prompt, std::function<void(int)> done) override {
        [controller_ ask:prompt done:std::move(done)];
    }
    void bringToFront() override { [controller_ bringToFront]; }
    void close() override { [controller_ closeNow]; }

private:
    IntakeTagReviewWindow *controller_;
};

} // anonymous namespace

std::shared_ptr<TagWindow> makeTagReviewWindow(std::shared_ptr<jl::Executor> executor, std::function<double()> now,
                                               IntakeTagReviewWindow *__strong *controller) {
    std::shared_ptr<TagWindow> model = TagWindow::create(std::move(executor), std::move(now));
    IntakeTagReviewWindow *made = [[IntakeTagReviewWindow alloc] initWithModel:model];
    if (controller) *controller = made;
    model->setView(std::make_unique<MacTagWindowView>(made));
    return model;
}

} // namespace intake
