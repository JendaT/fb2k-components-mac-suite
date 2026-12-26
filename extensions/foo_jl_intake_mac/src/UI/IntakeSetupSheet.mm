//
//  IntakeSetupSheet.mm
//  foo_jl_intake
//
//  See IntakeSetupSheet.h.
//

#import "IntakeSetupSheet.h"

#include "Bridge.h"

#include <algorithm>
#include <cmath>
#include <map>
#include <optional>
#include <string>
#include <vector>

using namespace intake;
using namespace intake::setup_layout;
using jl::Role;
using jl::ns;

namespace {

// A row's hugging: above its views' alignment (260) and the page's
// stretching views (1), below their compression resistance (750).
constexpr NSLayoutPriority kRowHugging = 500;

std::string StdStr(NSString *s) {
    const char *c = s.UTF8String;
    return c ? std::string(c) : std::string();
}

// A word joiner after each "/" of a fixed text: AppKit breaks lines after
// "/" otherwise ("<library>/" at a line's end). Not for typed paths.
NSString *Unbroken(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"/" withString:@"/⁠"];
}

NSString *Plain(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"⁠" withString:@""];
}

NSString *Label(std::string_view name) {
    return ns(setupControlLabel(name));
}

NSColor *ColourOf(Role role) {
    return jl::colour({role}, nil);
}

// The content width of a page scroll view with a legacy scroller showing,
// less the document's insets: the wrap width of the texts in it.
CGFloat DocWrapWidth() {
    const NSSize size = [NSScrollView contentSizeForFrameSize:NSMakeSize(kBodyWidth, 200)
                                      horizontalScrollerClass:nil
                                        verticalScrollerClass:[NSScroller class]
                                                   borderType:NSBezelBorder
                                                  controlSize:NSControlSizeRegular
                                                scrollerStyle:NSScrollerStyleLegacy];
    return std::floor(size.width) - 2 * kBoxInset;
}

// A wrapping label measured at the width it is drawn at (the card labels'
// rule: the wrap width and a required width constraint together).
NSTextField *WrapLabel(NSString *text, CGFloat size, NSColor *color, CGFloat width) {
    NSTextField *label = [NSTextField wrappingLabelWithString:text ?: @""];
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = color;
    label.selectable = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.preferredMaxLayoutWidth = width;
    [label.widthAnchor constraintEqualToConstant:width].active = YES;
    [label setContentCompressionResistancePriority:NSLayoutPriorityRequired - 1
                                    forOrientation:NSLayoutConstraintOrientationVertical];
    [label setContentHuggingPriority:NSLayoutPriorityRequired - 1 forOrientation:NSLayoutConstraintOrientationVertical];
    return label;
}

NSTextField *OneLineLabel(NSString *text, CGFloat size, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:text ?: @""];
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

// Sets a label's text and its visibility (hidden without a text) only when
// they change.
void SetText(NSTextField *label, NSString *text) {
    if (![label.stringValue isEqualToString:text]) label.stringValue = text;
    const BOOL hidden = text.length == 0;
    if (label.hidden != hidden) label.hidden = hidden;
}

NSView *Spacer() {
    NSView *view = [[NSView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [view.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    NSLayoutConstraint *height = [view.heightAnchor constraintEqualToConstant:0];
    height.priority = 1;
    height.active = YES;
    return view;
}

NSProgressIndicator *Spinner(const std::string &name) {
    NSProgressIndicator *spinner =
        [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, kSpinnerSize, kSpinnerSize)];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.controlSize = NSControlSizeSmall;
    spinner.displayedWhenStopped = NO;
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    spinner.accessibilityLabel = Label(name);
    [spinner.widthAnchor constraintEqualToConstant:kSpinnerSize].active = YES;
    [spinner.heightAnchor constraintEqualToConstant:kSpinnerSize].active = YES;
    return spinner;
}

void SetSpinning(NSProgressIndicator *spinner, bool on) {
    if (on) {
        spinner.hidden = NO;
        [spinner startAnimation:nil];
    } else {
        [spinner stopAnimation:nil];
        spinner.hidden = YES;
    }
}

// A vertical stack: views in the order added, at the leading edge.
NSStackView *VStack() {
    NSStackView *stack = [[NSStackView alloc] init];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.distribution = NSStackViewDistributionFill;
    stack.spacing = 4;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

NSStackView *HStack(NSArray<NSView *> *views, NSLayoutAttribute alignment) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = alignment;
    row.spacing = kRowGap;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row setHuggingPriority:kRowHugging forOrientation:NSLayoutConstraintOrientationVertical];
    [row setHuggingPriority:kRowHugging forOrientation:NSLayoutConstraintOrientationHorizontal];
    return row;
}

// A row: `leading` at the left, `trailing` at the right, as wide as `width`.
NSStackView *GravityRow(NSArray<NSView *> *leading, NSArray<NSView *> *trailing, CGFloat width) {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = kRowGap;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row setHuggingPriority:kRowHugging forOrientation:NSLayoutConstraintOrientationVertical];
    for (NSView *view in leading) [row addView:view inGravity:NSStackViewGravityLeading];
    for (NSView *view in trailing) [row addView:view inGravity:NSStackViewGravityTrailing];
    [row.widthAnchor constraintEqualToConstant:width].active = YES;
    return row;
}

