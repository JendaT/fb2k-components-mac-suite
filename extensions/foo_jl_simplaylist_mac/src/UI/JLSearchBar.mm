//
//  JLSearchBar.mm
//  foo_simplaylist_mac
//

#import "JLSearchBar.h"
#import "PreferencesMenu.h"

namespace {

constexpr CGFloat kBarHeight = 32;
constexpr CGFloat kSideInset = 8;

// How the key behind a field editor's command was pressed.
SourceKey keyIn(NSTextView *editor) {
    SourceKey key;
    key.composing = editor.hasMarkedText;
    NSEvent *event = NSApp.currentEvent;
    if (event.type != NSEventTypeKeyDown) return key;
    key.held = event.isARepeat;
    key.modified = (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                           NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0;
    return key;
}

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
    BOOL _wasComposing;   // composing, as last told
    BOOL _composingRead;  // a hop to read composing again is out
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
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(selectionChanged:)
                                                     name:NSTextViewDidChangeSelectionNotification
                                                   object:nil];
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

- (BOOL)reportIfChanged {
    NSString *now = self.text;
    if ([now isEqualToString:_reported]) return NO;
    _reported = [now copy];
    if (self.onTextChanged) self.onTextChanged(now);
    return YES;
}

- (BOOL)composing {
    NSText *editor = _field.currentEditor;
    return [editor isKindOfClass:[NSTextView class]] && [(NSTextView *)editor hasMarkedText];
}

- (BOOL)hasComposedCharacters:(NSUInteger)count {
    NSString *text = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    __block NSUInteger found = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences |
                                     NSStringEnumerationSubstringNotRequired
                          usingBlock:^(NSString *, NSRange, NSRange, BOOL *stop) {
                              if (++found >= count) *stop = YES;
                          }];
    return found >= count;
}

// Typing, pasting, deleting, and an input method's commit. AppKit tells no change for its marked text.
- (void)controlTextDidChange:(NSNotification *)notification {
    const BOOL composing = self.composing;
    const BOOL changed = composing != _wasComposing;
    _wasComposing = composing;
    if (![self reportIfChanged] && changed && self.onComposingChanged) self.onComposingChanged();
}

// Marked text moves the editor's selection, which is all AppKit tells of a composition before its commit. Read a hop later:
// the editor tells an abandoned composition's end before its marked text is gone, and a commit's before its text change.
- (void)selectionChanged:(NSNotification *)notification {
    if (notification.object != _field.currentEditor || !(self.composing || _wasComposing) || _composingRead) return;
    _composingRead = YES;
    __weak JLSearchBar *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf readComposing];
    });
}

- (void)readComposing {
    _composingRead = NO;
    const BOOL composing = self.composing;
    if (composing == _wasComposing) return;
    _wasComposing = composing;
    // One that ended in another text with no change told (its marked text kept by unmarkText) is a change all the same.
    if (!composing && [self reportIfChanged]) return;
    if (self.onComposingChanged) self.onComposingChanged();
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return self.onPreferences ? simplaylist::menuWithPreferences(self, event, self, @selector(preferencesChosen:)) : nil;
}

- (void)preferencesChosen:(id)sender {
    if (self.onPreferences) self.onPreferences();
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
    if (commandSelector == @selector(moveRight:) || commandSelector == @selector(moveLeft:)) {
        const NSRange caret = textView.selectedRange;
        if (caret.length > 0 || caret.location != textView.string.length || textView.hasMarkedText) return NO;
        // A key held to reach the end mustn't run on into the sources.
        NSEvent *event = NSApp.currentEvent;
        if (event.type == NSEventTypeKeyDown && event.isARepeat) return NO;
        return self.onSourceKey && self.onSourceKey(commandSelector == @selector(moveRight:) ? 1 : -1);
    }
    if (commandSelector == @selector(moveDown:) || commandSelector == @selector(moveUp:)) {
        return self.onStep && self.onStep(commandSelector == @selector(moveDown:) ? 1 : -1, keyIn(textView));
    }
    if (commandSelector == @selector(insertTab:)) {
        return self.onTab && tabGoesToTracks(keyIn(textView)) && self.onTab();
    }
    return NO;
}

@end
