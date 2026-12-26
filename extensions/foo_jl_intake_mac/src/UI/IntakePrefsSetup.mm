//
//  IntakePrefsSetup.mm
//  foo_jl_intake
//
//  See IntakePrefsSetup.h.
//

#import "IntakePrefsSetup.h"

#include "Bridge.h"

#include <algorithm>
#include <cmath>

using namespace intake;
using namespace intake::prefs_layout;
using jl::ns;

namespace {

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

NSColor *IntakePrefsToneColour(PrefsTone tone) {
    switch (tone) {
        case PrefsTone::Plain: return [NSColor labelColor];
        case PrefsTone::Good: return [NSColor systemGreenColor];
        case PrefsTone::Warning: return [NSColor systemOrangeColor];
        case PrefsTone::Error: return [NSColor systemRedColor];
        case PrefsTone::Secondary: break;
    }
    return [NSColor secondaryLabelColor];
}

@implementation IntakePrefsRulesSection {
    IntakePrefsCard *__weak _card;
    NSStackView *_row;
    IntakePrefsCardLabel *_text;
    IntakePrefsCardLabel *_hint;
    NSButton *_button;
}

- (instancetype)initInCard:(IntakePrefsCard *)card target:(id)target action:(SEL)action {
    self = [super init];
    if (self) {
        _card = card;
        [card addRowGap];
        _text = [IntakePrefsCardLabel labelWithText:@"" wrapWidth:card.contentWidth];
        _text.font = [NSFont systemFontOfSize:kLabelFontSize];
        _text.textColor = [NSColor labelColor];
        _text.selectable = YES;  // a path in it can be copied
        _text.accessibilityLabel = ns(kRulesSetupLabel);
        _button = [NSButton buttonWithTitle:@"Set Up…" target:target action:action];
        [_button setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
        _button.hidden = YES;
        _row = [card addRowWithLeading:@[ _text ] trailing:@[ _button ] alignment:NSLayoutAttributeFirstBaseline];
        _row.hidden = YES;
        _hint = [card addHint:@""];
        _hint.hidesWhenEmpty = YES;
        _hint.accessibilityLabel = ns(kRulesSetupHintLabel);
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

- (void)show:(const RulesSection &)section {
    if (!section.shown) {
        _hint.stringValue = @"";
        SetHidden(_row, YES);
        return;
    }
    const BOOL hasButton = !section.button.empty();
    if (hasButton) {
        NSString *title = ns(section.button);
        if (![_button.title isEqualToString:title]) _button.title = title;
        _button.accessibilityLabel = ns(section.buttonLabel);
        _button.toolTip = section.buttonTip.empty() ? nil : ns(section.buttonTip);
    }
    IntakePrefsCard *card = _card;
    const CGFloat content = card ? card.contentWidth : _text.wrapWidth;
    const CGFloat buttonWidth = hasButton ? std::ceil(_button.intrinsicContentSize.width) + kRowSpacing : 0;
    _text.wrapWidth = std::max<CGFloat>(kRulesTextMinWidth, content - buttonWidth);
    NSString *words = ns(section.words);
    if (![_text.stringValue isEqualToString:words]) _text.stringValue = words;
    NSString *hint = ns(section.hint);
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
        _button = [NSButton buttonWithTitle:ns(kCheckAgainTitle) target:target action:action];
        _button.accessibilityLabel = @(kCheckRequirementsButtonLabel);
        _button.hidden = YES;
        _heading = [card addHeading:ns(kRequirementsHeading) trailingView:_button];
        _summary = [card addHint:@""];
        _summary.selectable = YES;
        _summary.accessibilityLabel = ns(kRequirementsHeading);
        _details = [card addHint:@""];
        _details.selectable = YES;
        _details.accessibilityLabel = ns(kRequirementsDetailsLabel);
        _details.hidesWhenEmpty = YES;
        NSView *gap = [[NSView alloc] initWithFrame:NSZeroRect];
        gap.translatesAutoresizingMaskIntoConstraints = NO;
        [gap.heightAnchor constraintEqualToConstant:kRowGap].active = YES;
        [card addView:gap indent:0 fullWidth:YES gap:0];
        [self show:requirementsNotRun(kDoctorNoCliText)];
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

- (void)show:(const RequirementsState &)state {
    _button.enabled = state.enabled;
    NSString *summary = ns(state.summary);
    if (![_summary.stringValue isEqualToString:summary]) _summary.stringValue = summary;
    _summary.textColor = IntakePrefsToneColour(state.tone);
    NSString *details = ns(state.details);
    if (![_details.stringValue isEqualToString:details]) _details.stringValue = details;
    _button.accessibilityHelp = summary;
    SetHidden(_button, !state.button);
}

@end
