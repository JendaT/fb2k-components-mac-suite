//
//  IntakeSetupSheet.mm
//  foo_jl_intake
//
//  See IntakeSetupSheet.h.
//

#import "IntakeSetupSheet.h"

#include "../Core/IntakeDoctor.h"
#include "../Core/IntakeSetupSpec.h"

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <vector>

using namespace intake;

NSString *const JLIntakeSetupIncomeIntro =
    @"The folders where new downloads arrive. Intake scans them for new releases and, once you approve them, places "
    @"them in your library. Type is a label Intake keeps with each release.";
NSString *const JLIntakeSetupLibraryIntro =
    @"Where finished releases go. Intake expects <library>/[Collection]/<Artist>/<release>.";
NSString *const JLIntakeSetupMapsOnlyLibraryIntro = @"The library folders to build the maps from.";
NSString *const JLIntakeSetupLibraryHint = @"Releases go here (music.hq in the rules).";
NSString *const JLIntakeSetupHiresHint =
    @"Hi-res releases go here (music.uhq). With Same as library they go to the library folder.";
NSString *const JLIntakeSetupJournalIntro = @"Intake writes a line to the journal for every release it places. The "
                                            @"file is created at the first placement.";
NSString *const JLIntakeSetupJournalHint = @"Default: next to the library, in music.meta.";
NSString *const JLIntakeSetupRulesHint = @"Intake keeps its rules here and uses this folder from now on.";
NSString *const JLIntakeSetupLayoutText =
    @"Intake expects <library>/[Collection]/<Artist>/<release>. Top-level folders:";
NSString *const JLIntakeSetupReadingText = @"Reading…";

NSString *JLIntakeSetupLabel(NSString *name) {
    return [@"Intake setup " stringByAppendingString:name];
}

namespace {

constexpr CGFloat kContentWidth = 560;
constexpr CGFloat kContentHeight = 440;
constexpr CGFloat kMargin = 20;
constexpr CGFloat kBodyWidth = kContentWidth - 2 * kMargin;  // 520
constexpr CGFloat kDocInset = 6;      // inside a page's scroll view
constexpr CGFloat kButtonGap = 12;    // between Back and the default button
constexpr CGFloat kMinButtonWidth = 86;
constexpr CGFloat kIconSize = 16;
constexpr CGFloat kTableMinHeight = 96;
// A row's hugging: above its views' alignment (260) and the page's
// stretching views (1), below their compression resistance (750).
constexpr NSLayoutPriority kRowHugging = 500;

NSString *NSStr(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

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

NSString *Joined(const std::vector<std::string> &lines) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (const std::string &line : lines) [out addObject:NSStr(line)];
    return [out componentsJoinedByString:@"\n"];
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
    return std::floor(size.width) - 2 * kDocInset;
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

// Sets a label's text (and its visibility) only when it changes.
void SetText(NSTextField *label, NSString *text, BOOL hideWhenEmpty = YES) {
    if (label == nil) return;
    if (![label.stringValue isEqualToString:text]) label.stringValue = text;
    if (hideWhenEmpty) {
        const BOOL hidden = text.length == 0;
        if (label.hidden != hidden) label.hidden = hidden;
    }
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

NSProgressIndicator *Spinner(NSString *label) {
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.controlSize = NSControlSizeSmall;
    spinner.displayedWhenStopped = NO;
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    spinner.accessibilityLabel = JLIntakeSetupLabel(label);
    [spinner.widthAnchor constraintEqualToConstant:16].active = YES;
    [spinner.heightAnchor constraintEqualToConstant:16].active = YES;
    return spinner;
}

void SetSpinning(NSProgressIndicator *spinner, bool on) {
    if (spinner == nil) return;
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
    row.spacing = 8;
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
    row.spacing = 8;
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

bool SameIncome(const std::vector<SetupIncome> &a, const std::vector<SetupIncome> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].name != b[i].name || a[i].path != b[i].path || a[i].sourceType != b[i].sourceType) return false;
    }
    return true;
}

bool SameFindings(const std::vector<DoctorFinding> &a, const std::vector<DoctorFinding> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].key != b[i].key || a[i].state != b[i].state || a[i].title != b[i].title ||
            a[i].detail != b[i].detail) {
            return false;
        }
    }
    return true;
}

// What the default button does.
enum class RightAction {
    None,
    Continue,
    Create,
    Build,
    Close,
};

struct Footer {
    NSString *left = nil;  // nil: none
    bool back = false;
    NSString *right = nil;  // nil: none
    RightAction action = RightAction::None;
    bool rightEnabled = true;
};

