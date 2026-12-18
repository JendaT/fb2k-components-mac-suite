//
//  SimPlaylistFindBar.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistFindBar.h"
#import "../../../../shared/UIStyles.h"

namespace {

constexpr CGFloat kBarHeight = 30;
constexpr CGFloat kSideInset = 8;
constexpr CGFloat kGap = 6;
constexpr CGFloat kStepButtonWidth = 24;

NSButton *stepButton(NSString *symbol, NSString *label, id target, SEL action) {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    NSButton *button = [NSButton buttonWithImage:image ?: [[NSImage alloc] init] target:target action:action];
    button.bezelStyle = NSBezelStyleTexturedRounded;
    button.bordered = NO;
    button.toolTip = label;
    [button setAccessibilityLabel:label];
    return button;
}

}  // namespace

@interface SimPlaylistFindBar () <NSSearchFieldDelegate>
@end

@implementation SimPlaylistFindBar {
    NSSearchField *_field;
    NSTextField *_statusLabel;
    NSButton *_previous;
    NSButton *_next;
    NSButton *_done;
    NSString *_reported;  // the text last reported, so a change is reported once
}

+ (CGFloat)preferredHeight {
    return kBarHeight;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _reported = @"";
        _field = [[NSSearchField alloc] initWithFrame:NSZeroRect];
        _field.placeholderString = @"Find in playlist";
        _field.delegate = self;
        _field.target = self;
        _field.action = @selector(fieldAction:);
        _field.sendsWholeSearchString = NO;
        _field.sendsSearchStringImmediately = YES;
        _field.recentsAutosaveName = nil;
        _field.maximumRecents = 0;
        _field.controlSize = NSControlSizeSmall;
        _field.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        [_field setAccessibilityLabel:@"Find in playlist"];
        [self addSubview:_field];

        _statusLabel = [NSTextField labelWithString:@""];
        _statusLabel.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize]
                                                             weight:NSFontWeightRegular];
        _statusLabel.textColor = NSColor.secondaryLabelColor;
        _statusLabel.alignment = NSTextAlignmentRight;
        _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_statusLabel];

        _previous = stepButton(@"chevron.up", @"Previous match", self, @selector(previousAction:));
        _next = stepButton(@"chevron.down", @"Next match", self, @selector(nextAction:));
        [self addSubview:_previous];
        [self addSubview:_next];

        _done = [NSButton buttonWithTitle:@"Done" target:self action:@selector(doneAction:)];
        _done.controlSize = NSControlSizeSmall;
        _done.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        _done.bezelStyle = NSBezelStyleRounded;
        [self addSubview:_done];

        self.canStep = NO;
        [self placeSubviews];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self placeSubviews];
}

// From the right: Done, next, previous, the status at its text's width; the field takes the rest. Frames only.
- (void)placeSubviews {
    const NSRect bounds = self.bounds;
    const CGFloat height = NSHeight(bounds);
    CGFloat right = NSWidth(bounds) - kSideInset;

    [_done sizeToFit];
    NSSize doneSize = _done.frame.size;
    right -= doneSize.width;
    _done.frame = NSMakeRect(right, floor((height - doneSize.height) / 2), doneSize.width, doneSize.height);
    right -= kGap;

    const CGFloat stepHeight = MIN(height, 22);
    right -= kStepButtonWidth;
    _next.frame = NSMakeRect(right, floor((height - stepHeight) / 2), kStepButtonWidth, stepHeight);
    right -= kStepButtonWidth;
    _previous.frame = NSMakeRect(right, floor((height - stepHeight) / 2), kStepButtonWidth, stepHeight);
    right -= kGap;

    [_statusLabel sizeToFit];
    const NSSize statusSize = _statusLabel.frame.size;
    const CGFloat statusWidth = _statusLabel.stringValue.length > 0 ? MIN(statusSize.width, 140) : 0;
    right -= statusWidth;
    _statusLabel.frame = NSMakeRect(right, floor((height - statusSize.height) / 2), statusWidth, statusSize.height);
    if (statusWidth > 0) right -= kGap;

    const CGFloat fieldHeight = MIN(_field.fittingSize.height > 0 ? _field.fittingSize.height : 20, height);
    const CGFloat fieldWidth = MAX(0, right - kSideInset);
    _field.frame = NSMakeRect(kSideInset, floor((height - fieldHeight) / 2), fieldWidth, fieldHeight);
}