void Add(NSStackView *stack, NSView *view, CGFloat after) {
    [stack addArrangedSubview:view];
    [stack setCustomSpacing:after afterView:view];
}

} // anonymous namespace

// The sheet's window: Escape on a page whose only button closes it (no
// left button to take the key equivalent).
@interface JLIntakeSetupWindow : NSWindow
@property (nonatomic, copy, nullable) void (^escape)(void);
@end

@implementation JLIntakeSetupWindow
- (void)cancelOperation:(id)sender {
    if (self.escape) self.escape();
}
- (void)keyDown:(NSEvent *)event {
    const NSEventModifierFlags mods =
        event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl);
    if (event.keyCode == 53 && mods == 0) {
        [self cancelOperation:self];
        return;
    }
    [super keyDown:event];
}
@end

// A flipped document view for a page's scroll view.
@interface JLIntakeSetupDocView : NSView
@end
@implementation JLIntakeSetupDocView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface JLIntakeSetupSheet () <NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation JLIntakeSetupSheet {
    std::unique_ptr<SetupSheetModel> _model;
    __weak NSWindow *_host;
    id _hostObserver;
    BOOL _ended;

    NSTextField *_titleLabel;
    NSTextField *_stepLabel;
    NSButton *_leftButton;
    NSButton *_backButton;
    NSButton *_rightButton;
    NSTextField *_footnote;
    NSView *_pageContainer;
    NSView *_pageView;
    NSLayoutConstraint *_buttonsAtBottom;
    NSLayoutConstraint *_buttonsAboveFootnote;
    NSArray<NSView *> *_keyOrder;

    // The page's views.
    std::map<SetupPart, NSView *> _parts;
    NSProgressIndicator *_spinner;  // beside Status, in _statusRow
    NSView *_statusRow;
    NSStackView *_findingsStack;
    std::vector<DoctorFinding> _shownFindings;
}

- (instancetype)initWithEvents:(std::shared_ptr<SetupSheetEvents>)events {
    JLIntakeSetupWindow *window =
        [[JLIntakeSetupWindow alloc] initWithContentRect:NSMakeRect(0, 0, kContentWidth, kContentHeight)
                                               styleMask:NSWindowStyleMaskTitled
                                                 backing:NSBackingStoreBuffered
                                                   defer:YES];
    window.title = @(kSetupWindowTitle);
    window.releasedWhenClosed = NO;
    window.autorecalculatesKeyViewLoop = NO;
    self = [super initWithWindow:window];
    if (self) {
        _model = std::make_unique<SetupSheetModel>(std::move(events));
        __weak JLIntakeSetupSheet *weakSelf = self;
        _model->onRows = [weakSelf] { [weakSelf reloadRows]; };
        window.escape = ^{
            [weakSelf escapePressed];
        };
        self.clock = nil;
        self.reveal = nil;
        [self buildFrame];
    }
    return self;
}

- (void)dealloc {
    if (_hostObserver) [[NSNotificationCenter defaultCenter] removeObserver:_hostObserver];
}

- (void)setClock:(double (^)(void))clock {
    _clock = clock ? [clock copy] : [^double { return CFAbsoluteTimeGetCurrent(); } copy];
}

- (void)setReveal:(void (^)(NSString *))reveal {
    _reveal = reveal ? [reveal copy] : [^(NSString *path) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:path] ]];
    } copy];
}

#pragma mark - The frame: header, page area, footer

- (NSButton *)footerButton:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:@"" target:self action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:kMinButtonWidth].active = YES;
    return button;
}

