//
//  IntakePrefsCards.mm
//  foo_jl_intake
//
//  See IntakePrefsCards.h.
//

#import "IntakePrefsCards.h"

#include <algorithm>
#include <cmath>
#include <vector>

using namespace intake::prefs_layout;

namespace {

constexpr CGFloat kCornerRadius = 8.0;
constexpr CGFloat kBorderWidth = 1.0;
constexpr CGFloat kFillAlpha = 0.035;
constexpr CGFloat kTitleKern = 0.6;
constexpr CGFloat kAfterTitle = 10.0;
constexpr CGFloat kAboveSubsection = 4.0;
constexpr CGFloat kAfterSubsection = 6.0;
constexpr CGFloat kAfterHeading = 4.0;   // Waveform's heading: 17 high, advances 21
constexpr CGFloat kAfterControl = 4.0;   // its pop-up 26 / 30, SimPlaylist's text field 22 / 26
constexpr CGFloat kAfterCheckbox = 3.0;  // its checkbox: 18 high, advances 21
constexpr CGFloat kNilHintGap = 8.0;     // what a checkbox with no hint adds instead of the hint and row gap
constexpr CGFloat kRowSpacing = 8.0;     // between the views of a row
constexpr CGFloat kTriangleSpacing = 2.0; // between a disclosure's triangle and its title

// A view the card keeps as wide as its content less `indent`: a label by its
// wrap width, any other view by its width constraint.
struct FullWidthView {
    __strong NSView *view = nil;
    __strong NSLayoutConstraint *width = nil;  // nil for an IntakePrefsCardLabel
    CGFloat indent = 0;
};

CGFloat widthLess(CGFloat width, CGFloat indent) {
    return std::max<CGFloat>(0, width - indent);
}

// Tells the nearest reflowing ancestor of `view` (IntakePrefsReflowing).
void tellReflowingAncestor(NSView *view, NSTextField *label) {
    for (view = view.superview; view != nil; view = view.superview) {
        if ([view conformsToProtocol:@protocol(IntakePrefsReflowing)]) {
            [(id<IntakePrefsReflowing>)view prefsCardLabelDidChange:label];
            return;
        }
    }
}

}  // namespace

@implementation IntakePrefsCardLabel {
    NSLayoutConstraint *_wrapConstraint;
}

+ (instancetype)labelWithText:(NSString *)text wrapWidth:(CGFloat)width {
    IntakePrefsCardLabel *label = [self wrappingLabelWithString:text];
    label.font = [NSFont systemFontOfSize:11];
    label.textColor = [NSColor secondaryLabelColor];
    label.selectable = NO;  // hints ignore clicks; a value opts in
    label.translatesAutoresizingMaskIntoConstraints = NO;
    // Never shorter than its lines: no hugging or edge constraint can cut one
    // off.
    [label setContentCompressionResistancePriority:NSLayoutPriorityRequired - 1
                                    forOrientation:NSLayoutConstraintOrientationVertical];
    label.wrapWidth = width;
    return label;
}

- (CGFloat)wrapWidth {
    return self.preferredMaxLayoutWidth;
}

- (void)setWrapWidth:(CGFloat)width {
    self.preferredMaxLayoutWidth = width;
}

// The wrap width and the alignment rect's width, always together.
- (void)setPreferredMaxLayoutWidth:(CGFloat)width {
    [super setPreferredMaxLayoutWidth:width];
    if (!(width > 0)) {
        _wrapConstraint.active = NO;
        _wrapConstraint = nil;
        return;
    }
    if (_wrapConstraint == nil) {
        _wrapConstraint = [self.widthAnchor constraintEqualToConstant:width];
        _wrapConstraint.active = YES;
    } else if (_wrapConstraint.constant != width) {
        _wrapConstraint.constant = width;
    }
}

// Text, attributed text, font and wrap width changes all come through here.
- (void)invalidateIntrinsicContentSize {
    [super invalidateIntrinsicContentSize];
    tellReflowingAncestor(self, self);
}

