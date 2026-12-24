//
//  SimPlaylistView+Edit.mm
//  foo_simplaylist_mac
//
//  In-place tag editing (SimPlaylistView+Edit.h; S47).
//
//  How the field ends. A flag isn't needed to end it once: -edit_detachField empties the state and the field's delegate
//  first, so whatever AppKit reports while the field goes finds nothing open.
//  - Return saves and gives the view the focus; a text the delegate refuses leaves the field open. Esc closes it.
//  - The focus lost is the user leaving, unless the view has gone with it: AppKit ends the editing before it tells the view
//    that it leaves its window. So the save comes a main-queue turn later, if the view is still there to be seen.
//  - Every other end is -edit_cancel: nothing saved. A window left with no first responder by it gets the view back.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView+Edit.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistViewDrawing.h"
#import "../Core/ColumnDefinition.h"
#include "simplaylist/TagEditRules.h"
#include "../Core/CoreNames.h"
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <vector>

using simplaylist::TextCell;
using simplaylist::TextPlace;

namespace {

constexpr CGFloat kHitWidth = 24;        // a lone "?" can be hit
constexpr CGFloat kBorder = 1;
constexpr CGFloat kEditorPadding = 2;    // NSTextFieldCell's, on either side of its text
constexpr CGFloat kFieldPadding = 2;     // over and under the text
constexpr NSTimeInterval kPrepareTimeout = 2;

// The Rows style's two lines, which aren't columns: the patterns are kRowsTextPatterns' (SimPlaylistColumnsController.mm).
struct ColumnText {
    NSString *identifier = nil;
    NSString *pattern = nil;
};

bool sameColumns(NSArray<ColumnDefinition *> *a, NSArray<ColumnDefinition *> *b) {
    if (a.count != b.count) return false;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (![a[i].identifier ?: @"" isEqualToString:b[i].identifier ?: @""] || ![a[i].pattern isEqualToString:b[i].pattern]) {
            return false;
        }
    }
    return true;
}

}  // namespace

@implementation SimPlaylistTagEdit
@end

#pragma mark - The field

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

@interface SimPlaylistView (EditField) <NSTextFieldDelegate>
@end

@implementation SimPlaylistView (Edit)

#pragma mark - The texts

- (ColumnText)edit_columnAt:(const TextPlace &)place {
    if (!place) return {};
    if (place.place == BrowserLinks::kTitleLinePlace) return {@"builtin.title", @"%title%"};
    if (place.place == BrowserLinks::kArtistLinePlace) return {@"builtin.artist", @"[%artist%]"};
    NSArray<ColumnDefinition *> *columns =
        self.displayStyle == simplaylist::kDisplayStyleRows ? [self rows_shownColumns] : self.columns;
    if (place.place < 0 || place.place >= (int)columns.count) return {};
    ColumnDefinition *column = columns[(NSUInteger)place.place];
    return {column.identifier ?: @"", column.pattern};
}

- (TextCell)edit_cellAt:(const TextPlace &)place {
    return self.displayStyle == simplaylist::kDisplayStyleRows ? [self rows_cellForIndex:place.index place:place.place text:nil]
                                                               : [self cellForIndex:place.index column:place.place text:nil];
}

- (TextPlace)edit_placeAt:(NSPoint)point {
    if (self.displayStyle == simplaylist::kDisplayStyleGrid || !NSPointInRect(point, self.bounds)) return {};
    const NSInteger row = [self rowAtPoint:point];
    const NSInteger index = row < 0 ? -1 : [self playlistIndexForRow:row];
    if (index < 0) return {};
    std::vector<int> places;
    if (self.displayStyle == simplaylist::kDisplayStyleRows) {
        const NSInteger column = [self rows_columnAtX:point.x index:index];
        if (column >= 0) places = {(int)column};
        else places = {BrowserLinks::kTitleLinePlace, BrowserLinks::kArtistLinePlace};
    } else {
        const NSInteger column = [self columnAtX:point.x];
        if (column >= 0) places = {(int)column};
    }
    for (int number : places) {
        const TextPlace place{index, number};
        const ColumnText column = [self edit_columnAt:place];
        if (!TagEdit::columnField(column.identifier.UTF8String ?: "", column.pattern.UTF8String ?: "")) continue;
        const TextCell cell = [self edit_cellAt:place];
        NSSize hit = NSMakeSize(std::max(NSWidth(cell.text), kHitWidth), NSHeight(cell.text));
        if (NSIsEmptyRect(cell.text)) {
            // Rows leaves a column's missing value blank, with nothing to aim at: its whole slot takes the click, so a tag
            // can be added there.
            if (self.displayStyle != simplaylist::kDisplayStyleRows || number < 0 || NSIsEmptyRect(cell.cell)) continue;
            hit = cell.cell.size;
        }
        if (NSPointInRect(point, simplaylist::drawing::textRectInCell(hit, cell.cell, cell.alignment))) return place;
    }
    return {};
}