- (void)buildFrame {
    NSView *content = self.window.contentView;

    _titleLabel = OneLineLabel(@"", kTitleSize, [NSColor labelColor]);
    _titleLabel.font = [NSFont boldSystemFontOfSize:kTitleSize];
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    _stepLabel = OneLineLabel(@"", kStepSize, [NSColor secondaryLabelColor]);
    [_stepLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    _leftButton = [self footerButton:@selector(leftPressed:)];
    _leftButton.keyEquivalent = @"\e";
    _backButton = [self footerButton:@selector(backPressed:)];
    _backButton.title = @(kSetupBackTitle);
    _backButton.accessibilityLabel = Label(kSetupBackTitle);
    _rightButton = [self footerButton:@selector(rightPressed:)];
    _rightButton.keyEquivalent = @"\r";

    _footnote = WrapLabel(@"", kFootnoteSize, [NSColor secondaryLabelColor], kBodyWidth);
    _footnote.hidden = YES;

    _pageContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    _pageContainer.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView *view in @[ _titleLabel, _stepLabel, _pageContainer, _leftButton, _backButton, _rightButton, _footnote ]) {
        [content addSubview:view];
    }
    _buttonsAtBottom = [_leftButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kButtonsBottom];
    _buttonsAboveFootnote = [_leftButton.bottomAnchor constraintEqualToAnchor:_footnote.topAnchor constant:-kFootnoteTop];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_titleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:kTitleTop],
        [_stepLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [_stepLabel.firstBaselineAnchor constraintEqualToAnchor:_titleLabel.firstBaselineAnchor],
        [_stepLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:kStepGap],

        [_pageContainer.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:kPageTop],
        [_pageContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_pageContainer.widthAnchor constraintEqualToConstant:kBodyWidth],
        [_pageContainer.bottomAnchor constraintEqualToAnchor:_rightButton.topAnchor constant:-kPageBottom],

        [_leftButton.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        _buttonsAtBottom,
        [_rightButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [_rightButton.centerYAnchor constraintEqualToAnchor:_leftButton.centerYAnchor],
        [_backButton.trailingAnchor constraintEqualToAnchor:_rightButton.leadingAnchor constant:-kButtonGap],
        [_backButton.centerYAnchor constraintEqualToAnchor:_leftButton.centerYAnchor],

        [_footnote.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_footnote.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kFootnoteBottom],
    ]];
}

#pragma mark - Presenting

- (void)beginOn:(NSWindow *)host {
    _host = host;
    if (host == nil) return;
    __weak JLIntakeSetupSheet *weakSelf = self;
    _hostObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                      object:host
                                                                       queue:[NSOperationQueue mainQueue]
                                                                  usingBlock:^(NSNotification *) {
                                                                      JLIntakeSetupSheet *strongSelf = weakSelf;
                                                                      if (strongSelf == nil || strongSelf->_ended) return;
                                                                      strongSelf->_model->ownerClosed();
                                                                  }];
    [host beginSheet:self.window completionHandler:nil];
}

- (BOOL)ended {
    return _ended;
}

- (void)end {
    if (_ended) return;
    _ended = YES;
    if (_hostObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_hostObserver];
        _hostObserver = nil;
    }
    [self.window makeFirstResponder:nil];
    NSWindow *host = _host ?: self.window.sheetParent;
    if (host != nil && self.window.sheetParent == host) [host endSheet:self.window];
    [self.window orderOut:nil];
    // The flow lets go of the sheet inside a button action of the sheet:
    // stay alive until that action has returned.
    __block JLIntakeSetupSheet *keep = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        keep = nil;
    });
}

#pragma mark - Rendering

- (void)render:(const SetupModel &)model {
    if (_ended) return;
    if (_model->show(model)) [self buildPage];
    SetText(_titleLabel, @(setupPageTitle(model.page, model.mode)));
    SetText(_stepLabel, ns(setupStepLine(model)));
    [self updatePage];
    [self updateFooter];
}

- (void)setFooterButton:(NSButton *)button title:(const std::string &)title enabled:(bool)enabled key:(NSString *)key {
    const BOOL shown = !title.empty();
    button.hidden = !shown;
    // A hidden button keeps no key equivalent: Return and Escape go to the
    // buttons shown.
    button.keyEquivalent = shown ? key : @"";
    if (!shown) return;
    if (![button.title isEqualToString:ns(title)]) button.title = ns(title);
    button.accessibilityLabel = ns(setupButtonLabel(title));
    button.enabled = enabled;
}

- (void)updateFooter {
    const SetupFooter f = _model->footer();
    [self setFooterButton:_leftButton title:f.left enabled:true key:@"\e"];
    _backButton.hidden = !f.back;
    [self setFooterButton:_rightButton title:f.right enabled:f.rightEnabled key:@"\r"];
    const BOOL footnote = !f.footnote.empty();
    if (_footnote.hidden == footnote) {
        SetText(_footnote, ns(f.footnote));
        _buttonsAtBottom.active = !footnote;
        _buttonsAboveFootnote.active = footnote;
    }
}

#pragma mark - Building a page

- (void)clearPage {
    NSWindow *window = self.window;
    NSResponder *responder = window.firstResponder;
    if ([responder isKindOfClass:[NSView class]] && _pageView != nil && [(NSView *)responder isDescendantOf:_pageView]) {
        [window makeFirstResponder:nil];
    }
    self.incomeTable.dataSource = nil;
    self.incomeTable.delegate = nil;
    [_pageView removeFromSuperview];
    _pageView = nil;
    _parts.clear();
    _spinner = nil;
    _statusRow = nil;
    _findingsStack = nil;
    _shownFindings.clear();
}