// Hidden, the card's stack detaches the label (and its spacing): the card's
// height changes as much as with a text change.
- (void)setHidden:(BOOL)hidden {
    const BOOL changed = hidden != self.isHidden;
    [super setHidden:hidden];
    if (changed) tellReflowingAncestor(self, self);
}

- (void)setHidesWhenEmpty:(BOOL)hides {
    _hidesWhenEmpty = hides;
    [self updateHiddenForText];
}

- (void)updateHiddenForText {
    if (!_hidesWhenEmpty) return;
    const BOOL empty = self.stringValue.length == 0;
    if (empty != self.isHidden) self.hidden = empty;
}

// The three ways a text is set; each may bypass the others.
- (void)setStringValue:(NSString *)value {
    [super setStringValue:value];
    [self updateHiddenForText];
}

- (void)setAttributedStringValue:(NSAttributedString *)value {
    [super setAttributedStringValue:value];
    [self updateHiddenForText];
}

- (void)setObjectValue:(id)value {
    [super setObjectValue:value];
    [self updateHiddenForText];
}

@end

NSString *IntakePrefsUnbrokenPaths(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"/" withString:@"/\u2060"];
}

NSString *IntakePrefsPlainText(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"\u2060" withString:@""];
}

@implementation IntakePrefsDisclosure {
    NSButton *_button;
    NSButton *_title;
    NSMutableArray<NSView *> *_views;
    BOOL _open;
}

- (instancetype)initWithTitle:(NSString *)title open:(BOOL)open {
    self = [super init];
    if (self) {
        _open = open;
        _views = [NSMutableArray array];
        _button = [NSButton buttonWithTitle:@"" target:self action:@selector(toggle:)];
        _button.bezelStyle = NSBezelStyleDisclosure;
        [_button setButtonType:NSButtonTypePushOnPushOff];
        _button.title = @"";
        _button.accessibilityLabel = title;
        _button.state = open ? NSControlStateValueOn : NSControlStateValueOff;
        // For the mouse only: the triangle is the control.
        _title = [NSButton buttonWithTitle:title target:self action:@selector(toggle:)];
        _title.bordered = NO;
        _title.font = [NSFont systemFontOfSize:13];
        _title.refusesFirstResponder = YES;
        _title.accessibilityElement = NO;
    }
    return self;
}

- (NSButton *)button {
    return _button;
}

- (NSArray<NSView *> *)rowViews {
    return @[ _button, _title ];
}

- (void)adopt:(NSView *)view {
    [_views addObject:view];
    view.hidden = !_open;
}

- (BOOL)isOpen {
    return _open;
}

- (void)setOpen:(BOOL)open {
    _open = open;
    _button.state = open ? NSControlStateValueOn : NSControlStateValueOff;
    // Hiding the field being edited ends its editing, which saves it.
    for (NSView *view in _views) view.hidden = !open;
    tellReflowingAncestor(_button, nil);
}

- (void)toggle:(id)sender {
    self.open = !_open;
}

@end

@implementation IntakePrefsCard {
    NSBox *_box;
    NSStackView *_stack;
    NSLayoutConstraint *_stackWidth;
    CGFloat _width;
    NSView *_last;  // the last view added
    NSMutableArray<IntakePrefsDisclosure *> *_disclosures;  // their buttons' targets
    IntakePrefsDisclosure *_filling;                        // the one views are added to
    std::vector<FullWidthView> _fullWidth;
}

