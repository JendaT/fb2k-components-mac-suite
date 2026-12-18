//
//  JLSearchBar.mm
//  foo_simplaylist_mac
//

#import "JLSearchBar.h"

namespace {

constexpr CGFloat kBarHeight = 32;
constexpr CGFloat kSideInset = 8;

}  // namespace

// The field, telling the bar when it becomes first responder: AppKit's editing notifications come only once the text
// changes, and a click or Tab into the field changes none (U3-1's cover rule).
@interface JLSearchBarField : NSSearchField
@property (nonatomic, copy, nullable) void (^onBecameFirstResponder)(void);
@end

@implementation JLSearchBarField

- (BOOL)becomeFirstResponder {
    const BOOL became = [super becomeFirstResponder];
    if (became && self.onBecameFirstResponder) self.onBecameFirstResponder();
    return became;
}

@end

@interface JLSearchBar () <NSSearchFieldDelegate>
@end

@implementation JLSearchBar {
    NSSearchField *_field;
    NSString *_reported;  // the text last reported, so a change is reported once
}

+ (CGFloat)preferredHeight {
    return kBarHeight;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _reported = @"";
        JLSearchBarField *field = [[JLSearchBarField alloc] initWithFrame:NSZeroRect];
        __weak JLSearchBar *weakSelf = self;
        field.onBecameFirstResponder = ^{
            [weakSelf focusMayHaveChanged];
        };
        _field = field;
        _field.placeholderString = @"Search";
        _field.delegate = self;
        _field.target = self;
        _field.action = @selector(fieldAction:);
        _field.sendsWholeSearchString = NO;
        _field.sendsSearchStringImmediately = YES;
        _field.recentsAutosaveName = nil;
        _field.maximumRecents = 0;
        [_field setAccessibilityLabel:@"Search"];
        [self addSubview:_field];
        [self placeField];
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
    [self placeField];
}

// The field at its own height, centred, inset at the sides. Frames only: nothing here constrains the bar's size.
- (void)placeField {
    const NSRect bounds = self.bounds;
    const CGFloat height = MIN(_field.fittingSize.height > 0 ? _field.fittingSize.height : 22, bounds.size.height);
    const CGFloat width = MAX(0, bounds.size.width - 2 * kSideInset);
    _field.frame = NSMakeRect(kSideInset, floor((bounds.size.height - height) / 2), width, height);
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

- (void)focusSelectingAll {
    NSWindow *window = self.window;
    if (!window) return;
    [window makeFirstResponder:_field];
    NSText *editor = [window fieldEditor:NO forObject:_field];
    [editor selectAll:nil];
}

- (void)focusKeepingText {
    NSWindow *window = self.window;
    if (!window) return;
    [window makeFirstResponder:_field];
    NSText *editor = _field.currentEditor;
    if (editor) editor.selectedRange = NSMakeRange(editor.string.length, 0);
}

- (BOOL)hasFocus {
    id responder = self.window.firstResponder;
    if (!responder) return NO;
    if (responder == _field) return YES;
    if ([responder isKindOfClass:[NSText class]] && ((NSText *)responder).delegate == (id)_field) return YES;
    return [responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:self];
}

- (void)focusMayHaveChanged {
    if (self.onFocusChanged) self.onFocusChanged();
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    [self focusMayHaveChanged];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    [self focusMayHaveChanged];
}

- (void)reportIfChanged {
    NSString *now = self.text;
    if ([now isEqualToString:_reported]) return;
    _reported = [now copy];
    if (self.onTextChanged) self.onTextChanged(now);
}

// Typing, pasting and deleting.
- (void)controlTextDidChange:(NSNotification *)notification {
    [self reportIfChanged];
}

// The field's cancel button clears the text through its action, not as an edit.
- (void)fieldAction:(id)sender {
    [self reportIfChanged];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        [self reportIfChanged];
        if (self.onReturn) self.onReturn();
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.text.length > 0) {
            _field.stringValue = @"";
            [self reportIfChanged];
        } else if (self.onEscapeWhenEmpty) {
            self.onEscapeWhenEmpty();
        }
        return YES;
    }
    if (commandSelector == @selector(moveDown:)) {
        if (self.onDown) self.onDown();
        return YES;
    }
    return NO;
}

@end