#pragma mark - The press

- (NSInteger)edit_currentPress {
    NSEvent *event = NSApp.currentEvent;
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            return event.eventNumber;
        default:
            return -1;
    }
}

- (void)edit_becameFirstResponder {
    _edit.focusingPress = [self edit_currentPress];
}

- (void)edit_pressedAt:(NSPoint)inWindow event:(NSEvent *)event {
    _edit.pressed = [self edit_placeAt:[self convertPoint:inWindow fromView:nil]];
    _edit.pressModifiers = event.modifierFlags;
    const bool focused = _edit.focusingPress >= 0 && event.eventNumber == _edit.focusingPress;
    _edit.wasOnlySelected = !focused && _edit.pressed && self.selectedIndices.count == 1 &&
                            [self.selectedIndices containsIndex:(NSUInteger)_edit.pressed.index];
}

- (void)edit_dropPressed {
    _edit.pressed = {};
    _edit.wasOnlySelected = false;
}

#pragma mark - Asking for the tag

- (void)edit_waitBegins:(TextPlace)place {
    _edit.asked = place;
    _edit.track = [self trackAtPlaylistIndex:place.index];
}

- (void)edit_dropAsked {
    _edit.asked = {};
    _edit.track = nil;
    _edit.preparing = false;
    _edit.serial++;
}

// The wait's monitor goes on until the answer: what would have cancelled the wait drops it.
- (void)edit_prepareAt:(NSTimeInterval)now {
    const TextPlace place = _edit.asked;
    const ColumnText column = [self edit_columnAt:place];
    id<SimPlaylistViewDelegate> delegate = self.delegate;
    if (!column.identifier || !delegate) {
        [self links_cancelPending];
        return;
    }
    _edit.preparing = true;
    const uint64_t serial = ++_edit.serial;
    [self links_waitUntil:now + kPrepareTimeout from:now];
    __weak SimPlaylistView *weakSelf = self;
    [delegate playlistView:self
        prepareTagEditOfColumnId:column.identifier
                         pattern:column.pattern
                 atPlaylistIndex:place.index
                      completion:^(SimPlaylistTagEdit *edit) {
        [weakSelf edit_answered:serial with:edit];
    }];
}

- (void)edit_answered:(uint64_t)serial with:(nullable SimPlaylistTagEdit *)edit {
    if (!_edit.preparing || serial != _edit.serial) return;
    const TextPlace place = _edit.asked;
    [self links_cancelPending];
    if (edit) [self edit_open:edit at:place];
}

#pragma mark - The open field

- (void)edit_open:(SimPlaylistTagEdit *)edit at:(TextPlace)place {
    [self edit_cancel];
    const TextCell cell = [self edit_cellAt:place];
    if (NSIsEmptyRect(cell.cell)) return;
    SimPlaylistTagField *field = [[SimPlaylistTagField alloc] initWithFrame:NSZeroRect];
    field.font = cell.font;
    field.alignment = cell.alignment;
    field.bezeled = NO;
    field.bordered = NO;
    field.drawsBackground = YES;
    field.backgroundColor = NSColor.textBackgroundColor;
    field.textColor = NSColor.textColor;
    field.focusRingType = NSFocusRingTypeNone;
    field.editable = YES;
    field.selectable = YES;
    field.usesSingleLineMode = YES;
    field.lineBreakMode = NSLineBreakByClipping;
    field.cell.scrollable = YES;
    field.placeholderString = edit.placeholder;
    field.stringValue = edit.text;
    field.accessibilityLabel = edit.trackTitle.length
                                   ? [NSString stringWithFormat:@"Edit %@ of %@", edit.fieldName, edit.trackTitle]
                                   : [NSString stringWithFormat:@"Edit %@", edit.fieldName];
    field.delegate = self;

    _edit.field = field;
    _edit.edit = edit;
    _edit.place = place;
    if (self.linksOffered) [self links_mouseGone];
    [self addSubview:field];
    [self edit_placeField];
    // It selects its text as it takes the focus. Asking it to again would end the editing it has begun.
    if (self.window && ![self.window makeFirstResponder:field]) [self edit_cancel];
}