- (void)buildPage {
    [self clearPage];
    const SetupModel &m = _model->shown();
    const std::vector<SetupItem> items = setupPageItems(m.page, m.mode, m.style);
    NSStackView *stack = VStack();
    [self build:items in:stack width:kBodyWidth];
    _pageView = stack;
    [_pageContainer addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:_pageContainer.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:_pageContainer.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:_pageContainer.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:_pageContainer.bottomAnchor],
    ]];
    [self linkKeyViews:items];
}

- (void)linkKeyViews:(const std::vector<SetupItem> &)items {
    NSMutableArray<NSView *> *order = [NSMutableArray array];
    for (const SetupPart part : setupKeyOrder(items)) [order addObject:[self part:part]];
    [order addObjectsFromArray:@[ _leftButton, _backButton, _rightButton ]];
    for (NSUInteger i = 0; i < order.count; i++) order[i].nextKeyView = order[(i + 1) % order.count];
    _keyOrder = [order copy];
    NSView *first = [self part:setupFirstKey(items)];
    self.window.initialFirstResponder = first ?: _rightButton;
    [self.window makeFirstResponder:first];
}

- (NSView *)part:(SetupPart)part {
    const auto found = _parts.find(part);
    return found == _parts.end() ? nil : found->second;
}

- (SetupPart)partOf:(NSView *)view {
    for (const auto &[part, own] : _parts) {
        if (own == view) return part;
    }
    return SetupPart::None;
}

- (void)build:(const std::vector<SetupItem> &)items in:(NSStackView *)stack width:(CGFloat)width {
    for (const SetupItem &item : items) Add(stack, [self viewFor:item width:width], item.after);
}

- (NSView *)viewFor:(const SetupItem &)item width:(CGFloat)width {
    switch (item.kind) {
        case SetupItemKind::Paragraph: return [self paragraph:item width:width];
        case SetupItemKind::Line: return OneLineLabel(ns(item.content), item.size, ColourOf(item.colour));
        case SetupItemKind::Busy: {
            NSProgressIndicator *spinner = Spinner(item.name);
            NSTextField *line = OneLineLabel(ns(item.content), item.size, ColourOf(item.colour));
            SetSpinning(spinner, true);
            return HStack(@[ spinner, line ], NSLayoutAttributeCenterY);
        }
        case SetupItemKind::Field: return [self fieldRow:item];
        case SetupItemKind::Checkbox: return [self checkbox:item];
        case SetupItemKind::Button: return [self pageButton:item.part title:item.content name:item.name];
        case SetupItemKind::Table: return [self table:item];
        case SetupItemKind::RowButtons: return [self rowButtons];
        case SetupItemKind::Status: return [self statusRow:item width:width];
        case SetupItemKind::Box: return [self box:item];
        case SetupItemKind::Rest: return Spacer();
    }
    return Spacer();
}

- (NSTextField *)paragraph:(const SetupItem &)item width:(CGFloat)width {
    NSString *content = ns(item.content);
    NSTextField *label = WrapLabel(item.whole ? Unbroken(content) : content, item.size, ColourOf(item.colour),
                                   width - item.narrower);
    label.selectable = item.selectable;
    if (item.part != SetupPart::None) {
        label.hidden = YES;
        _parts[item.part] = label;
    }
    return label;
}

- (NSButton *)pageButton:(SetupPart)part title:(const std::string &)title name:(const std::string &)name {
    NSButton *button = [NSButton buttonWithTitle:ns(title) target:self action:@selector(pageButtonPressed:)];
    button.bezelStyle = NSBezelStyleRounded;
    button.accessibilityLabel = Label(name);
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    _parts[part] = button;
    return button;
}

