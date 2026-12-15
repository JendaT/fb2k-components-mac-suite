//
//  IntakePrefsSetup.mm
//  foo_jl_intake
//
//  See IntakePrefsSetup.h.
//

#import "IntakePrefsSetup.h"

#include <algorithm>
#include <cmath>

using namespace intake;

namespace {

constexpr CGFloat kButtonSpacing = 8.0;  // the card row's spacing
constexpr CGFloat kSectionGap = 12.0;    // the card's row gap

NSString *NSStr(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

// Tells the nearest reflowing ancestor of `view` that a row showed or hid.
void Reflow(NSView *view) {
    for (NSView *v = view.superview; v != nil; v = v.superview) {
        if ([v conformsToProtocol:@protocol(IntakePrefsReflowing)]) {
            [(id<IntakePrefsReflowing>)v prefsCardLabelDidChange:nil];
            return;
        }
    }
}

void SetHidden(NSView *view, BOOL hidden) {
    if (view.hidden == hidden) return;
    view.hidden = hidden;
    Reflow(view);
}

} // anonymous namespace

@implementation IntakePrefsRulesSection {
    IntakePrefsCard *__weak _card;
    NSStackView *_row;
    IntakePrefsCardLabel *_text;
    IntakePrefsCardLabel *_hint;
    NSButton *_button;
    RulesCardState _state;
}

+ (NSString *)titleForButton:(RulesCardButton)button {
    switch (button) {
        case RulesCardButton::None: return @"";
        case RulesCardButton::SetUp: return @"Set Up…";
        case RulesCardButton::BuildMaps: return @"Build Maps…";
        case RulesCardButton::ShowInFinder: return @"Show in Finder";
    }
    return @"";
}

- (instancetype)initInCard:(IntakePrefsCard *)card target:(id)target action:(SEL)action {
    self = [super init];
    if (self) {
        _card = card;
        [card addRowGap];
        _text = [IntakePrefsCardLabel labelWithText:@"" wrapWidth:card.contentWidth];
        _text.font = [NSFont systemFontOfSize:13];
        _text.textColor = [NSColor labelColor];
        _text.selectable = YES;  // a path in it can be copied
        _text.accessibilityLabel = @"Rules setup";
        _button = [NSButton buttonWithTitle:@"Set Up…" target:target action:action];
        [_button setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
        _button.hidden = YES;
        _row = [card addRowWithLeading:@[ _text ] trailing:@[ _button ] alignment:NSLayoutAttributeFirstBaseline];
        _row.hidden = YES;
        _hint = [card addHint:@""];
        _hint.hidesWhenEmpty = YES;
        _hint.accessibilityLabel = @"Rules setup hint";
    }
    return self;
}

- (NSStackView *)row {
    return _row;
}

- (IntakePrefsCardLabel *)text {
    return _text;
}

- (IntakePrefsCardLabel *)hint {
    return _hint;
}

- (NSButton *)button {
    return _button;
}

- (RulesCardState)state {
    return _state;
}

- (void)show:(const RulesCardState &)state {
    _state = state;
    if (state.kind == RulesCardKind::Hidden) {
        _hint.stringValue = @"";
        SetHidden(_row, YES);
        return;
    }
    NSString *title = [IntakePrefsRulesSection titleForButton:state.button];
    const BOOL hasButton = title.length > 0;
    if (hasButton) {
        if (![_button.title isEqualToString:title]) _button.title = title;
        switch (state.button) {
            case RulesCardButton::SetUp: _button.accessibilityLabel = @(kSetUpButtonLabel); break;
            case RulesCardButton::BuildMaps: _button.accessibilityLabel = @(kBuildMapsButtonLabel); break;
            case RulesCardButton::ShowInFinder: _button.accessibilityLabel = @(kShowRulesButtonLabel); break;
            case RulesCardButton::None: break;
        }
        _button.toolTip = state.button == RulesCardButton::ShowInFinder ? NSStr(state.revealPath) : nil;
    }
    IntakePrefsCard *card = _card;
    const CGFloat content = card ? card.contentWidth : _text.wrapWidth;
    const CGFloat buttonWidth = hasButton ? std::ceil(_button.intrinsicContentSize.width) + kButtonSpacing : 0;
    _text.wrapWidth = std::max<CGFloat>(40, content - buttonWidth);
    NSString *text = NSStr(state.text);
    if (![_text.stringValue isEqualToString:text]) _text.stringValue = text;
    NSString *hint = NSStr(state.hint);
    if (![_hint.stringValue isEqualToString:hint]) _hint.stringValue = hint;
    _text.accessibilityHelp = hint;
    SetHidden(_button, !hasButton);
    SetHidden(_row, NO);
}

@end

@implementation IntakePrefsRequirementsSection {
    NSTextField *_heading;
    NSButton *_button;
    IntakePrefsCardLabel *_summary;
    IntakePrefsCardLabel *_details;
}

- (instancetype)initInCard:(IntakePrefsCard *)card target:(id)target action:(SEL)action {
    self = [super init];
    if (self) {
        _button = [NSButton buttonWithTitle:@"Check Again" target:target action:action];
        _button.accessibilityLabel = @(kCheckRequirementsButtonLabel);
        _button.hidden = YES;
        _heading = [card addHeading:@"Requirements" trailingView:_button];
        _summary = [card addHint:@""];
        _summary.selectable = YES;
        _summary.accessibilityLabel = @"Requirements";
        _details = [card addHint:@""];
        _details.selectable = YES;
        _details.accessibilityLabel = @"Requirements details";
        _details.hidesWhenEmpty = YES;
        NSView *gap = [[NSView alloc] initWithFrame:NSZeroRect];
        gap.translatesAutoresizingMaskIntoConstraints = NO;
        [gap.heightAnchor constraintEqualToConstant:kSectionGap].active = YES;
        [card addView:gap indent:0 fullWidth:YES gap:0];
        [self showNotRun:@(kDoctorNoCliText)];
    }
    return self;
}

- (NSTextField *)heading {
    return _heading;
}

- (NSButton *)button {
    return _button;
}

- (IntakePrefsCardLabel *)summary {
    return _summary;
}

- (IntakePrefsCardLabel *)details {
    return _details;
}

- (void)setSummary:(NSString *)text color:(NSColor *)color details:(NSString *)details button:(BOOL)button {
    if (![_summary.stringValue isEqualToString:text]) _summary.stringValue = text;
    _summary.textColor = color;
    if (![_details.stringValue isEqualToString:details]) _details.stringValue = details;
    _button.accessibilityHelp = text;
    SetHidden(_button, !button);
}

- (void)showNotRun:(NSString *)text {
    _button.enabled = YES;
    [self setSummary:text color:[NSColor secondaryLabelColor] details:@"" button:NO];
}

- (void)showRunning {
    _button.enabled = NO;
    [self setSummary:@(kDoctorRunningText) color:[NSColor secondaryLabelColor] details:@"" button:YES];
}

- (void)showFindings:(const std::vector<DoctorFinding> &)findings {
    _button.enabled = YES;
    const std::vector<DoctorFinding> problems = doctorProblems(findings);
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (const DoctorFinding &f : problems) [lines addObject:NSStr(f.detail)];
    [self setSummary:NSStr(doctorSummaryLine(findings))
               color:problems.empty() ? [NSColor secondaryLabelColor] : [NSColor systemOrangeColor]
             details:[lines componentsJoinedByString:@"\n"]
              button:YES];
}

- (void)showError:(const std::string &)error {
    _button.enabled = YES;
    [self setSummary:NSStr(doctorFailedCardText(error)) color:[NSColor systemRedColor] details:@"" button:YES];
}

@end

@implementation IntakePrefsSettingsWatch {
    void (^_reread)(void);
    __weak id _object;
    id _observer;
    BOOL _pending;
}

- (instancetype)initWithName:(NSNotificationName)name object:(id)object reread:(void (^)(void))reread {
    self = [super init];
    if (self) {
        _reread = [reread copy];
        _object = object;
        __weak IntakePrefsSettingsWatch *weakSelf = self;
        _observer = [[NSNotificationCenter defaultCenter] addObserverForName:name
                                                                      object:nil
                                                                       queue:nil
                                                                  usingBlock:^(NSNotification *note) {
                                                                      [weakSelf settingsChanged:note.object];
                                                                  }];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:_observer];
}

- (BOOL)pending {
    return _pending;
}

- (void)settingsChanged:(id)object {
    id mine = _object;
    if (object == nil || mine == nil || object != mine) return;  // the page's own post, or another sender
    if (_pageShown) {
        _pending = NO;
        if (_reread) _reread();
    } else {
        _pending = YES;
    }
}

- (void)setPageShown:(BOOL)shown {
    _pageShown = shown;
    if (shown && _pending) {
        _pending = NO;
        if (_reread) _reread();
    }
}

@end