Footer FooterFor(const SetupModel &m) {
    Footer f;
    const bool back = previousPage(m).has_value();
    switch (m.page) {
        case SetupPage::Checking:
            f.left = @"Cancel";
            f.right = @"Continue";
            f.action = RightAction::Continue;
            f.rightEnabled = false;
            break;
        case SetupPage::CheckFailed:
            f.right = @"Close";
            f.action = RightAction::Close;
            break;
        case SetupPage::Requirements:
        case SetupPage::Income:
        case SetupPage::Library:
        case SetupPage::Journal:
            f.left = @"Cancel";
            f.back = back;
            f.right = m.diskChecking ? @"Checking…" : @"Continue";
            f.action = RightAction::Continue;
            f.rightEnabled = !m.diskChecking && canContinue(m);
            break;
        case SetupPage::Rules:
            if (m.create.phase == CreatePhase::Running) break;  // no button until it ends or reports
            if (m.create.phase == CreatePhase::Reported) {
                f.right = @"Close";
                f.action = RightAction::Close;
                break;
            }
            f.left = @"Cancel";
            f.back = back;
            f.right = @"Create";
            f.action = RightAction::Create;
            f.rightEnabled = canCreate(m);
            break;
        case SetupPage::Maps:
            if (m.build.phase == BuildPhase::Running) {
                f.left = @"Close";
                break;
            }
            if (m.build.phase == BuildPhase::Finished && m.build.result.buttons == MapsButtons::Done) {
                f.right = @"Done";
                f.action = RightAction::Close;
                break;
            }
            f.left = m.mode == SetupMode::Full ? @"Later" : @"Cancel";
            f.back = back && m.mode == SetupMode::MapsOnly;  // Full: the rules are written, no way back
            f.right = @"Build";
            f.action = RightAction::Build;
            f.rightEnabled = canBuild(m);
            break;
        case SetupPage::Done:
            f.right = @"Done";
            f.action = RightAction::Close;
            break;
    }
    return f;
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
    SetupModel _model;
    bool _built;
    SetupPage _page;
    SetupMode _mode;
    RightAction _rightAction;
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
    NSArray<NSView *> *_pageKeys;

    // The page's views (nil when not on the page).
    NSProgressIndicator *_spinner;
    NSTextField *_mainText;       // Checking, CheckFailed, Done; Maps: the Done text
    NSStackView *_findingsStack;  // Requirements
    std::vector<DoctorFinding> _shownFindings;
    NSTextField *_statusText;     // Requirements, Rules (dry-run line), Maps (build line)
    NSView *_statusRow;           // the spinner and _statusText
    NSButton *_checkAgain;
    NSTableView *_incomeTable;
    NSButton *_addButton;
    NSButton *_removeButton;
    std::vector<SetupIncome> _income;
    NSTextField *_problems;       // Income (rows), Rules (rules folder), Journal
    NSTextField *_libraryField;
    NSButton *_libraryBrowse;
    NSTextField *_libraryProblems;
    NSButton *_sameAsLibrary;
    NSTextField *_hiresField;
    NSButton *_hiresBrowse;
    NSTextField *_hiresProblems;
    NSTextField *_journalField;
    NSButton *_journalChoose;
    NSTextField *_rulesField;
    NSButton *_rulesBrowse;
    NSTextField *_summary;
    NSTextField *_errorLines;
    NSTextField *_createSentence;
    NSTextField *_layoutLines;
    NSButton *_reportButton;
    std::string _reportPath;
}

+ (NSString *)titleForPage:(SetupPage)page mode:(SetupMode)mode {
    switch (page) {
        case SetupPage::Checking:
        case SetupPage::CheckFailed: return mode == SetupMode::Full ? @"Set Up Intake" : @"Build Collection Maps";
        case SetupPage::Requirements: return @"Requirements";
        case SetupPage::Income: return @"Income folders";
        case SetupPage::Library: return @"Library";
        case SetupPage::Journal: return @"Journal";
        case SetupPage::Rules: return @"Rules folder";
        case SetupPage::Maps: return @"Collection maps";
        case SetupPage::Done: return @"Done";
    }
    return @"Set Up Intake";
}

