//
//  JLSearchBar.h
//  foo_simplaylist_mac
//
//  The jl_search element's field (unified-search design 2.3, 3.3; U2-1): an NSSearchField in a bar of fixed height.
//  It reports the text on every change, and the field's own keys: Return, Esc on an empty field (Esc with text clears
//  it, reported as a change), Down, Up and Tab. Typing goes through the field editor as anywhere in AppKit, so the probe's
//  search_flow trial types with the field editor's insertText: and presses Return with insertNewline:.
//
//  U3-1: it reports focus coming and going (the field made first responder, its editing begun or ended), for the
//  element's cover rule, which reads the window's first responder again a hop later; and it takes focus back from the
//  result rows with the text kept, the caret at its end (Up on the first row, Esc in the rows).
//
//  S43 (K2): it says whether an input method is composing in it (marked text), tells a hop after that changed when no text
//  change told it, and counts the text's characters as the user sees them. AppKit tells no text change for marked text, so
//  onTextChanged comes at the commit.
//
//  S46: Right with the caret at the text's end, and Left there, go to the element first, which moves its mark between the
//  sources; one it doesn't take moves the caret as ever. A right-click beside the field offers Preferences.
//
//  S49: Down, Up and Tab go to the element first, each with how it was pressed (core/simplaylist/SourceWalk.h); one it doesn't take is
//  AppKit's.
//
//  SDK-free: checked by Scripts/check_sdk_free.sh. Main thread only.
//

#import <Cocoa/Cocoa.h>

#include "simplaylist/SourceWalk.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLSearchBar : NSView

// The bar's height; the field sits centred in it.
+ (CGFloat)preferredHeight;

@property (nonatomic, readonly) NSSearchField *field;

// The text. Setting it reports nothing.
@property (nonatomic, copy) NSString *text;

// Every change of the text, typed, pasted, cleared by Esc or by the field's cancel button. Once per change.
@property (nonatomic, copy, nullable) void (^onTextChanged)(NSString *text);
@property (nonatomic, copy, nullable) void (^onReturn)(void);
@property (nonatomic, copy, nullable) void (^onEscapeWhenEmpty)(void);
// Down (+1) or Up (-1). YES: taken.
@property (nonatomic, copy, nullable) BOOL (^onStep)(NSInteger delta, SourceKey key);
// Tab, when it may go to the tracks (tabGoesToTracks). YES: taken; NO: AppKit's Tab.
@property (nonatomic, copy, nullable) BOOL (^onTab)(void);
// Right (+1) or Left (-1) with the caret at the end and nothing selected or composing, not a held key's repeat. YES: taken, the caret stays.
@property (nonatomic, copy, nullable) BOOL (^onSourceKey)(NSInteger delta);
// The right-click menu's "SimPlaylist Preferences…" (UI/PreferencesMenu.h); no such item with none.
@property (nonatomic, copy, nullable) void (^onPreferences)(void);
// Focus may have come or gone: the field became first responder, or its editing began or ended.
@property (nonatomic, copy, nullable) void (^onFocusChanged)(void);

// A composition began, or ended with the text as it was before it; one that ends in another text is told by onTextChanged.
@property (nonatomic, copy, nullable) void (^onComposingChanged)(void);

// Whether the field's editor has marked text: an input method is composing, and its text isn't the user's yet.
@property (nonatomic, readonly) BOOL composing;
// Whether the text, without the spaces around it, has at least count composed characters (one CJK character is one).
- (BOOL)hasComposedCharacters:(NSUInteger)count;

// Whether the window's first responder is the field or its field editor.
@property (nonatomic, readonly) BOOL hasFocus;

// Makes the field first responder with its text selected (Cmd+Shift+F, and Cmd+F in the field; design S37).
- (void)focusSelectingAll;
// Makes the field first responder with its text kept and the caret at its end (U3-1: Up and Esc from the result rows).
- (void)focusKeepingText;

@end

NS_ASSUME_NONNULL_END