- (NSStackView *)fieldRow:(const SetupItem &)item {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    field.usesSingleLineMode = YES;
    field.font = [NSFont systemFontOfSize:kFieldSize];
    field.delegate = self;
    field.accessibilityLabel = Label(item.name);
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    field.stringValue = ns(setupInput(_model->inputs(), item.part));
    _parts[item.part] = field;
    NSButton *button = [self pageButton:item.button title:item.buttonTitle name:item.buttonName];
    NSStackView *row = HStack(@[ field, button ], NSLayoutAttributeCenterY);
    [row.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    return row;
}

- (NSButton *)checkbox:(const SetupItem &)item {
    NSButton *box = [NSButton checkboxWithTitle:ns(item.content) target:self action:@selector(sameAsLibraryChanged:)];
    box.accessibilityLabel = Label(item.name);
    box.state = _model->inputs().sameAsLibrary ? NSControlStateValueOn : NSControlStateValueOff;
    _parts[item.part] = box;
    return box;
}

- (NSStackView *)statusRow:(const SetupItem &)item width:(CGFloat)width {
    _spinner = Spinner(item.name);
    NSTextField *line = [self paragraph:item width:width];
    NSStackView *row = item.button == SetupPart::None
                           ? HStack(@[ _spinner, line ], NSLayoutAttributeTop)
                           : GravityRow(@[ _spinner, line ],
                                        @[ [self pageButton:item.button title:item.buttonTitle name:item.buttonName] ],
                                        width);
    _statusRow = row;
    return row;
}

- (NSScrollView *)box:(const SetupItem &)item {
    NSStackView *inner = nil;
    NSScrollView *scroll = [self pageScroll:&inner label:Label(item.name)];
    if (item.part == SetupPart::Findings) {
        inner.spacing = kFindingGap;
        _findingsStack = inner;
    }
    [self build:item.inside in:inner width:DocWrapWidth()];
    return scroll;
}

// A scroll view as wide as the page that takes the height left, holding a
// vertical stack (returned in `inner`).
- (NSScrollView *)pageScroll:(NSStackView *__strong *)inner label:(NSString *)label {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kBodyWidth, 120)];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.accessibilityLabel = label;
    [scroll.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    NSLayoutConstraint *min = [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:kBoxMinHeight];
    min.active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [scroll setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationVertical];

    JLIntakeSetupDocView *doc = [[JLIntakeSetupDocView alloc] initWithFrame:NSZeroRect];
    doc.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = doc;
    NSClipView *clip = scroll.contentView;
    NSStackView *stack = VStack();
    [doc addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [doc.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [doc.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [doc.topAnchor constraintEqualToAnchor:clip.topAnchor],
        [stack.topAnchor constraintEqualToAnchor:doc.topAnchor constant:kBoxInset],
        [stack.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:kBoxInset],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:doc.trailingAnchor constant:-kBoxInset],
        [stack.bottomAnchor constraintEqualToAnchor:doc.bottomAnchor constant:-kBoxInset],
    ]];
    *inner = stack;
    return scroll;
}

- (NSView *)findingRow:(const DoctorFinding &)finding width:(CGFloat)width {
    NSString *symbol = @"checkmark.circle.fill";
    NSColor *tint = [NSColor systemGreenColor];
    switch (setupMark(finding.state)) {
        case SetupMark::Check: break;
        case SetupMark::Warning:
            symbol = @"exclamationmark.triangle.fill";
            tint = [NSColor systemOrangeColor];
            break;
        case SetupMark::Info:
            symbol = @"info.circle";
            tint = [NSColor systemBlueColor];
            break;
    }
    NSString *word = @(doctorStateWord(finding.state));
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:word];
    NSImageView *icon = [NSImageView imageViewWithImage:image ?: [NSImage new]];
    icon.contentTintColor = tint;
    icon.accessibilityLabel = word;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:kMarkSize].active = YES;
    [icon.heightAnchor constraintEqualToConstant:kMarkSize].active = YES;

    const CGFloat textWidth = width - kMarkSize - kRowGap;
    NSTextField *title = OneLineLabel(ns(finding.title), kFindingTitleSize, [NSColor labelColor]);
    [title.widthAnchor constraintLessThanOrEqualToConstant:textWidth].active = YES;
    NSTextField *detail = WrapLabel(ns(finding.detail), kFindingDetailSize, [NSColor secondaryLabelColor], textWidth);
    detail.selectable = YES;
    NSStackView *texts = VStack();
    texts.spacing = kFindingLineGap;
    Add(texts, title, kFindingLineGap);
    Add(texts, detail, 0);
    NSStackView *row = HStack(@[ icon, texts ], NSLayoutAttributeTop);
    return row;
}

- (NSScrollView *)table:(const SetupItem &)item {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.rowHeight = kTableRowHeight;
    table.style = NSTableViewStylePlain;
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsMultipleSelection = YES;
    table.allowsEmptySelection = YES;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.accessibilityLabel = Label(item.name);
    for (const SetupColumn &c : setupColumns()) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(c.id)];
        column.title = @(c.title);
        column.width = c.width;
        column.minWidth = kTableMinColumn;
        [table addTableColumn:column];
    }
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kBodyWidth, 160)];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:kTableMinHeight].active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [scroll setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationVertical];
    _parts[item.part] = table;
    table.dataSource = self;
    table.delegate = self;
    [table reloadData];
    return scroll;
}

- (NSButton *)rowButton:(SetupPart)part image:(NSImageName)image name:(const char *)name action:(SEL)action {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageNamed:image] target:self action:action];
    button.bezelStyle = NSBezelStyleSmallSquare;
    button.accessibilityLabel = Label(name);
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintEqualToConstant:kRowButtonWidth].active = YES;
    [button.heightAnchor constraintEqualToConstant:kRowButtonHeight].active = YES;
    _parts[part] = button;
    return button;
}

- (NSStackView *)rowButtons {
    NSStackView *buttons = HStack(@[
        [self rowButton:SetupPart::AddIncome
                  image:NSImageNameAddTemplate
                   name:kSetupAddIncomeName
                 action:@selector(addPressed:)],
        [self rowButton:SetupPart::RemoveIncome
                  image:NSImageNameRemoveTemplate
                   name:kSetupRemoveIncomeName
                 action:@selector(removePressed:)],
    ],
                                  NSLayoutAttributeCenterY);
    buttons.spacing = 0;
    return buttons;
}