- (instancetype)init {
    JLIntakeSetupWindow *window =
        [[JLIntakeSetupWindow alloc] initWithContentRect:NSMakeRect(0, 0, kContentWidth, kContentHeight)
                                               styleMask:NSWindowStyleMaskTitled
                                                 backing:NSBackingStoreBuffered
                                                   defer:YES];
    window.title = @"Set Up Intake";
    window.releasedWhenClosed = NO;
    window.autorecalculatesKeyViewLoop = NO;
    self = [super initWithWindow:window];
    if (self) {
        _clock = [^double { return CFAbsoluteTimeGetCurrent(); } copy];
        _reveal = [^(NSString *path) {
            [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:path] ]];
        } copy];
        __weak JLIntakeSetupSheet *weakSelf = self;
        window.escape = ^{
            [weakSelf escapePressed];
        };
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

    _titleLabel = OneLineLabel(@"", 15, [NSColor labelColor]);
    _titleLabel.font = [NSFont boldSystemFontOfSize:15];
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    _stepLabel = OneLineLabel(@"", 12, [NSColor secondaryLabelColor]);
    [_stepLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    _leftButton = [self footerButton:@selector(leftPressed:)];
    _leftButton.keyEquivalent = @"\e";
    _backButton = [self footerButton:@selector(backPressed:)];
    _backButton.title = @"Back";
    _backButton.accessibilityLabel = JLIntakeSetupLabel(@"Back");
    _rightButton = [self footerButton:@selector(rightPressed:)];
    _rightButton.keyEquivalent = @"\r";

    _footnote = WrapLabel(NSStr(kMapsLaterText), 11, [NSColor secondaryLabelColor], kBodyWidth);
    _footnote.hidden = YES;

    _pageContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    _pageContainer.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView *view in @[ _titleLabel, _stepLabel, _pageContainer, _leftButton, _backButton, _rightButton, _footnote ]) {
        [content addSubview:view];
    }
    _buttonsAtBottom = [_leftButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-18];
    _buttonsAboveFootnote = [_leftButton.bottomAnchor constraintEqualToAnchor:_footnote.topAnchor constant:-10];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_titleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [_stepLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [_stepLabel.firstBaselineAnchor constraintEqualToAnchor:_titleLabel.firstBaselineAnchor],
        [_stepLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:12],

        [_pageContainer.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:14],
        [_pageContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_pageContainer.widthAnchor constraintEqualToConstant:kBodyWidth],
        [_pageContainer.bottomAnchor constraintEqualToAnchor:_rightButton.topAnchor constant:-16],

        [_leftButton.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        _buttonsAtBottom,
        [_rightButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [_rightButton.centerYAnchor constraintEqualToAnchor:_leftButton.centerYAnchor],
        [_backButton.trailingAnchor constraintEqualToAnchor:_rightButton.leadingAnchor constant:-kButtonGap],
        [_backButton.centerYAnchor constraintEqualToAnchor:_leftButton.centerYAnchor],

        [_footnote.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [_footnote.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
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
                                                                      [strongSelf.delegate setupSheetClose:strongSelf];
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
    _model = model;
    if (!_built || model.page != _page || model.mode != _mode) [self buildPage];
    [self updateHeader];
    [self updatePage];
    [self updateFooter];
}

- (void)updateHeader {
    SetText(_titleLabel, [JLIntakeSetupSheet titleForPage:_model.page mode:_model.mode], NO);
    const int step = setupStepNumber(_model);
    const size_t steps = setupSteps(_model).size();
    SetText(_stepLabel, step > 0 ? [NSString stringWithFormat:@"Step %d of %zu", step, steps] : @"");
}

- (void)setFooterButton:(NSButton *)button title:(NSString *)title enabled:(bool)enabled key:(NSString *)key {
    button.hidden = title == nil;
    // A hidden button keeps no key equivalent: Return and Escape go to the
    // buttons shown.
    button.keyEquivalent = title == nil ? @"" : key;
    if (title == nil) return;
    if (![button.title isEqualToString:title]) button.title = title;
    NSString *name = [title stringByReplacingOccurrencesOfString:@"…" withString:@""];
    button.accessibilityLabel = JLIntakeSetupLabel(name);
    button.enabled = enabled;
}

- (void)updateFooter {
    const Footer f = FooterFor(_model);
    [self setFooterButton:_leftButton title:f.left enabled:true key:@"\e"];
    _backButton.hidden = !f.back;
    [self setFooterButton:_rightButton title:f.right enabled:f.rightEnabled key:@"\r"];
    _rightAction = f.right ? f.action : RightAction::None;
    const BOOL footnote = _model.page == SetupPage::Maps;
    if (_footnote.hidden == footnote) {
        _footnote.hidden = !footnote;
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
    _incomeTable.dataSource = nil;
    _incomeTable.delegate = nil;
    [_pageView removeFromSuperview];
    _pageView = nil;
    _spinner = nil;
    _mainText = nil;
    _findingsStack = nil;
    _shownFindings.clear();
    _statusText = nil;
    _statusRow = nil;
    _checkAgain = nil;
    _incomeTable = nil;
    _addButton = nil;
    _removeButton = nil;
    _income.clear();
    _problems = nil;
    _libraryField = nil;
    _libraryBrowse = nil;
    _libraryProblems = nil;
    _sameAsLibrary = nil;
    _hiresField = nil;
    _hiresBrowse = nil;
    _hiresProblems = nil;
    _journalField = nil;
    _journalChoose = nil;
    _rulesField = nil;
    _rulesBrowse = nil;
    _summary = nil;
    _errorLines = nil;
    _createSentence = nil;
    _layoutLines = nil;
    _reportButton = nil;
    _reportPath.clear();
    _pageKeys = @[];
}

- (void)buildPage {
    [self clearPage];
    _built = true;
    _page = _model.page;
    _mode = _model.mode;

    NSStackView *stack = VStack();
    switch (_page) {
        case SetupPage::Checking: [self buildChecking:stack]; break;
        case SetupPage::CheckFailed: [self buildTextPage:stack]; break;
        case SetupPage::Requirements: [self buildRequirements:stack]; break;
        case SetupPage::Income: [self buildIncome:stack]; break;
        case SetupPage::Library: [self buildLibrary:stack]; break;
        case SetupPage::Journal: [self buildJournal:stack]; break;
        case SetupPage::Rules: [self buildRules:stack]; break;
        case SetupPage::Maps: [self buildMaps:stack]; break;
        case SetupPage::Done: [self buildTextPage:stack]; break;
    }
    _pageView = stack;
    [_pageContainer addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:_pageContainer.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:_pageContainer.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:_pageContainer.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:_pageContainer.bottomAnchor],
    ]];
    [self linkKeyViews];
}

// The page's controls, then the footer's, in a loop; the first field (else
// the default button) takes the focus.
- (void)linkKeyViews {
    NSMutableArray<NSView *> *order = [NSMutableArray arrayWithArray:_pageKeys ?: @[]];
    [order addObjectsFromArray:@[ _leftButton, _backButton, _rightButton ]];
    for (NSUInteger i = 0; i < order.count; i++) order[i].nextKeyView = order[(i + 1) % order.count];
    _keyOrder = [order copy];
    NSView *first = nil;
    for (NSView *view in _pageKeys) {
        if ([view isKindOfClass:[NSTextField class]] || [view isKindOfClass:[NSTableView class]]) {
            first = view;
            break;
        }
    }
    self.window.initialFirstResponder = first ?: _rightButton;
    [self.window makeFirstResponder:first];
}

- (NSTextField *)pathField:(NSString *)name {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    field.usesSingleLineMode = YES;
    field.font = [NSFont systemFontOfSize:13];
    field.delegate = self;
    field.accessibilityLabel = JLIntakeSetupLabel(name);
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

- (NSButton *)pageButton:(NSString *)title label:(NSString *)name action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.accessibilityLabel = JLIntakeSetupLabel(name);
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    return button;
}

// A field with its button to the right, as wide as the page.
- (NSStackView *)fieldRow:(NSTextField *)field button:(NSButton *)button {
    NSStackView *row = HStack(@[ field, button ], NSLayoutAttributeCenterY);
    [row.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    return row;
}

- (NSTextField *)problemLabel:(CGFloat)width {
    NSTextField *label = WrapLabel(@"", 11, [NSColor systemRedColor], width);
    label.selectable = YES;
    label.hidden = YES;
    return label;
}

// A scroll view as wide as the page that takes the height left, holding a
// vertical stack (returned in `inner`).
- (NSScrollView *)pageScroll:(NSStackView *__strong *)inner label:(NSString *)name {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kBodyWidth, 120)];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.accessibilityLabel = JLIntakeSetupLabel(name);
    [scroll.widthAnchor constraintEqualToConstant:kBodyWidth].active = YES;
    NSLayoutConstraint *min = [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:60];
    min.active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [scroll setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationVertical];

    JLIntakeSetupDocView *doc = [[JLIntakeSetupDocView alloc] initWithFrame:NSZeroRect];
    doc.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = doc;
    NSClipView *clip = scroll.contentView;
    NSStackView *stack = VStack();
    stack.spacing = 6;
    [doc addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [doc.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [doc.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [doc.topAnchor constraintEqualToAnchor:clip.topAnchor],
        [stack.topAnchor constraintEqualToAnchor:doc.topAnchor constant:kDocInset],
        [stack.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:kDocInset],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:doc.trailingAnchor constant:-kDocInset],
        [stack.bottomAnchor constraintEqualToAnchor:doc.bottomAnchor constant:-kDocInset],
    ]];
    *inner = stack;
    return scroll;
}

- (void)buildChecking:(NSStackView *)stack {
    _spinner = Spinner(@"Checking");
    NSTextField *text = OneLineLabel(NSStr(kSetupCheckingText), 13, [NSColor labelColor]);
    NSStackView *row = HStack(@[ _spinner, text ], NSLayoutAttributeCenterY);
    Add(stack, row, 0);
    Add(stack, Spacer(), 0);
    SetSpinning(_spinner, true);
}

// CheckFailed and Done: one text.
- (void)buildTextPage:(NSStackView *)stack {
    _mainText = WrapLabel(@"", 13, [NSColor labelColor], kBodyWidth);
    _mainText.selectable = YES;
    Add(stack, _mainText, 0);
    Add(stack, Spacer(), 0);
}

- (void)buildRequirements:(NSStackView *)stack {
    Add(stack, WrapLabel(NSStr(kDoctorIntroText), 13, [NSColor labelColor], kBodyWidth), 10);
    NSStackView *inner = nil;
    NSScrollView *scroll = [self pageScroll:&inner label:@"Requirements"];
    _findingsStack = inner;
    _findingsStack.spacing = 8;
    Add(stack, scroll, 8);
    _spinner = Spinner(@"Checking the requirements");
    _statusText = WrapLabel(@"", 11, [NSColor secondaryLabelColor], kBodyWidth - 16 - 8 - 120 - 8);
    _statusText.selectable = YES;
    _checkAgain = [self pageButton:@"Check Again" label:@"Check Again" action:@selector(checkAgainPressed:)];
    NSStackView *row = GravityRow(@[ _spinner, _statusText ], @[ _checkAgain ], kBodyWidth);
    _statusRow = row;
    Add(stack, row, 0);
    _pageKeys = @[ _checkAgain ];
}

- (NSView *)findingRow:(const DoctorFinding &)finding width:(CGFloat)width {
    NSString *symbol = @"checkmark.circle.fill";
    NSColor *tint = [NSColor systemGreenColor];
    switch (finding.state) {
        case DoctorState::Found: break;
        case DoctorState::Missing:
        case DoctorState::Problem:
            symbol = @"exclamationmark.triangle.fill";
            tint = [NSColor systemOrangeColor];
            break;
        case DoctorState::Info:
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
    [icon.widthAnchor constraintEqualToConstant:kIconSize].active = YES;
    [icon.heightAnchor constraintEqualToConstant:kIconSize].active = YES;

    const CGFloat textWidth = width - kIconSize - 8;
    NSTextField *title = OneLineLabel(NSStr(finding.title), 13, [NSColor labelColor]);
    [title.widthAnchor constraintLessThanOrEqualToConstant:textWidth].active = YES;
    NSTextField *detail = WrapLabel(NSStr(finding.detail), 11, [NSColor secondaryLabelColor], textWidth);
    detail.selectable = YES;
    NSStackView *texts = VStack();
    texts.spacing = 1;
    Add(texts, title, 1);
    Add(texts, detail, 0);
    NSStackView *row = HStack(@[ icon, texts ], NSLayoutAttributeTop);
    return row;
}

- (void)buildIncome:(NSStackView *)stack {
    Add(stack, WrapLabel(JLIntakeSetupIncomeIntro, 13, [NSColor labelColor], kBodyWidth), 10);

    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.rowHeight = 24;
    table.style = NSTableViewStylePlain;
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsMultipleSelection = YES;
    table.allowsEmptySelection = YES;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.accessibilityLabel = JLIntakeSetupLabel(@"Income folders");
    // With the cells' spacing (17 each), under the width left by a legacy
    // scroller (503); the last column takes what is left over.
    NSArray *columns = @[ @[ @"name", @"Name", @100 ], @[ @"path", @"Folder", @256 ], @[ @"type", @"Type", @92 ] ];
    for (NSArray *spec in columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[0]];
        column.title = spec[1];
        column.width = [spec[2] doubleValue];
        column.minWidth = 60;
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
    _incomeTable = table;
    _income = _model.spec.income;
    table.dataSource = self;
    table.delegate = self;
    Add(stack, scroll, 6);

    _addButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameAddTemplate]
                                    target:self
                                    action:@selector(addPressed:)];
    _addButton.bezelStyle = NSBezelStyleSmallSquare;
    _addButton.accessibilityLabel = JLIntakeSetupLabel(@"Add income folders");
    _removeButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameRemoveTemplate]
                                       target:self
                                       action:@selector(removePressed:)];
    _removeButton.bezelStyle = NSBezelStyleSmallSquare;
    _removeButton.accessibilityLabel = JLIntakeSetupLabel(@"Remove income folders");
    _removeButton.enabled = NO;
    for (NSButton *b in @[ _addButton, _removeButton ]) {
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [b.widthAnchor constraintEqualToConstant:24].active = YES;
        [b.heightAnchor constraintEqualToConstant:22].active = YES;
    }
    NSStackView *buttons = HStack(@[ _addButton, _removeButton ], NSLayoutAttributeCenterY);
    buttons.spacing = 0;
    Add(stack, buttons, 6);

    _problems = [self problemLabel:kBodyWidth];
    Add(stack, _problems, 0);
    [table reloadData];
    _pageKeys = @[ table, _addButton, _removeButton ];
}

