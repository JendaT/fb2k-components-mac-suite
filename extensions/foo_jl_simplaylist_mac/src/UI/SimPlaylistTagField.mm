//
//  SimPlaylistTagField.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistTagField.h"
#import "../../../../shared/UIStyles.h"

static const CGFloat kBorder = 1;
static const CGFloat kFieldPadding = 2;  // over and under the text, as TagEditSession's frame has it

@interface SimPlaylistTagEditor : NSTextView
@end

@implementation SimPlaylistTagEditor {
    NSUndoManager *_undo;
}

- (instancetype)init {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _undo = [[NSUndoManager alloc] init];
    self.fieldEditor = YES;
    self.richText = NO;
    self.importsGraphics = NO;
    self.allowsUndo = YES;
    self.automaticQuoteSubstitutionEnabled = NO;
    self.automaticDashSubstitutionEnabled = NO;
    self.automaticTextReplacementEnabled = NO;
    self.automaticSpellingCorrectionEnabled = NO;
    self.automaticDataDetectionEnabled = NO;
    self.automaticLinkDetectionEnabled = NO;
    self.continuousSpellCheckingEnabled = NO;
    self.smartInsertDeleteEnabled = NO;
    return self;
}

// Not the window's, which the rest of the window's fields use.
- (NSUndoManager *)undoManager {
    return _undo;
}

@end

// The text inset from the border, for the draw and the editor alike.
@interface SimPlaylistTagFieldCell : NSTextFieldCell
@end

@implementation SimPlaylistTagFieldCell {
    SimPlaylistTagEditor *_editor;
}

- (NSTextView *)fieldEditorForView:(NSView *)controlView {
    if (!_editor) _editor = [[SimPlaylistTagEditor alloc] init];
    return _editor;
}

- (NSRect)drawingRectForBounds:(NSRect)rect {
    return NSInsetRect(rect, kBorder, kFieldPadding);
}

// AppKit gives the editor the cell's whole frame.
- (void)editWithFrame:(NSRect)rect inView:(NSView *)view editor:(NSText *)editor delegate:(id)delegate event:(NSEvent *)event {
    [super editWithFrame:[self drawingRectForBounds:rect] inView:view editor:editor delegate:delegate event:event];
}

- (void)selectWithFrame:(NSRect)rect inView:(NSView *)view editor:(NSText *)editor delegate:(id)delegate
                  start:(NSInteger)start length:(NSInteger)length {
    [super selectWithFrame:[self drawingRectForBounds:rect] inView:view editor:editor delegate:delegate start:start
                    length:length];
}

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)controlView {
    [super drawWithFrame:frame inView:controlView];
    [fb2k_ui::accentColor() setFill];
    NSFrameRectWithWidth(frame, kBorder);
}

@end

@implementation SimPlaylistTagField

+ (Class)cellClass {
    return [SimPlaylistTagFieldCell class];
}

- (BOOL)hasFocus {
    NSText *editor = self.currentEditor;
    return editor && self.window.firstResponder == editor;
}

// Cmd+Z and Cmd+Shift+Z are the typing's, with nothing left to undo too: foobar2000's own Undo would change the playlist.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    const NSUInteger modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask & ~NSEventModifierFlagCapsLock;
    const BOOL redo = modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift);
    if (![self hasFocus] || (!redo && modifiers != NSEventModifierFlagCommand) ||
        ![event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"z"]) {
        return [super performKeyEquivalent:event];
    }
    NSUndoManager *undo = self.currentEditor.undoManager;
    if (redo && undo.canRedo) [undo redo];
    if (!redo && undo.canUndo) [undo undo];
    return YES;
}

@end
