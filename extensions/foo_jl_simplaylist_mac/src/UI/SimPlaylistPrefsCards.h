//
//  SimPlaylistPrefsCards.h
//  foo_simplaylist_mac
//
//  The Preferences page's layout helpers (p9-design P9-3, P9-D5): columns of cards on a flipped page, as Waveform
//  Seekbar's preferences lay theirs out. The constants and the first seven methods are copied from origin/main's
//  extensions/foo_jl_wave_seekbar_mac/src/UI/WaveformPreferences.mm with the same bodies, except that:
//  - a control's target is the target given at init, not the helper (they were the page controller's own methods there);
//  - addCheckbox: takes its action (it was always checkboxChanged: there), and a nil hint adds 8 pt instead of the hint
//    row and the row gap after it (29 pt in all, against 47 with a one-line hint).
//  The others are SimPlaylist's own: a subsection title, a text field, a value label right of a heading, a right-aligned
//  button, an orange warning box, and a (?) help button with its popover.
//
//  Each add... method lays one control out at x and y in the page's flipped coordinates, adds it to the page, and
//  either returns the y below it (y taken by value) or advances *y past it (y taken by pointer). The page's owner keeps
//  the helper alive while it lays out; a help button's target is this class itself, so its popover works whatever
//  happens to the helper after.
//
//  No SDK (Scripts/check_sdk_free.sh): AppKit only. Tested offscreen, with no window, by
//  Tests/SimPlaylistPrefsCardsTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

namespace simplaylist::prefs_cards {

inline constexpr CGFloat kMargin = 20.0;
inline constexpr CGFloat kColumnGap = 16.0;
inline constexpr CGFloat kColumnWidth = 302.0;
// 660 for two columns
constexpr CGFloat pageWidth(int columns) {
    return 2 * kMargin + columns * kColumnWidth + (columns - 1) * kColumnGap;
}
inline constexpr CGFloat kCardGap = 16.0;
inline constexpr CGFloat kCardPad = 14.0;
inline constexpr CGFloat kRowGap = 12.0;
inline constexpr CGFloat kHintIndent = 20.0;  // under a checkbox's title

}  // namespace simplaylist::prefs_cards

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistPrefsCards : NSObject

// flippedPage: the view the controls go in, flipped (y grows down). target: every control's target.
- (instancetype)initWithPage:(NSView *)flippedPage target:(nullable id)target NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSView *page;
@property (nonatomic, readonly, weak, nullable) id target;

#pragma mark Copied from Waveform Seekbar's preferences

// A card's box goes in behind controls already laid out from top to bottom: NSBoxCustom, no title, radius 8, a 1 pt
// separatorColor border, labelColor at 0.035 as its fill. Returns the box's bottom edge.
- (CGFloat)closeCardAtX:(CGFloat)x top:(CGFloat)top bottom:(CGFloat)bottom width:(CGFloat)width;

// In capitals, 11 pt medium, secondaryLabelColor, kern 0.6. Returns y below it plus 10.
- (CGFloat)addCardTitle:(NSString *)title x:(CGFloat)x y:(CGFloat)y;

// 13 pt, 17 high. Returns y + 21.
- (CGFloat)addHeading:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width;

// 11 pt secondaryLabelColor, wrapped to the width; lines reserves height (14 pt a line) for text that changes.
- (NSTextField *)addHint:(NSString *)text x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width lines:(int)lines;

// At x - 2, width + 4 wide, 26 high. Advances 30.
- (NSPopUpButton *)addPopup:(NSArray<NSString *> *)titles
                     action:(nullable SEL)action
                          x:(CGFloat)x
                          y:(CGFloat *)y
                      width:(CGFloat)width;

// 18 high, advances 21; then the hint indented kHintIndent and kRowGap, or for a nil hint 8.
- (NSButton *)addCheckbox:(NSString *)title
                     hint:(nullable NSString *)hint
                        x:(CGFloat)x
                        y:(CGFloat *)y
                    width:(CGFloat)width
                   action:(nullable SEL)action;

// 11 pt, in the frame given.
- (NSTextField *)addSmallLabel:(NSString *)text frame:(NSRect)frame;

#pragma mark SimPlaylist's own

// 12 pt semibold labelColor, 16 high, 4 pt below y. Returns y + 4 + 22.
- (CGFloat)addSubsection:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width;

// An editable field holding text, 22 high, its delegate the target when the target is an NSTextFieldDelegate.
// Advances 26.
- (NSTextField *)addTextField:(NSString *)text
                  placeholder:(nullable NSString *)placeholder
                            x:(CGFloat)x
                            y:(CGFloat *)y
                        width:(CGFloat)width;

// 13 pt secondaryLabelColor, right-aligned, 60 wide, at the right end of a heading's row: x, y and width are the
// heading's. The heading then needs a width 64 less, so the two don't overlap.
- (NSTextField *)addValueLabel:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width;

// A push button sized to fit its title, its right edge at x + width, its top at y. Doesn't advance: it sits on a row
// the caller lays out.
- (NSButton *)addRightButton:(NSString *)title
                      action:(nullable SEL)action
                           x:(CGFloat)x
                           y:(CGFloat)y
                       width:(CGFloat)width;

// An orange box (NSBoxCustom, radius 6, systemOrangeColor at 0.10 inside and 0.35 for its 1 pt border) holding the SF
// Symbol exclamationmark.triangle.fill tinted orange, then the text in 11 pt labelColor, wrapped and indented 20 from
// the box's padding. lead, when given, comes first in semibold. Advances the box's height.
- (NSBox *)addWarningBox:(NSString *)text
                    lead:(nullable NSString *)lead
                       x:(CGFloat)x
                       y:(CGFloat *)y
                   width:(CGFloat)width;

// A (?) button, NSBezelStyleHelpButton, 21 x 21, 6 pt right of the anchor and centred on it vertically, in the anchor's
// superview; its accessibility label "Help: <topic>". An anchor that is a control is first narrowed to the width its
// text needs (never widened), so the button sits right after the words and on nothing. A click shows text in the
// button's popover, a second click closes it.
- (NSButton *)addHelpButtonAfter:(NSView *)anchor text:(NSString *)text topic:(NSString *)topic;

// The help button's popover, made on its first call and the same object after: transient, its text in 12 pt, 340 wide
// with 14 pt insets. Shown under the button (NSRectEdgeMaxY) by a click, only while the button is in a window.
+ (NSPopover *)helpPopoverForButton:(NSButton *)button;

@end

NS_ASSUME_NONNULL_END