- (void)setGlassBackground:(BOOL)glassBackground {
    if (glassBackground == _glassBackground) return;
    _glassBackground = glassBackground;
    [self setNeedsDisplay:YES];
}

// The column header's background, and a hairline along the bottom as its border.
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSColor *background = _glassBackground ? fb2k_ui::headerBackgroundColorForGlass() : fb2k_ui::headerBackgroundColor();
    if (background) {
        [background setFill];
        NSRectFillUsingOperation(dirtyRect, NSCompositingOperationSourceOver);
    }
    const CGFloat scale = self.window ? self.window.backingScaleFactor : 2;
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFillUsingOperation(NSMakeRect(0, NSHeight(self.bounds) - 1 / scale, NSWidth(self.bounds), 1 / scale),
                             NSCompositingOperationSourceOver);
}

- (NSSearchField *)field {
    return _field;
}

- (NSString *)text {
    return _field.stringValue ?: @"";
}

- (void)setText:(NSString *)text {
    _field.stringValue = text ?: @"";
    _reported = [_field.stringValue copy];
}

- (NSString *)status {
    return _statusLabel.stringValue ?: @"";
}

- (void)setStatus:(NSString *)status {
    NSString *now = status ?: @"";
    if ([now isEqualToString:_statusLabel.stringValue]) return;
    _statusLabel.stringValue = now;
    [_statusLabel setAccessibilityValueDescription:now];
    [self placeSubviews];
}

- (void)setCanStep:(BOOL)canStep {
    _canStep = canStep;
    _previous.enabled = canStep;
    _next.enabled = canStep;
}

- (void)focusSelectingAll {
    NSWindow *window = self.window;
    if (!window) return;
    [window makeFirstResponder:_field];
    NSText *editor = [window fieldEditor:NO forObject:_field];
    [editor selectAll:nil];
}

- (BOOL)hasFocus {
    NSResponder *responder = self.window.firstResponder;
    if (responder == _field) return YES;
    return [responder isKindOfClass:[NSTextView class]] && ((NSTextView *)responder).delegate == (id)_field;
}

- (void)reportIfChanged {
    NSString *now = self.text;
    if ([now isEqualToString:_reported]) return;
    _reported = [now copy];
    if (self.onTextChanged) self.onTextChanged(now);
}

- (void)step:(BOOL)backward {
    if (self.onStep) self.onStep(backward);
}

// Typing, pasting and deleting.
- (void)controlTextDidChange:(NSNotification *)notification {
    [self reportIfChanged];
}

// The field's cancel button clears the text through its action, not as an edit.
- (void)fieldAction:(id)sender {
    [self reportIfChanged];
}

- (void)previousAction:(id)sender {
    [self step:YES];
}

- (void)nextAction:(id)sender {
    [self step:NO];
}

- (void)doneAction:(id)sender {
    if (self.onDone) self.onDone();
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        [self reportIfChanged];
        NSEvent *event = NSApp.currentEvent;
        const BOOL shift = event.type == NSEventTypeKeyDown && (event.modifierFlags & NSEventModifierFlagShift) != 0;
        [self step:shift];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.onEscape) self.onEscape();
        return YES;
    }
    return NO;
}

// Cmd+G and Cmd+Shift+G step, and Cmd+F selects the field's text again, while the field has the focus. Key equivalents
// walk the whole view tree, so nothing here without it.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (![self hasFocus]) return [super performKeyEquivalent:event];
    const NSUInteger modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
    const BOOL onlyCmd = modifiers == NSEventModifierFlagCommand;
    const BOOL cmdShift = modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift);
    if ((onlyCmd || cmdShift) && [chars isEqualToString:@"g"]) {
        [self step:cmdShift];
        return YES;
    }
    if (onlyCmd && [chars isEqualToString:@"f"]) {
        [self focusSelectingAll];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

@end
