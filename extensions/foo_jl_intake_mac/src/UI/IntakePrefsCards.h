//
//  IntakePrefsCards.h
//  foo_jl_intake
//
//  The preferences page's cards (the suite's card design, as SimPlaylist and
//  Waveform Seekbar draw theirs): the styling of Waveform's helpers, from
//  SimPlaylist's copy (UI/SimPlaylistPrefsCards.h), in cards that are
//  containers. Kept in the component, as SimPlaylist keeps its copy (no
//  shared/ change). Waveform's frame placement (a y that advances, the box
//  inserted behind the page's views) is not used: each card is one NSBox
//  holding one vertical NSStackView, measured by Auto Layout, and the page
//  places the boxes (Core/IntakePrefsLayout.h).
//
//  A card:
//   - the box: NSBoxCustom, no title, radius 8, a 1 pt separatorColor
//     border, labelColor at 0.035 as its fill, its content view margins 0;
//   - the stack: translatesAutoresizingMaskIntoConstraints NO, a required
//     width of the card's width less 2 * kCardPad (274 for a 302 card), its
//     top and leading kCardPad from the box's outer edge, and no bottom pin
//     (the box's content view keeps autoresizing constraints, so a required
//     bottom pin would fight a growing text). It adds no alignment
//     constraints: each view's leading edge (and width) comes from the add
//     method that put it there;
//   - measure: the box as wide as the card and as tall as the stack's
//     fittingSize plus 2 * kCardPad (rounded up), set only when it differs.
//
//  Wrapping labels (IntakePrefsCardLabel): the wrap width is the label's
//  preferredMaxLayoutWidth AND a required width constraint on the label, set
//  together, so the width the text is measured at is the width it is drawn
//  at. The old page's label set preferredMaxLayoutWidth from its frame
//  width; a label's frame is 4 pt wider than its alignment rect (2 pt insets
//  each side), and preferredMaxLayoutWidth is the alignment rect's width, so
//  a text whose one-line width fell within those 4 pt measured one line and
//  drew two, the second cut off. A card label never takes its wrap width
//  from a frame.
//
//  Reflow: a card label tells the nearest ancestor that adopts
//  IntakePrefsReflowing whenever its intrinsic size is invalidated (text,
//  attributed text, font and wrap width changes all do that) and whenever it
//  is hidden or shown, so the page re-measures without a list of the places
//  that set a text. A label that is empty in normal use (the Test CLI result)
//  sets hidesWhenEmpty: hidden, the card's stack detaches it, so it leaves no
//  empty line under the view above it. A disclosure (addDisclosure:) tells
//  the page the same way when it opens or closes.
//
//  Paths in a hint: AppKit may break a line after any "/", so a path list
//  ("~/.bun/bin, /opt/homebrew/bin and /usr/local/bin") can end a line with
//  "/" and start the next with "usr/local/bin". IntakePrefsUnbrokenPaths
//  puts a word joiner (U+2060, zero width, no break on either side) after
//  each "/" of the displayed text; the line breaks at the spaces between the
//  paths. Only for fixed texts: a long path the user typed must still be able
//  to break. A tooltip or accessibility text set from such a label takes
//  IntakePrefsPlainText (the joiners removed).
//
//  Spacing follows Waveform's y advances: a card title 10 below, a heading
//  4, a control row 4, a checkbox 3 (then its hint), a hint 0; addRowGap
//  (12) between two settings, so a control with no hint ends 16 above the
//  next heading as on Waveform's page.
//
//  No SDK: AppKit only. Tested offscreen, with no window, by
//  Tests/IntakePrefsCardsTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "intake/IntakePrefsLayout.h"
#include "../Core/IntakeNames.h"

NS_ASSUME_NONNULL_BEGIN

// The page (or any view) that re-measures its cards when a card label's size
// may have changed.
@protocol IntakePrefsReflowing <NSObject>
// `label` changed its text, font or wrap width, or was hidden or shown; nil:
// a disclosure opened or closed. Called for each change, so the receiver
// coalesces (needsLayout) and ignores calls during its own layout pass.
- (void)prefsCardLabelDidChange:(nullable NSTextField *)label;
@end

// A wrapping label whose wrap width is fixed, never taken from its frame
// (see above), and never shorter than its lines (vertical compression
// resistance 999). Not selectable (NSTextField's wrapping label is): a hint
// ignores clicks; set selectable for a value (addValueRow does).
@interface IntakePrefsCardLabel : NSTextField
// 11 pt secondaryLabelColor, wrapping at `width`.
+ (instancetype)labelWithText:(NSString *)text wrapWidth:(CGFloat)width;
// The preferredMaxLayoutWidth, and the label's alignment-rect width: setting
// either sets both. A width of 0 or less removes the width constraint.
@property (nonatomic) CGFloat wrapWidth;
// YES: hidden while its text is empty, shown when a text is set (checked at
// once and on every text change). Default NO.
@property (nonatomic) BOOL hidesWhenEmpty;
@end