- (void)buildLibrary:(NSStackView *)stack {
    NSString *intro = _mode == SetupMode::MapsOnly ? JLIntakeSetupMapsOnlyLibraryIntro : Unbroken(JLIntakeSetupLibraryIntro);
    Add(stack, WrapLabel(intro, 13, [NSColor labelColor], kBodyWidth), 12);

    Add(stack, OneLineLabel(@"Library folder", 13, [NSColor labelColor]), 4);
    _libraryField = [self pathField:@"Library folder"];
    _libraryField.placeholderString = @"/Volumes/music/music.hq";
    _libraryBrowse = [self pageButton:@"Browse…" label:@"Choose library folder" action:@selector(browseLibrary:)];
    Add(stack, [self fieldRow:_libraryField button:_libraryBrowse], 4);
    Add(stack, WrapLabel(JLIntakeSetupLibraryHint, 11, [NSColor secondaryLabelColor], kBodyWidth), 2);
    _libraryProblems = [self problemLabel:kBodyWidth];
    Add(stack, _libraryProblems, 14);

    Add(stack, OneLineLabel(@"Hi-res library folder", 13, [NSColor labelColor]), 4);
    _hiresField = [self pathField:@"Hi-res library folder"];
    _hiresBrowse = [self pageButton:@"Browse…" label:@"Choose hi-res library folder" action:@selector(browseHires:)];
    Add(stack, [self fieldRow:_hiresField button:_hiresBrowse], 4);
    _sameAsLibrary = [NSButton checkboxWithTitle:@"Same as library" target:self action:@selector(sameAsLibraryChanged:)];
    _sameAsLibrary.accessibilityLabel = JLIntakeSetupLabel(@"Same as library");
    Add(stack, _sameAsLibrary, 2);
    Add(stack, WrapLabel(JLIntakeSetupHiresHint, 11, [NSColor secondaryLabelColor], kBodyWidth), 2);
    _hiresProblems = [self problemLabel:kBodyWidth];
    Add(stack, _hiresProblems, 0);
    Add(stack, Spacer(), 0);

    _libraryField.stringValue = NSStr(_model.spec.library);
    const bool same = _model.spec.hiresLibrary.empty();
    _sameAsLibrary.state = same ? NSControlStateValueOn : NSControlStateValueOff;
    _hiresField.stringValue = NSStr(_model.spec.hiresLibrary);
    [self applySameAsLibrary];
    _pageKeys = @[ _libraryField, _libraryBrowse, _hiresField, _hiresBrowse, _sameAsLibrary ];
}