#pragma mark - Updating a page

- (void)updatePage {
    [self updateFindings];
    _model->selectRows(self.incomeTable.selectedRowIndexes.count);
    for (const SetupPartState &state : _model->state(self.clock())) {
        NSView *view = [self part:state.part];
        if ([view isKindOfClass:[NSButton class]]) {
            view.hidden = !state.shown;
            ((NSButton *)view).enabled = state.enabled;
            continue;
        }
        NSTextField *field = (NSTextField *)view;
        if (field.editable) {
            field.enabled = state.enabled;
            if (![field.placeholderString ?: @"" isEqualToString:ns(state.hint)]) field.placeholderString = ns(state.hint);
        } else if (!state.runs.empty()) {
            [self show:state.runs in:field];
        } else {
            field.textColor = ColourOf(state.colour);
            SetText(field, ns(state.content));
        }
        if (state.part == SetupPart::Status) {
            SetSpinning(_spinner, state.busy);
            _statusRow.hidden = !state.shown;
        }
    }
}

- (void)show:(const std::vector<SetupRun> &)runs in:(NSTextField *)label {
    NSMutableAttributedString *all = [[NSMutableAttributedString alloc] init];
    for (const SetupRun &run : runs) {
        NSDictionary *attributes = @{
            NSFontAttributeName : label.font,
            NSForegroundColorAttributeName : ColourOf(run.colour),
        };
        [all appendAttributedString:[[NSAttributedString alloc] initWithString:ns(run.content) attributes:attributes]];
    }
    if (![label.attributedStringValue isEqualToAttributedString:all]) label.attributedStringValue = all;
    label.hidden = NO;
}

