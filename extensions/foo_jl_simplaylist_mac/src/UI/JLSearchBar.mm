//
//  JLSearchBar.mm
//  foo_simplaylist_mac
//

#import "JLSearchBar.h"
#import "PreferencesMenu.h"

#include "Bridge.h"
#include "simplaylist/SearchField.h"

#include <optional>
#include <string>

namespace {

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

std::optional<SearchFieldKey> fieldKey(SEL command) {
    if (command == @selector(insertNewline:)) return SearchFieldKey::Return;
    if (command == @selector(cancelOperation:)) return SearchFieldKey::Escape;
    if (command == @selector(moveRight:)) return SearchFieldKey::Right;
    if (command == @selector(moveLeft:)) return SearchFieldKey::Left;
    if (command == @selector(moveDown:)) return SearchFieldKey::Down;
    if (command == @selector(moveUp:)) return SearchFieldKey::Up;
    if (command == @selector(insertTab:)) return SearchFieldKey::Tab;
    return std::nullopt;
}

struct BarEvents final : SearchFieldEvents {
    __weak JLSearchBar *weakBar = nil;

    void textChanged(const std::string &) override {
        JLSearchBar *bar = weakBar;
        // The field's own: made anew from the core's, it would lack a byte order mark in front that bar.text has.
        if (bar.onTextChanged) bar.onTextChanged(bar.text);
    }
    void composingChanged() override {
        JLSearchBar *bar = weakBar;
        if (bar.onComposingChanged) bar.onComposingChanged();
    }
    void clearText() override { weakBar.field.stringValue = @""; }
    void returnPressed() override {
        JLSearchBar *bar = weakBar;
        if (bar.onReturn) bar.onReturn();
    }
    void escapeWhenEmpty() override {
        JLSearchBar *bar = weakBar;
        if (bar.onEscapeWhenEmpty) bar.onEscapeWhenEmpty();
    }
    bool step(int delta, SourceKey how) override {
        JLSearchBar *bar = weakBar;
        return bar.onStep && bar.onStep(delta, how);
    }
    bool tab() override {
        JLSearchBar *bar = weakBar;
        return bar.onTab && bar.onTab();
    }
    bool sourceKey(int delta) override {
        JLSearchBar *bar = weakBar;
        return bar.onSourceKey && bar.onSourceKey(delta);
    }
};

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
    BarEvents _events;
    std::optional<SearchFieldModel> _model;
}

+ (CGFloat)preferredHeight {
    return SearchFieldModel::kBarHeight;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _events.weakBar = self;
        _model.emplace(_events);
        JLSearchBarField *field = [[JLSearchBarField alloc] initWithFrame:NSZeroRect];
        __weak JLSearchBar *weakSelf = self;
        field.onBecameFirstResponder = ^{
            [weakSelf focusMayHaveChanged];
        };
        _field = field;
        _field.placeholderString = @(SearchFieldModel::kLabel);
        _field.delegate = self;
        _field.target = self;
        _field.action = @selector(fieldAction:);
        _field.sendsWholeSearchString = NO;
        _field.sendsSearchStringImmediately = YES;
        _field.recentsAutosaveName = nil;
        _field.maximumRecents = 0;
        [_field setAccessibilityLabel:@(SearchFieldModel::kLabel)];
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

// Frames only: nothing here constrains the bar's size.
- (void)placeField {
    _field.frame = jl::cg(SearchFieldModel::place(jl::size(self.bounds.size), _field.fittingSize.height));
}

- (NSSearchField *)field {
    return _field;
}

- (NSString *)text {
    return _field.stringValue ?: @"";
}

- (void)setText:(NSString *)text {
    _field.stringValue = text ?: @"";
    _model->setText(jl::str(_field.stringValue));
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

- (BOOL)composing {
    NSText *editor = _field.currentEditor;
    return [editor isKindOfClass:[NSTextView class]] && [(NSTextView *)editor hasMarkedText];
}

- (BOOL)hasComposedCharacters:(NSUInteger)count {
    return SearchFieldModel::hasCharacters(jl::str(self.text), count);
}

- (void)controlTextDidChange:(NSNotification *)notification {
    _model->edited(jl::str(self.text), self.composing);
}

// Marked text moves the editor's selection, which is all AppKit tells of a composition before its commit.
- (void)selectionChanged:(NSNotification *)notification {
    if (notification.object != _field.currentEditor || !_model->caretMoved(self.composing)) return;
    __weak JLSearchBar *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf readComposing];
    });
}

- (void)readComposing {
    _model->read(jl::str(self.text), self.composing);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return self.onPreferences ? simplaylist::menuWithPreferences(self, event, self, @selector(preferencesChosen:)) : nil;
}

- (void)preferencesChosen:(id)sender {
    if (self.onPreferences) self.onPreferences();
}

// The field's cancel button clears the text through its action, not as an edit.
- (void)fieldAction:(id)sender {
    _model->changed(jl::str(self.text));
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    const std::optional<SearchFieldKey> key = fieldKey(commandSelector);
    if (!key) return NO;
    const NSRange caret = textView.selectedRange;
    const bool atEnd = caret.length == 0 && caret.location == textView.string.length;
    return _model->key(*key, keyIn(textView), jl::str(self.text), atEnd);
}

@end