- (void)applySameAsLibrary {
    const BOOL same = _sameAsLibrary.state == NSControlStateValueOn;
    _hiresField.enabled = !same;
    _hiresBrowse.enabled = !same;
    _hiresField.placeholderString = same ? @"Same as library" : @"/Volumes/music/music.uhq";
}

- (void)buildJournal:(NSStackView *)stack {
    Add(stack, WrapLabel(JLIntakeSetupJournalIntro, 13, [NSColor labelColor], kBodyWidth), 12);
    Add(stack, OneLineLabel(@"Journal file", 13, [NSColor labelColor]), 4);
    _journalField = [self pathField:@"Journal file"];
    _journalChoose = [self pageButton:@"Choose Folder…" label:@"Choose journal folder" action:@selector(chooseJournalFolder:)];
    Add(stack, [self fieldRow:_journalField button:_journalChoose], 4);
    Add(stack, WrapLabel(JLIntakeSetupJournalHint, 11, [NSColor secondaryLabelColor], kBodyWidth), 2);
    _problems = [self problemLabel:kBodyWidth];
    Add(stack, _problems, 0);
    Add(stack, Spacer(), 0);
    _journalField.stringValue = NSStr(_model.spec.journalPath);
    _pageKeys = @[ _journalField, _journalChoose ];
}

- (void)buildRules:(NSStackView *)stack {
    Add(stack, OneLineLabel(@"Rules folder", 13, [NSColor labelColor]), 4);
    _rulesField = [self pathField:@"Rules folder"];
    _rulesBrowse = [self pageButton:@"Browse…" label:@"Choose rules folder" action:@selector(browseRules:)];
    Add(stack, [self fieldRow:_rulesField button:_rulesBrowse], 4);
    Add(stack, WrapLabel(JLIntakeSetupRulesHint, 11, [NSColor secondaryLabelColor], kBodyWidth), 2);
    _problems = [self problemLabel:kBodyWidth];
    Add(stack, _problems, 8);

    NSStackView *inner = nil;
    NSScrollView *scroll = [self pageScroll:&inner label:@"Summary"];
    const CGFloat wrap = DocWrapWidth();
    _summary = WrapLabel(@"", 12, [NSColor labelColor], wrap);
    _summary.selectable = YES;
    Add(inner, _summary, 10);
    _spinner = Spinner(@"Checking the setup");
    _statusText = WrapLabel(@"", 12, [NSColor labelColor], wrap - 16 - 8);
    _statusText.selectable = YES;
    NSStackView *statusRow = HStack(@[ _spinner, _statusText ], NSLayoutAttributeTop);
    _statusRow = statusRow;
    Add(inner, statusRow, 6);
    _errorLines = WrapLabel(@"", 12, [NSColor systemRedColor], wrap);
    _errorLines.selectable = YES;
    Add(inner, _errorLines, 6);
    _checkAgain = [self pageButton:@"Check Again" label:@"Check Again" action:@selector(checkAgainPressed:)];
    Add(inner, _checkAgain, 0);
    Add(stack, scroll, 10);

    _createSentence = WrapLabel(@"", 12, [NSColor labelColor], kBodyWidth);
    Add(stack, _createSentence, 0);

    _rulesField.stringValue = NSStr(_model.rulesDir);
    _pageKeys = @[ _rulesField, _rulesBrowse, _checkAgain ];
}

- (void)buildMaps:(NSStackView *)stack {
    _mainText = WrapLabel(@"", 12, [NSColor labelColor], kBodyWidth);
    _mainText.selectable = YES;
    _mainText.hidden = YES;
    Add(stack, _mainText, 10);
    Add(stack, WrapLabel(NSStr(kMapsIntroText), 13, [NSColor labelColor], kBodyWidth), 10);

    NSStackView *inner = nil;
    NSScrollView *scroll = [self pageScroll:&inner label:@"Library layout"];
    const CGFloat wrap = DocWrapWidth();
    Add(inner, WrapLabel(Unbroken(JLIntakeSetupLayoutText), 12, [NSColor labelColor], wrap), 4);
    _layoutLines = WrapLabel(@"", 11, [NSColor secondaryLabelColor], wrap);
    _layoutLines.selectable = YES;
    Add(inner, _layoutLines, 12);
    _spinner = Spinner(@"Building collection maps");
    _statusText = WrapLabel(@"", 12, [NSColor labelColor], wrap - 16 - 8);
    _statusText.selectable = YES;
    _statusRow = HStack(@[ _spinner, _statusText ], NSLayoutAttributeTop);
    Add(inner, _statusRow, 6);
    _reportButton = [self pageButton:@"Show in Finder"
                               label:@"Show name variants in Finder"
                              action:@selector(showReport:)];
    _reportButton.hidden = YES;
    Add(inner, _reportButton, 0);
    Add(stack, scroll, 0);
    _pageKeys = @[ _reportButton ];
}