- (void)updateFindings {
    const std::vector<DoctorFinding> &findings = _model->shown().findings;
    if (_findingsStack == nil || findings == _shownFindings) return;
    _shownFindings = findings;
    for (NSView *view in [_findingsStack.arrangedSubviews copy]) {
        [_findingsStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    const CGFloat wrap = DocWrapWidth();
    for (const DoctorFinding &finding : findings) {
        [_findingsStack addArrangedSubview:[self findingRow:finding width:wrap]];
    }
}

// Not while a cell is being edited: it would lose its field editor.
- (void)reloadRows {
    NSTableView *table = self.incomeTable;
    NSResponder *responder = self.window.firstResponder;
    const BOOL editing = [responder isKindOfClass:[NSText class]] &&
                         [((NSText *)responder).delegate isKindOfClass:[NSView class]] &&
                         [(NSView *)((NSText *)responder).delegate isDescendantOf:table];
    if (!editing) [table reloadData];
}

#pragma mark - Actions

- (void)controlTextDidChange:(NSNotification *)notification {
    NSTextField *field = notification.object;
    NSTableView *table = self.incomeTable;
    if (table == nil || ![field isDescendantOf:table]) {
        _model->typed([self partOf:field], StdStr(field.stringValue));
        return;
    }
    const NSInteger row = [table rowForView:field];
    const NSInteger column = [table columnForView:field];
    if (row < 0 || column < 0) return;
    const SetupCell cell = [self cellOf:table.tableColumns[static_cast<NSUInteger>(column)]];
    if (cell == SetupCell::Folder) field.toolTip = field.stringValue;
    _model->typedInRow(static_cast<size_t>(row), cell, StdStr(field.stringValue));
}

- (SetupCell)cellOf:(NSTableColumn *)column {
    for (const SetupColumn &c : setupColumns()) {
        if ([column.identifier isEqualToString:@(c.id)]) return c.cell;
    }
    return SetupCell::Name;
}

- (void)leftPressed:(id)sender {
    _model->leftPressed();
}

- (void)backPressed:(id)sender {
    [self.window makeFirstResponder:nil];
    _model->backPressed();
}

- (void)rightPressed:(id)sender {
    // Hand an edit in progress over first (its text already went out with
    // each keystroke; this ends the field editor).
    if (_model->footer().action != SetupAction::Close) [self.window makeFirstResponder:nil];
    _model->rightPressed();
}

- (void)escapePressed {
    switch (setupEscape(_model->footer())) {
        case SetupEscape::None: break;
        case SetupEscape::Left: [_leftButton performClick:nil]; break;
        case SetupEscape::Right: [_rightButton performClick:nil]; break;
    }
}

// Check Again, Show in Finder and the Browse buttons.
- (void)pageButtonPressed:(NSButton *)sender {
    const SetupPart part = [self partOf:sender];
    if (part == SetupPart::CheckAgain) {
        _model->checkAgainPressed();
    } else if (part == SetupPart::ShowReport) {
        if (self.reveal) self.reveal(ns(_model->shown().build.result.reportPath));
    } else {
        [self browse:part];
    }
}

- (void)sameAsLibraryChanged:(NSButton *)sender {
    _model->setSameAsLibrary(sender.state == NSControlStateValueOn);
    [self updatePage];
}

- (void)runPanel:(NSOpenPanel *)panel completion:(void (^)(NSArray<NSURL *> *urls))completion {
    panel.showsHiddenFiles = YES;
    if (self.window.isVisible) {
        [panel beginSheetModalForWindow:self.window
                      completionHandler:^(NSModalResponse result) {
                          if (result == NSModalResponseOK) completion(panel.URLs);
                      }];
    } else if ([panel runModal] == NSModalResponseOK) {
        completion(panel.URLs);
    }
}

- (NSOpenPanel *)folderPanel:(SetupPart)button {
    const SetupChooser chooser = setupChooser(button, _model->inputs(), _model->shown().style);
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = chooser.createFolders;
    panel.allowsMultipleSelection = chooser.several;
    panel.message = ns(chooser.message);
    NSString *dir = chooser.start.empty() ? NSHomeDirectory() : ns(chooser.start);
    panel.directoryURL = [NSURL fileURLWithPath:dir isDirectory:YES];
    return panel;
}

- (void)browse:(SetupPart)button {
    const SetupPart part = setupFieldOf(button);
    __weak JLIntakeSetupSheet *weakSelf = self;
    __weak NSTextField *weakField = (NSTextField *)[self part:part];
    [self runPanel:[self folderPanel:button]
        completion:^(NSArray<NSURL *> *urls) {
            JLIntakeSetupSheet *strongSelf = weakSelf;
            NSTextField *field = weakField;
            if (strongSelf == nil || field == nil || urls.count == 0) return;
            const std::string path =
                setupChosenPath(part, StdStr(urls.firstObject.path), strongSelf->_model->shown().style);
            field.stringValue = ns(path);
            strongSelf->_model->typed(part, path);
        }];
}

- (void)addPressed:(id)sender {
    __weak JLIntakeSetupSheet *weakSelf = self;
    [self runPanel:[self folderPanel:SetupPart::AddIncome]
        completion:^(NSArray<NSURL *> *urls) {
            NSMutableArray<NSString *> *paths = [NSMutableArray array];
            for (NSURL *url in urls) [paths addObject:url.path];
            [weakSelf addIncomeFolders:paths];
        }];
}

- (void)addIncomeFolders:(NSArray<NSString *> *)paths {
    if (self.incomeTable == nil || paths.count == 0) return;
    [self.window makeFirstResponder:nil];
    std::vector<std::string> folders;
    for (NSString *path in paths) folders.push_back(StdStr(path));
    _model->addFolders(folders);
}

- (void)removePressed:(id)sender {
    std::vector<size_t> rows;
    NSIndexSet *selected = self.incomeTable.selectedRowIndexes;
    for (NSUInteger i = selected.firstIndex; i != NSNotFound; i = [selected indexGreaterThanIndex:i]) rows.push_back(i);
    if (rows.empty()) return;
    [self.window makeFirstResponder:nil];
    [self.incomeTable deselectAll:nil];
    _model->removeRows(rows);
}

- (void)typeChanged:(NSPopUpButton *)popup {
    const NSInteger row = [self.incomeTable rowForView:popup];
    if (row >= 0) _model->typedInRow(static_cast<size_t>(row), SetupCell::Type, StdStr(popup.titleOfSelectedItem));
}

#pragma mark - The income table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(_model->inputs().income.size());
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const std::vector<SetupIncome> &rows = _model->inputs().income;
    if (row < 0 || static_cast<size_t>(row) >= rows.size()) return nil;
    const SetupIncome &income = rows[static_cast<size_t>(row)];
    const SetupCell cell = [self cellOf:column];
    NSString *label = Label(setupCellName(cell, static_cast<size_t>(row)));
    if (cell == SetupCell::Type) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.controlSize = NSControlSizeSmall;
        popup.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        for (const std::string &type : setupTypeChoices(income.sourceType)) [popup addItemWithTitle:ns(type)];
        [popup selectItemWithTitle:ns(income.sourceType)];
        popup.target = self;
        popup.action = @selector(typeChanged:);
        popup.accessibilityLabel = label;
        return [self cellHolding:popup];
    }
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.font = [NSFont systemFontOfSize:kTableTextSize];
    field.usesSingleLineMode = YES;
    field.delegate = self;
    field.accessibilityLabel = label;
    if (cell == SetupCell::Name) {
        field.stringValue = ns(income.name);
        field.lineBreakMode = NSLineBreakByTruncatingTail;
    } else {
        field.stringValue = ns(income.path);
        field.toolTip = field.stringValue;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    return [self cellHolding:field];
}

// A cell view with `control` across it, centred in the row.
- (NSTableCellView *)cellHolding:(NSControl *)control {
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:control];
    if ([control isKindOfClass:[NSTextField class]]) cell.textField = (NSTextField *)control;
    [NSLayoutConstraint activateConstraints:@[
        [control.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:kTableCellInset],
        [control.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-kTableCellInset],
        [control.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updatePage];
}

#pragma mark - For the tests and the UAT aid

- (SetupPage)shownPage {
    return _model->shown().page;
}

- (NSTextField *)titleLabel {
    return _titleLabel;
}

- (NSTextField *)stepLabel {
    return _stepLabel;
}

- (NSButton *)leftButton {
    return _leftButton;
}

- (NSButton *)backButton {
    return _backButton;
}

- (NSButton *)rightButton {
    return _rightButton;
}

- (NSView *)pageView {
    return _pageView;
}

- (NSTextField *)footnote {
    return _footnote;
}

- (NSTableView *)incomeTable {
    return (NSTableView *)[self part:SetupPart::IncomeTable];
}

- (NSArray<NSView *> *)keyOrder {
    return _keyOrder ?: @[];
}

// Depth first, a stack's views in their order, a scroll view's document.
static void Walk(NSView *view, void (^visit)(NSView *)) {
    if (view.hidden) return;
    visit(view);
    NSArray<NSView *> *children = view.subviews;
    if ([view isKindOfClass:[NSStackView class]]) children = ((NSStackView *)view).arrangedSubviews;
    if ([view isKindOfClass:[NSScrollView class]]) {
        NSView *doc = ((NSScrollView *)view).documentView;
        children = doc ? @[ doc ] : @[];
    }
    if ([view isKindOfClass:[NSTableView class]]) {
        NSTableView *table = (NSTableView *)view;
        NSMutableArray<NSView *> *cells = [NSMutableArray array];
        for (NSInteger r = 0; r < table.numberOfRows; r++) {
            for (NSInteger c = 0; c < table.numberOfColumns; c++) {
                NSView *cell = [table viewAtColumn:c row:r makeIfNecessary:YES];
                if (cell) [cells addObject:cell];
            }
        }
        children = cells;
    }
    if ([view isKindOfClass:[NSControl class]] && ![view isKindOfClass:[NSTableView class]]) return;
    for (NSView *child in children) Walk(child, visit);
}

- (NSArray<NSString *> *)visibleTexts {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void (^visit)(NSView *) = ^(NSView *view) {
        if (![view isKindOfClass:[NSTextField class]]) return;
        NSString *text = Plain(((NSTextField *)view).stringValue);
        if (text.length) [out addObject:text];
    };
    Walk(_titleLabel, visit);
    Walk(_stepLabel, visit);
    if (_pageView) Walk(_pageView, visit);
    Walk(_footnote, visit);
    return out;
}

- (NSArray<NSButton *> *)visibleButtons {
    NSMutableArray<NSButton *> *out = [NSMutableArray array];
    if (_pageView) {
        Walk(_pageView, ^(NSView *view) {
            if ([view isKindOfClass:[NSButton class]]) [out addObject:(NSButton *)view];
        });
    }
    for (NSButton *button in @[ _leftButton, _backButton, _rightButton ]) {
        if (!button.hidden) [out addObject:button];
    }
    return out;
}

- (NSControl *)controlWithLabel:(NSString *)label {
    NSString *full = [label hasPrefix:Label("")] ? label : Label(StdStr(label));
    __block NSControl *found = nil;
    void (^visit)(NSView *) = ^(NSView *view) {
        if (found == nil && [view isKindOfClass:[NSControl class]] &&
            [view.accessibilityLabel isEqualToString:full]) {
            found = (NSControl *)view;
        }
    };
    if (_pageView) Walk(_pageView, visit);
    for (NSButton *button in @[ _leftButton, _backButton, _rightButton ]) Walk(button, visit);
    return found;
}

- (BOOL)setText:(NSString *)text forLabel:(NSString *)label {
    NSControl *control = [self controlWithLabel:label];
    if ([control isKindOfClass:[NSPopUpButton class]]) {
        NSPopUpButton *popup = (NSPopUpButton *)control;
        if ([popup itemWithTitle:text] == nil) return NO;
        [popup selectItemWithTitle:text];
        [self typeChanged:popup];
        return YES;
    }
    if ([control isKindOfClass:[NSButton class]]) {
        NSButton *button = (NSButton *)control;
        const NSControlStateValue state = [text isEqualToString:@"1"] ? NSControlStateValueOn : NSControlStateValueOff;
        if (button.state != state) {
            button.state = state;
            [button sendAction:button.action to:button.target];
        }
        return YES;
    }
    if ([control isKindOfClass:[NSTextField class]] && ((NSTextField *)control).editable && control.enabled) {
        control.stringValue = text;
        [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification
                                                                 object:control]];
        return YES;
    }
    return NO;
}

@end