- (instancetype)initWithWidth:(CGFloat)width {
    self = [super init];
    if (self) {
        _width = width;
        _box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, width, 2 * kCardPad)];
        _box.boxType = NSBoxCustom;
        _box.titlePosition = NSNoTitle;
        _box.cornerRadius = kCornerRadius;
        _box.borderWidth = kBorderWidth;
        _box.borderColor = [NSColor separatorColor];
        _box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:kFillAlpha];
        _box.contentViewMargins = NSZeroSize;
        // The content view still sits inside the border: pad from the box's
        // outer edge, as Waveform pads from its box's frame.
        NSView *content = _box.contentView;
        const NSRect inner = content.frame;
        const CGFloat leftInset = NSMinX(inner);
        const CGFloat topInset = NSHeight(_box.bounds) - NSMaxY(inner);

        _stack = [[NSStackView alloc] init];
        _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        _stack.alignment = NSLayoutAttributeNotAnAttribute;  // each add method places its view
        _stack.spacing = 0;
        _stack.edgeInsets = NSEdgeInsetsZero;
        _stack.translatesAutoresizingMaskIntoConstraints = NO;
        [_stack setHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
        [content addSubview:_stack];
        _stackWidth = [_stack.widthAnchor constraintEqualToConstant:self.contentWidth];
        [NSLayoutConstraint activateConstraints:@[
            _stackWidth,
            [_stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:kCardPad - topInset],
            [_stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kCardPad - leftInset],
        ]];
    }
    return self;
}

- (NSBox *)box {
    return _box;
}

- (NSStackView *)stack {
    return _stack;
}

- (CGFloat)width {
    return _width;
}

- (CGFloat)contentWidth {
    return widthLess(_width, 2 * kCardPad);
}

- (void)setWidth:(CGFloat)width {
    if (width == _width) return;
    _width = width;
    const CGFloat content = self.contentWidth;
    _stackWidth.constant = content;
    for (const FullWidthView &entry : _fullWidth) {
        const CGFloat w = widthLess(content, entry.indent);
        if (entry.width != nil) {
            entry.width.constant = w;
        } else {
            ((IntakePrefsCardLabel *)entry.view).wrapWidth = w;
        }
    }
    [_box setFrameSize:NSMakeSize(width, NSHeight(_box.frame))];
}

- (CGFloat)measure {
    const CGFloat height = std::ceil(_stack.fittingSize.height) + 2 * kCardPad;
    const NSSize size = NSMakeSize(_width, height);
    if (!NSEqualSizes(_box.frame.size, size)) [_box setFrameSize:size];
    return height;
}

#pragma mark - Any content

- (void)addView:(NSView *)view indent:(CGFloat)indent fullWidth:(BOOL)fullWidth gap:(CGFloat)gap {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [_stack addArrangedSubview:view];
    [view.leadingAnchor constraintEqualToAnchor:_stack.leadingAnchor constant:indent].active = YES;
    if (fullWidth) {
        FullWidthView entry;
        entry.view = view;
        entry.indent = indent;
        const CGFloat w = widthLess(self.contentWidth, indent);
        if ([view isKindOfClass:[IntakePrefsCardLabel class]]) {
            ((IntakePrefsCardLabel *)view).wrapWidth = w;
        } else {
            entry.width = [view.widthAnchor constraintEqualToConstant:w];
            entry.width.active = YES;
        }
        _fullWidth.push_back(entry);
    } else {
        [view.trailingAnchor constraintLessThanOrEqualToAnchor:_stack.trailingAnchor].active = YES;
    }
    [_stack setCustomSpacing:gap afterView:view];
    [_filling adopt:view];
    _last = view;
}

- (IntakePrefsDisclosure *)addDisclosure:(NSString *)title open:(BOOL)open {
    _filling = nil;
    IntakePrefsDisclosure *disclosure = [[IntakePrefsDisclosure alloc] initWithTitle:title open:open];
    NSStackView *row = [self addRowWithLeading:disclosure.rowViews trailing:@[] alignment:NSLayoutAttributeCenterY];
    row.spacing = kTriangleSpacing;
    if (_disclosures == nil) _disclosures = [NSMutableArray array];
    [_disclosures addObject:disclosure];
    _filling = disclosure;
    return disclosure;
}

- (void)endDisclosure {
    _filling = nil;
}