#pragma mark - Updating a page

- (void)updatePage {
    switch (_page) {
        case SetupPage::Checking: break;
        case SetupPage::CheckFailed: SetText(_mainText, NSStr(_model.checkFailedText), NO); break;
        case SetupPage::Requirements: [self updateRequirements]; break;
        case SetupPage::Income: [self updateIncome]; break;
        case SetupPage::Library: [self updateLibrary]; break;
        case SetupPage::Journal: [self updateJournal]; break;
        case SetupPage::Rules: [self updateRules]; break;
        case SetupPage::Maps: [self updateMaps]; break;
        case SetupPage::Done:
            SetText(_mainText,
                    NSStr(setupDoneText(_model.create.folder, _model.autoScanOn, _model.create.turnedOnBundled,
                                        _model.create.mapsKept)),
                    NO);
            break;
    }
}

- (void)updateRequirements {
    const SetupModel &m = _model;
    if (!SameFindings(m.findings, _shownFindings)) {
        _shownFindings = m.findings;
        for (NSView *view in [_findingsStack.arrangedSubviews copy]) {
            [_findingsStack removeArrangedSubview:view];
            [view removeFromSuperview];
        }
        const CGFloat wrap = DocWrapWidth();
        for (const DoctorFinding &finding : m.findings) {
            [_findingsStack addArrangedSubview:[self findingRow:finding width:wrap]];
        }
    }
    SetSpinning(_spinner, m.doctorRunning);
    NSString *status = @"";
    _statusText.textColor = [NSColor secondaryLabelColor];
    if (m.doctorRunning) {
        status = NSStr(kDoctorRunningText);
    } else if (!m.doctorError.empty()) {
        status = NSStr(doctorFailedSheetText(m.doctorError));
        _statusText.textColor = [NSColor systemRedColor];
    }
    SetText(_statusText, status);
    _checkAgain.enabled = !m.doctorRunning;
}

// `lines` under a field: shown once the field holds text.
- (void)showProblems:(const std::vector<SetupProblem> &)problems
               field:(SetupField)field
                  in:(NSTextField *)label
               typed:(NSString *)typed {
    std::vector<std::string> lines;
    if (typed.length > 0 && !cleanTypedPath(StdStr(typed)).empty()) {
        for (const SetupProblem &p : problems) {
            if (p.field == field) lines.push_back(setupProblemLine(p));
        }
    }
    SetText(label, Joined(lines));
}

- (std::vector<SetupProblem>)problemsOnPage {
    std::vector<SetupProblem> all = pageProblems(_model);
    all.insert(all.end(), _model.diskProblems.begin(), _model.diskProblems.end());
    return all;
}

- (void)updateIncome {
    if (!SameIncome(_model.spec.income, _income)) {
        _income = _model.spec.income;
        NSResponder *responder = self.window.firstResponder;
        const BOOL editing = [responder isKindOfClass:[NSText class]] &&
                             [((NSText *)responder).delegate isKindOfClass:[NSView class]] &&
                             [(NSView *)((NSText *)responder).delegate isDescendantOf:_incomeTable];
        if (!editing) [_incomeTable reloadData];
    }
    const std::vector<SetupProblem> problems = [self problemsOnPage];
    std::vector<std::string> lines;
    bool onlyNoIncome = true;
    for (const SetupProblem &p : problems) {
        if (p.field != SetupField::Income) continue;
        lines.push_back(setupProblemLine(p));
        if (p.text != kSetupNoIncomeText) onlyNoIncome = false;
    }
    _problems.textColor = onlyNoIncome ? [NSColor secondaryLabelColor] : [NSColor systemRedColor];
    SetText(_problems, Joined(lines));
    _removeButton.enabled = _incomeTable.selectedRowIndexes.count > 0;
}

- (void)updateLibrary {
    const std::vector<SetupProblem> problems = [self problemsOnPage];
    [self showProblems:problems field:SetupField::Library in:_libraryProblems typed:_libraryField.stringValue];
    const BOOL same = _sameAsLibrary.state == NSControlStateValueOn;
    [self showProblems:problems
                 field:SetupField::HiresLibrary
                    in:_hiresProblems
                 typed:same ? @"" : _hiresField.stringValue];
}

- (void)updateJournal {
    [self showProblems:[self problemsOnPage] field:SetupField::Journal in:_problems typed:_journalField.stringValue];
}

- (NSAttributedString *)summaryText {
    const SetupSpec &s = _model.spec;
    NSDictionary *name = @{
        NSFontAttributeName : [NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName : [NSColor secondaryLabelColor],
    };
    NSDictionary *value = @{
        NSFontAttributeName : [NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName : [NSColor labelColor],
    };
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    auto add = [&](NSString *text, NSDictionary *attrs) {
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:attrs]];
    };
    add(@"Income folders:", name);
    for (const SetupIncome &income : s.income) {
        add(@"\n", value);
        add([NSString stringWithFormat:@"%@ (%@): ", NSStr(income.name), NSStr(income.sourceType)], name);
        add(NSStr(cleanTypedPath(income.path)), value);
    }
    add(@"\nLibrary: ", name);
    add(NSStr(cleanTypedPath(s.library)), value);
    add(@"\nHi-res library: ", name);
    add(s.hiresLibrary.empty() ? @"Same as library" : NSStr(cleanTypedPath(s.hiresLibrary)), value);
    add(@"\nJournal: ", name);
    add(NSStr(cleanTypedPath(s.journalPath)), value);
    return out;
}

