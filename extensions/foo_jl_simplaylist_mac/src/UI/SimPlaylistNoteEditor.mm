//
//  SimPlaylistNoteEditor.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistNoteEditor.h.
//

#import "SimPlaylistNoteEditor.h"
#include "simplaylist/NoteLook.h"
#include "simplaylist/PlaylistNotes.h"

#include <string_view>

@interface SimPlaylistNoteEditor () <NSTextViewDelegate>
@end

@implementation SimPlaylistNoteEditor

- (instancetype)initWithTitle:(NSString *)title
                         text:(NSString *)text
                        style:(NSString *)style
                      problem:(nullable NSString *)problem {
    self = [super init];
    if (self) {
        _alert = [[NSAlert alloc] init];
        _alert.messageText = title;
        _alert.informativeText = problem ?: @"Shown on one line between the tracks. A sticky note shows more, and its folded corner resizes it. Option+Return starts a new line.";
        [_alert addButtonWithTitle:@"Save"];
        [_alert addButtonWithTitle:@"Cancel"];

        NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 380, 146)];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 34, 380, 112)];
        scroll.borderType = NSBezelBorder;
        scroll.hasVerticalScroller = YES;
        const NSSize inside = scroll.contentSize;
        _textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, inside.width, inside.height)];
        _textView.minSize = inside;
        _textView.maxSize = NSMakeSize(inside.width, CGFLOAT_MAX);
        _textView.verticallyResizable = YES;
        _textView.horizontallyResizable = NO;
        _textView.richText = NO;
        _textView.allowsUndo = YES;
        _textView.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
        _textView.textContainerInset = NSMakeSize(2, 4);
        _textView.accessibilityLabel = @"Note";
        _textView.string = text;
        _textView.delegate = self;
        scroll.documentView = _textView;
        [accessory addSubview:scroll];

        NSTextField *label = [NSTextField labelWithString:@"Style:"];
        [label sizeToFit];
        label.frameOrigin = NSMakePoint(0, 5);
        [accessory addSubview:label];
        _stylePopUp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(NSMaxX(label.frame) + 6, 0, 160, 26) pullsDown:NO];
        _stylePopUp.accessibilityLabel = @"Style";
        for (const jl::simplaylist::NoteStyle &known : jl::simplaylist::noteStyles()) [self addStyle:@(known.name) title:@(known.title)];
        NSInteger current = [_stylePopUp indexOfItemWithRepresentedObject:style];
        if (current < 0) {  // from a later version
            [self addStyle:style title:style];
            current = _stylePopUp.numberOfItems - 1;
        }
        [_stylePopUp selectItemAtIndex:current];
        [accessory addSubview:_stylePopUp];

        _alert.accessoryView = accessory;
        _alert.window.initialFirstResponder = _textView;
        [self updateSave];
    }
    return self;
}

- (void)addStyle:(NSString *)name title:(NSString *)title {
    // Straight into the menu, as the pop-up's own method drops an item of the same title.
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    item.representedObject = name;
    [_stylePopUp.menu addItem:item];
}

- (NSString *)text {
    return [_textView.string copy];
}

- (NSString *)style {
    return _stylePopUp.selectedItem.representedObject;
}

- (BOOL)run {
    return [_alert runModal] == NSAlertFirstButtonReturn;
}

// Save is off for a text the notes wouldn't take: a blank one, or one that's too long.
- (void)updateSave {
    NSData *bytes = [_textView.string dataUsingEncoding:NSUTF8StringEncoding];
    _alert.buttons.firstObject.enabled =
        bytes && jl::simplaylist::noteTextAllowed(std::string_view((const char *)bytes.bytes, bytes.length));
}

#pragma mark - NSTextViewDelegate

- (void)textDidChange:(NSNotification *)notification {
    [self updateSave];
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(insertNewline:)) {
        [_alert.buttons.firstObject performClick:nil];  // nothing while it's off
        return YES;
    }
    if (command == @selector(insertTab:)) {
        [textView.window selectNextKeyView:nil];
        return YES;
    }
    if (command == @selector(insertBacktab:)) {
        [textView.window selectPreviousKeyView:nil];
        return YES;
    }
    return NO;
}

@end