// `text` with a word joiner (U+2060) after each "/", so no line breaks inside
// a path; for the displayed text of a fixed hint (see above).
NSString *IntakePrefsUnbrokenPaths(NSString *text);
// `text` without word joiners: for a tooltip or accessibility text.
NSString *IntakePrefsPlainText(NSString *text);

// A part of a card that shows only while it is open (addDisclosure:open:).
@interface IntakePrefsDisclosure : NSObject
- (instancetype)init NS_UNAVAILABLE;
// The triangle, for the Tab order.
@property (nonatomic, readonly) NSButton *button;
// Also set by a click on the triangle or its title.
@property (nonatomic, getter=isOpen) BOOL open;
@end

// A card: an NSBox with one vertical stack, filled top to bottom by the add
// methods below. The box's origin is the page's to set; its size is
// measure's.
@interface IntakePrefsCard : NSObject

// width: the card's (302, or 620 for a wide card). The box starts at the
// origin, as wide as the card and 2 * kCardPad tall.
- (instancetype)initWithWidth:(CGFloat)width NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSBox *box;
@property (nonatomic, readonly) NSStackView *stack;
@property (nonatomic, readonly) CGFloat width;
@property (nonatomic, readonly) CGFloat contentWidth;  // width - 2 * kCardPad

// A new card width (the wide card's 620 <-> 302): the stack, every view
// added full width and every label added by addHint follow, keeping their
// indent; the box takes the width at once. Call measure after. Nothing is
// built again, so a field being edited keeps its text and field editor.
- (void)setWidth:(CGFloat)width;

// Sizes the box (width x the stack's fitting height + 2 * kCardPad, rounded
// up) when it differs; returns the height.
- (CGFloat)measure;

#pragma mark Styled content (Waveform's helpers)

// In capitals, 11 pt medium, secondaryLabelColor, kern 0.6. 10 below.
- (NSTextField *)addTitle:(NSString *)title;

// A section inside a card: 12 pt semibold labelColor (SimPlaylist's
// subsection), 4 more above it, 6 below.
- (NSTextField *)addSubsection:(NSString *)text;

// A setting's name, 13 pt, the content width. 4 below.
- (NSTextField *)addHeading:(NSString *)text;

// A heading row: the heading at the left, `view` (Browse…) right-aligned on
// the same row, centred on it; the heading truncates before it overlaps.
// 4 below. Returns the heading.
- (NSTextField *)addHeading:(NSString *)text trailingView:(NSView *)view;

// 11 pt secondaryLabelColor, wrapping at the content width less `indent`.
// 0 below.
- (IntakePrefsCardLabel *)addHint:(NSString *)text;
- (IntakePrefsCardLabel *)addHint:(NSString *)text indent:(CGFloat)indent;

// A 13 pt checkbox (3 below), then its hint kHintIndent in and the row gap;
// with a nil hint, 8 more below instead of both (11 in all).
- (NSButton *)addCheckbox:(NSString *)title
                     hint:(nullable NSString *)hint
                   target:(nullable id)target
                   action:(nullable SEL)action;

// A value row: `name` as a small label `labelWidth` wide at the left, then
// its value, 11 pt labelColor, selectable, wrapping at the content width less
// the label and the row's spacing, first baselines aligned. 4 below. Returns
// the value (empty).
- (IntakePrefsCardLabel *)addValueRow:(NSString *)name labelWidth:(CGFloat)labelWidth;

#pragma mark Any content

// `view` at `indent` from the content's left edge: fullWidth, as wide as the
// content less the indent (and so on setWidth:), else its own width, never
// past the content's right edge. `gap` below it.
- (void)addView:(NSView *)view indent:(CGFloat)indent fullWidth:(BOOL)fullWidth gap:(CGFloat)gap;

// A full-width row: `leading` from the left, `trailing` right-aligned, 8
// apart, aligned by `alignment` (NSLayoutAttributeCenterY,
// NSLayoutAttributeFirstBaseline, NSLayoutAttributeTop, ...), as tall as its
// tallest view (no view is squeezed to a shorter one's height). 4 below.
// Returns the row (a horizontal NSStackView).
- (NSStackView *)addRowWithLeading:(NSArray<NSView *> *)leading
                          trailing:(NSArray<NSView *> *)trailing
                         alignment:(NSLayoutAttribute)alignment;

// Adds `gap` below the last view added (none yet: nothing).
- (void)addGap:(CGFloat)gap;
// addGap:kRowGap: between two settings.
- (void)addRowGap;

// A row with a triangle and `title` (13 pt), 4 below. The views added from
// here to endDisclosure belong to it: hidden while it is closed, and then
// they take no room. None of them may hide itself (hidesWhenEmpty). Not
// nested.
- (IntakePrefsDisclosure *)addDisclosure:(NSString *)title open:(BOOL)open;
- (void)endDisclosure;

#pragma mark Controls not added to a card

// 11 pt labelColor, one line (Waveform's small label).
+ (NSTextField *)smallLabel:(NSString *)text;

@end

// A legacy vertical scroller's width: what the column rule always takes off
// the scroll view's width, so a scroller showing never changes the count.
CGFloat IntakePrefsLegacyScrollerWidth(void);

NS_ASSUME_NONNULL_END