- (void)updateRules {
    const SetupModel &m = _model;
    const DryRunState &d = m.dryRun;
    const CreateState &c = m.create;
    const bool problems = !pageProblems(m).empty();
    const bool current = !d.resultKey.empty() && d.resultKey == dryRunKey(m.spec, m.rulesDir);
    const bool creating = c.phase == CreatePhase::Running || c.phase == CreatePhase::Reported;

    [self showProblems:[self problemsOnPage] field:SetupField::Rules in:_problems typed:_rulesField.stringValue];
    NSAttributedString *summary = [self summaryText];
    if (![_summary.attributedStringValue isEqualToAttributedString:summary]) _summary.attributedStringValue = summary;

    bool spinning = false;
    NSString *status = @"";
    if (c.phase == CreatePhase::Running) {
        spinning = true;
        status = NSStr(kCreateRunningText);
    } else if (c.phase == CreatePhase::Reported) {
        status = NSStr(kInitSlowText);
    } else if (problems) {
        status = @"";
    } else if (d.running) {
        spinning = true;
        status = NSStr(d.slow ? kDryRunSlowText : kDryRunRunningText);
    } else if (current && d.resultOk) {
        status = NSStr(dryRunOkText(d.result, m.rulesDir));
    } else if (!current && c.phase != CreatePhase::Failed) {
        // The dry run 0.5 s after the last edit. A failed Create schedules
        // none: its error lines show and Check Again runs the next one.
        spinning = true;
        status = NSStr(kDryRunRunningText);
    }
    SetSpinning(_spinner, spinning);
    SetText(_statusText, status);
    _statusRow.hidden = status.length == 0;

    std::vector<std::string> errors;
    const bool laneBusy = c.phase == CreatePhase::Idle && !c.errorLines.empty();
    const bool initFailed = c.phase == CreatePhase::Failed && !(current && !d.running);
    if (laneBusy || initFailed) errors = c.errorLines;
    if (!creating && !problems && current && !d.running && !d.resultOk) {
        errors.insert(errors.end(), d.errorLines.begin(), d.errorLines.end());
    }
    SetText(_errorLines, Joined(errors));

    _checkAgain.hidden = creating;
    _checkAgain.enabled = !d.running && !problems;
    _rulesField.enabled = !creating;
    _rulesBrowse.enabled = !creating;
    SetText(_createSentence, NSStr(setupCreateSentence(m.autoScanOn)));
}

- (void)updateMaps {
    const SetupModel &m = _model;
    const BuildState &b = m.build;
    NSString *done = @"";
    if (m.mode == SetupMode::Full && m.create.phase == CreatePhase::Done) {
        done = NSStr(setupDoneText(m.create.folder, m.autoScanOn, m.create.turnedOnBundled, m.create.mapsKept));
    }
    SetText(_mainText, done);
    SetText(_layoutLines, b.layoutReading || b.layoutLines.empty() ? JLIntakeSetupReadingText : Joined(b.layoutLines), NO);

    bool spinning = false;
    NSString *status = @"";
    NSColor *color = [NSColor labelColor];
    std::string report;
    switch (b.phase) {
        case BuildPhase::Running:
            spinning = true;
            status = NSStr(buildRunningText(b.startedAt, self.clock()));
            break;
        case BuildPhase::Finished:
            status = NSStr(b.result.text);
            if (b.result.buttons == MapsButtons::LaterBuild) color = [NSColor systemRedColor];
            report = b.result.reportPath;
            break;
        case BuildPhase::Idle: {
            if (!b.blocker.empty()) {
                status = NSStr(buildBlockedText(b.blocker));
                color = [NSColor systemOrangeColor];
            } else if (m.mode == SetupMode::MapsOnly) {
                std::vector<std::string> lines;
                for (const SetupProblem &p : pageProblems(m)) lines.push_back(setupProblemLine(p));
                status = Joined(lines);
                color = [NSColor systemRedColor];
            }
            break;
        }
    }
    SetSpinning(_spinner, spinning);
    _statusText.textColor = color;
    SetText(_statusText, status);
    _statusRow.hidden = status.length == 0;
    _reportPath = report;
    _reportButton.hidden = report.empty();
}

#pragma mark - Actions

- (std::optional<SetupSpec>)specFromPage {
    SetupSpec spec = _model.spec;
    switch (_page) {
        case SetupPage::Income: spec.income = _income; break;
        case SetupPage::Library:
            spec.library = StdStr(_libraryField.stringValue);
            spec.hiresLibrary =
                _sameAsLibrary.state == NSControlStateValueOn ? std::string() : StdStr(_hiresField.stringValue);
            break;
        default: return std::nullopt;
    }
    return spec;
}

- (void)reportSpec {
    if (std::optional<SetupSpec> spec = [self specFromPage]) [self.delegate setupSheet:self changedSpec:*spec];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (field == _libraryField || field == _hiresField) {
        [self reportSpec];
    } else if (field == _journalField) {
        [self.delegate setupSheet:self changedJournal:StdStr(field.stringValue)];
    } else if (field == _rulesField) {
        [self.delegate setupSheet:self changedRulesDir:StdStr(field.stringValue)];
    } else if (_incomeTable != nil && [field isDescendantOf:_incomeTable]) {
        const NSInteger row = [_incomeTable rowForView:field];
        const NSInteger column = [_incomeTable columnForView:field];
        if (row < 0 || static_cast<size_t>(row) >= _income.size() || column < 0) return;
        NSString *identifier = _incomeTable.tableColumns[static_cast<NSUInteger>(column)].identifier;
        SetupIncome &income = _income[static_cast<size_t>(row)];
        if ([identifier isEqualToString:@"name"]) {
            income.name = StdStr(field.stringValue);
        } else if ([identifier isEqualToString:@"path"]) {
            income.path = StdStr(field.stringValue);
            field.toolTip = field.stringValue;
        }
        [self reportSpec];
    }
}

- (void)leftPressed:(id)sender {
    [self.delegate setupSheetClose:self];
}

- (void)backPressed:(id)sender {
    [self.window makeFirstResponder:nil];
    [self.delegate setupSheetBack:self];
}

- (void)rightPressed:(id)sender {
    // Hand an edit in progress over first (its text already went out with
    // each keystroke; this ends the field editor).
    if (_rightAction != RightAction::Close) [self.window makeFirstResponder:nil];
    switch (_rightAction) {
        case RightAction::None: break;
        case RightAction::Continue: [self.delegate setupSheetContinue:self]; break;
        case RightAction::Create: [self.delegate setupSheetCreate:self]; break;
        case RightAction::Build: [self.delegate setupSheetBuild:self]; break;
        case RightAction::Close: [self.delegate setupSheetClose:self]; break;
    }
}

- (void)escapePressed {
    if (!_leftButton.hidden && _leftButton.enabled) {
        [_leftButton performClick:nil];
    } else if (!_rightButton.hidden && _rightButton.enabled && _rightAction == RightAction::Close) {
        [_rightButton performClick:nil];
    }
}

