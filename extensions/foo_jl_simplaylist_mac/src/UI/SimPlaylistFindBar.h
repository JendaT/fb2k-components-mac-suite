//
//  SimPlaylistFindBar.h
//  foo_simplaylist_mac
//
//  A panel's find bar (H4, unified-search design S37): Cmd+F in the panel opens it at the panel's top, over the band and
//  the column header (core/simplaylist/fb2k/PanelControllerFind.cpp). A search field, "n of m", previous and next buttons and Done.
//  It reports the text on every change and its keys: Return the next match, Shift+Return the previous one, Esc. Cmd+G,
//  Cmd+Shift+G and Cmd+F work here while the field has the focus; the view's own Cmd+G and Cmd+Shift+G while it has.
//  Typing goes through the field editor as anywhere in AppKit, so the probe's search_flow trial types with its
//  insertText: and presses Return with insertNewline:, as it does in jl_search's field.
//
//  SDK-free: checked by Scripts/check_sdk_free.sh. Main thread only.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistFindBar : NSView

// The bar's height; the field sits centred in it.
+ (CGFloat)preferredHeight;

@property (nonatomic, readonly) NSSearchField *field;

// The text. Setting it reports nothing.
@property (nonatomic, copy) NSString *text;

// What the bar says right of the field: "3 of 12", "No matches", ... (core/simplaylist/PlaylistFind.h, statusText).
@property (nonatomic, copy) NSString *status;
// Previous and next take clicks only with matches to go to.
@property (nonatomic) BOOL canStep;
// Drawn as the column header's background is: translucent over a glass panel, opaque otherwise.
@property (nonatomic) BOOL glassBackground;

// Every change of the text, typed, pasted, or cleared by the field's cancel button. Once per change.
@property (nonatomic, copy, nullable) void (^onTextChanged)(NSString *text);
// Return, Cmd+G and the next button (backward NO); Shift+Return, Cmd+Shift+G and the previous button (backward YES).
@property (nonatomic, copy, nullable) void (^onStep)(BOOL backward);
// Esc in the field: close, and the current match selected.
@property (nonatomic, copy, nullable) void (^onEscape)(void);
// The Done button: close.
@property (nonatomic, copy, nullable) void (^onDone)(void);

// Makes the field first responder with its text selected.
- (void)focusSelectingAll;
// Whether the window's first responder is the field or its editor.
- (BOOL)hasFocus;

@end

NS_ASSUME_NONNULL_END