// Its text over the cell's, the border in the cell's margin, within the row. Where the cell can't be told now, as with no
// text yet for a Rows row, the field stays as it is beside its row.
- (void)edit_placeField {
    if (!_edit.field) return;
    const NSInteger row = [self rowForPlaylistIndex:_edit.place.index];
    if (row < 0) {
        [self edit_cancel];
        return;
    }
    const NSRect rowRect = [self rectForRow:row];
    const TextCell cell = [self edit_cellAt:_edit.place];
    NSRect frame = _edit.field.frame;
    if (NSIsEmptyRect(cell.cell)) {
        frame.origin.y = NSMinY(rowRect) + _edit.offsetInRow;
    } else {
        frame = NSInsetRect(cell.cell, -(kBorder + kEditorPadding), -kFieldPadding);
        const CGFloat top = std::max(NSMinY(frame), NSMinY(rowRect)), bottom = std::min(NSMaxY(frame), NSMaxY(rowRect));
        frame.origin.y = top;
        frame.size.height = bottom - top;
        _edit.offsetInRow = top - NSMinY(rowRect);
    }
    if (!NSEqualRects(frame, _edit.field.frame)) _edit.field.frame = frame;
}

- (void)edit_tracksMayHaveChanged {
    if (_edit.asked) {
        id track = _edit.track;
        if (!track || ![track isEqual:[self trackAtPlaylistIndex:_edit.asked.index]]) [self links_cancelPending];
    }
    if (_edit.field && ![self.delegate playlistView:self tagEdit:_edit.edit isAtPlaylistIndex:_edit.place.index]) {
        [self edit_cancel];
    }
}

- (void)edit_columnsChangedFrom:(NSArray<ColumnDefinition *> *)before
                             to:(NSArray<ColumnDefinition *> *)after
                        inStyle:(NSInteger)style {
    if ((!_edit.field && !_edit.asked) || self.displayStyle != style) return;
    if (sameColumns(before, after)) {
        [self edit_placeField];
        return;
    }
    if (_edit.asked) [self links_cancelPending];
    [self edit_cancel];
}

#pragma mark - The end

- (SimPlaylistTagField *)edit_detachField {
    SimPlaylistTagField *field = _edit.field;
    field.delegate = nil;
    _edit.field = nil;
    _edit.edit = nil;
    _edit.place = {};
    return field;
}

- (NSString *)edit_typedText {
    return [_edit.field.currentEditor.string copy] ?: _edit.field.stringValue;
}

- (void)edit_closeToView {
    const BOOL focused = _edit.field.hasFocus;
    SimPlaylistTagField *field = [self edit_detachField];
    if (focused) [self.window makeFirstResponder:self];
    [field removeFromSuperview];
}

- (void)edit_return {
    SimPlaylistTagEdit *edit = _edit.edit;
    if ([self.delegate playlistView:self saveTagEdit:edit text:[self edit_typedText]] && _edit.edit == edit) [self edit_closeToView];
}

- (void)edit_cancel {
    if (!_edit.field) return;
    NSWindow *window = self.window;
    const BOOL focused = _edit.field.hasFocus;
    [[self edit_detachField] removeFromSuperview];
    if (!focused) return;
    // A turn later, as this can come in the middle of an open, which the view's focus would have to know about.
    __weak SimPlaylistView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistView *view = weakSelf;
        if (view.window && view.window == window && !view.isHiddenOrHasHiddenAncestor && window.firstResponder == window) {
            [window makeFirstResponder:view];
        }
    });
}

// The field itself goes a turn later too: this can come from within its editor's own end.
- (void)edit_saveAfterThisTurn {
    SimPlaylistTagEdit *edit = _edit.edit;
    NSString *text = [self edit_typedText];
    SimPlaylistTagField *field = [self edit_detachField];
    NSWindow *window = self.window;
    const uint64_t away = _edit.away;
    __weak SimPlaylistView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [field removeFromSuperview];
        SimPlaylistView *view = weakSelf;
        if (!view || view->_edit.away != away || view.window != window || view.isHiddenOrHasHiddenAncestor) return;
        [view.delegate playlistView:view saveTagEdit:edit text:text];
    });
}

- (void)edit_userLeft {
    if (!_edit.field) return;
    const BOOL focused = _edit.field.hasFocus;
    [self edit_saveAfterThisTurn];
    if (focused) [self.window makeFirstResponder:self];
}

@end

@implementation SimPlaylistView (EditField)

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (_edit.field && notification.object == _edit.field) [self edit_saveAfterThisTurn];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!_edit.field || control != _edit.field) return NO;
    if (command == @selector(insertNewline:)) {
        [self edit_return];
        return YES;
    }
    if (command == @selector(cancelOperation:)) {
        [self edit_closeToView];
        return YES;
    }
    // Tab goes nowhere, and Option and Control put no line break or tab into a tag.
    return command == @selector(insertTab:) || command == @selector(insertBacktab:) ||
           command == @selector(insertTabIgnoringFieldEditor:) || command == @selector(insertNewlineIgnoringFieldEditor:) ||
           command == @selector(insertLineBreak:);
}

@end