- (void)checkAgainPressed:(id)sender {
    [self.delegate setupSheetCheckAgain:self];
}

- (void)showReport:(id)sender {
    if (!_reportPath.empty() && self.reveal) self.reveal(NSStr(_reportPath));
}

- (void)sameAsLibraryChanged:(id)sender {
    [self applySameAsLibrary];
    [self reportSpec];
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

- (NSOpenPanel *)folderPanel:(NSString *)message start:(NSString *)start {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = message;
    NSString *dir = start.length ? start : NSHomeDirectory();
    panel.directoryURL = [NSURL fileURLWithPath:dir isDirectory:YES];
    return panel;
}

- (void)browseInto:(NSTextField *)field message:(NSString *)message {
    __weak JLIntakeSetupSheet *weakSelf = self;
    __weak NSTextField *weakField = field;
    [self runPanel:[self folderPanel:message start:field.stringValue]
        completion:^(NSArray<NSURL *> *urls) {
            JLIntakeSetupSheet *strongSelf = weakSelf;
            NSTextField *strongField = weakField;
            if (strongSelf == nil || strongField == nil || urls.count == 0) return;
            strongField.stringValue = urls.firstObject.path;
            [strongSelf controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification
                                                                           object:strongField]];
        }];
}

- (void)browseLibrary:(id)sender {
    [self browseInto:_libraryField message:@"Choose the library folder."];
}

- (void)browseHires:(id)sender {
    [self browseInto:_hiresField message:@"Choose the hi-res library folder."];
}

- (void)browseRules:(id)sender {
    [self browseInto:_rulesField message:@"Choose the folder for the intake rules."];
}

- (void)chooseJournalFolder:(id)sender {
    __weak JLIntakeSetupSheet *weakSelf = self;
    NSString *current = _journalField.stringValue.stringByDeletingLastPathComponent;
    [self runPanel:[self folderPanel:@"Choose the folder for the journal file." start:current]
        completion:^(NSArray<NSURL *> *urls) {
            JLIntakeSetupSheet *strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf->_journalField == nil || urls.count == 0) return;
            strongSelf->_journalField.stringValue =
                [urls.firstObject.path stringByAppendingPathComponent:@"intake-journal.ndjson"];
            [strongSelf.delegate setupSheet:strongSelf changedJournal:StdStr(strongSelf->_journalField.stringValue)];
        }];
}

- (void)addPressed:(id)sender {
    NSOpenPanel *panel = [self folderPanel:@"Choose the income folders." start:nil];
    panel.allowsMultipleSelection = YES;
    panel.canCreateDirectories = NO;
    __weak JLIntakeSetupSheet *weakSelf = self;
    [self runPanel:panel
        completion:^(NSArray<NSURL *> *urls) {
            NSMutableArray<NSString *> *paths = [NSMutableArray array];
            for (NSURL *url in urls) [paths addObject:url.path];
            [weakSelf addIncomeFolders:paths];
        }];
}

- (void)addIncomeFolders:(NSArray<NSString *> *)paths {
    if (_incomeTable == nil || paths.count == 0) return;
    [self.window makeFirstResponder:nil];
    for (NSString *path in paths) {
        SetupIncome income;
        income.path = StdStr(path);
        income.name = defaultIncomeName(income.path);
        income.sourceType = setupSourceTypes().front();
        _income.push_back(income);
    }
    [_incomeTable reloadData];
    [self reportSpec];
}

- (void)removePressed:(id)sender {
    NSIndexSet *rows = _incomeTable.selectedRowIndexes;
    if (rows.count == 0) return;
    [self.window makeFirstResponder:nil];
    std::vector<SetupIncome> kept;
    for (size_t i = 0; i < _income.size(); i++) {
        if (![rows containsIndex:i]) kept.push_back(_income[i]);
    }
    _income = kept;
    [_incomeTable deselectAll:nil];
    [_incomeTable reloadData];
    [self reportSpec];
}

- (void)typeChanged:(NSPopUpButton *)popup {
    const NSInteger row = [_incomeTable rowForView:popup];
    if (row < 0 || static_cast<size_t>(row) >= _income.size()) return;
    _income[static_cast<size_t>(row)].sourceType = StdStr(popup.titleOfSelectedItem ?: @"");
    [self reportSpec];
}

#pragma mark - The income table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(_income.size());
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || static_cast<size_t>(row) >= _income.size()) return nil;
    const SetupIncome &income = _income[static_cast<size_t>(row)];
    NSString *identifier = column.identifier;
    NSString *rowName = [NSString stringWithFormat:@"row %ld", static_cast<long>(row + 1)];
    if ([identifier isEqualToString:@"type"]) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.controlSize = NSControlSizeSmall;
        popup.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        for (const std::string &type : setupSourceTypes()) [popup addItemWithTitle:NSStr(type)];
        NSString *current = NSStr(income.sourceType);
        if ([popup itemWithTitle:current] == nil) [popup addItemWithTitle:current];
        [popup selectItemWithTitle:current];
        popup.target = self;
        popup.action = @selector(typeChanged:);
        popup.accessibilityLabel = JLIntakeSetupLabel([@"Type, " stringByAppendingString:rowName]);
        return [self cellHolding:popup];
    }
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.font = [NSFont systemFontOfSize:12];
    field.usesSingleLineMode = YES;
    field.delegate = self;
    if ([identifier isEqualToString:@"name"]) {
        field.stringValue = NSStr(income.name);
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.accessibilityLabel = JLIntakeSetupLabel([@"Name, " stringByAppendingString:rowName]);
    } else {
        field.stringValue = NSStr(income.path);
        field.toolTip = field.stringValue;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
        field.accessibilityLabel = JLIntakeSetupLabel([@"Folder, " stringByAppendingString:rowName]);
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
        [control.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
        [control.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
        [control.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    _removeButton.enabled = _incomeTable.selectedRowIndexes.count > 0;
}

#pragma mark - For the tests and the UAT aid

- (SetupPage)shownPage {
    return _page;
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
    return _incomeTable;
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
    NSString *full = [label hasPrefix:@"Intake setup "] ? label : JLIntakeSetupLabel(label);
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