- (NSStackView *)addRowWithLeading:(NSArray<NSView *> *)leading
                          trailing:(NSArray<NSView *> *)trailing
                         alignment:(NSLayoutAttribute)alignment {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = alignment;
    row.spacing = kRowSpacing;
    row.edgeInsets = NSEdgeInsetsZero;
    // Below every view's compression resistance: the row pulls its edges to
    // each view's top and bottom only as far as the views keep their heights
    // (at 750 it tied with them, and a taller view, a value on two lines,
    // was squeezed to the shortest one's height). The card's stack, hugging
    // at 750, keeps the row as tall as its tallest view.
    [row setHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationVertical];
    for (NSView *view in leading) [row addView:view inGravity:NSStackViewGravityLeading];
    for (NSView *view in trailing) [row addView:view inGravity:NSStackViewGravityTrailing];
    [self addView:row indent:0 fullWidth:YES gap:kAfterControl];
    return row;
}

- (void)addGap:(CGFloat)gap {
    if (_last == nil) return;
    [_stack setCustomSpacing:[_stack customSpacingAfterView:_last] + gap afterView:_last];
}

- (void)addRowGap {
    [self addGap:kRowGap];
}

#pragma mark - Styled content

- (NSTextField *)addTitle:(NSString *)title {
    NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{
                NSFontAttributeName : [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                NSForegroundColorAttributeName : [NSColor secondaryLabelColor],
                NSKernAttributeName : @(kTitleKern),
            }]];
    [self addView:label indent:0 fullWidth:NO gap:kAfterTitle];
    return label;
}

- (NSTextField *)addSubsection:(NSString *)text {
    [self addGap:kAboveSubsection];
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    label.textColor = [NSColor labelColor];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addView:label indent:0 fullWidth:YES gap:kAfterSubsection];
    return label;
}

- (NSTextField *)addHeading:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addView:label indent:0 fullWidth:YES gap:kAfterHeading];
    return label;
}

- (NSTextField *)addHeading:(NSString *)text trailingView:(NSView *)view {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addRowWithLeading:@[ label ] trailing:@[ view ] alignment:NSLayoutAttributeCenterY];
    [_stack setCustomSpacing:kAfterHeading afterView:_last];
    return label;
}

- (IntakePrefsCardLabel *)addHint:(NSString *)text {
    return [self addHint:text indent:0];
}

- (IntakePrefsCardLabel *)addHint:(NSString *)text indent:(CGFloat)indent {
    IntakePrefsCardLabel *hint = [IntakePrefsCardLabel labelWithText:text
                                                           wrapWidth:widthLess(self.contentWidth, indent)];
    [self addView:hint indent:indent fullWidth:YES gap:0];
    return hint;
}

- (NSButton *)addCheckbox:(NSString *)title hint:(NSString *)hint target:(id)target action:(SEL)action {
    NSButton *box = [NSButton checkboxWithTitle:title target:target action:action];
    box.font = [NSFont systemFontOfSize:13];
    [self addView:box indent:0 fullWidth:NO gap:kAfterCheckbox];
    if (hint == nil) {
        [self addGap:kNilHintGap];
        return box;
    }
    [self addHint:hint indent:kHintIndent];
    [self addRowGap];
    return box;
}

- (IntakePrefsCardLabel *)addValueRow:(NSString *)name labelWidth:(CGFloat)labelWidth {
    NSTextField *label = [IntakePrefsCard smallLabel:name];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label.widthAnchor constraintEqualToConstant:labelWidth].active = YES;
    IntakePrefsCardLabel *value =
        [IntakePrefsCardLabel labelWithText:@""
                                  wrapWidth:widthLess(self.contentWidth, labelWidth + kRowSpacing)];
    value.textColor = [NSColor labelColor];
    value.selectable = YES;
    [self addRowWithLeading:@[ label, value ] trailing:@[] alignment:NSLayoutAttributeFirstBaseline];
    return value;
}

#pragma mark - Controls not added to a card

+ (NSTextField *)smallLabel:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:11];
    return label;
}

@end

CGFloat IntakePrefsLegacyScrollerWidth(void) {
    return [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
}
