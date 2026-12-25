//
//  IntakePrefsSetup.h
//  foo_jl_intake
//
//  The setup parts of the preferences page (doc 04 "Setup"), built into the
//  page's cards (UI/IntakePrefsCards.h). What they show comes from
//  core/intake/IntakePrefsRows.h:
//
//   - IntakePrefsRulesSection: card 2's section under the Rules folder field.
//     A row gap, then the state's text (13 pt, wrapping) with its button at
//     the right on the same row, then the hint (11 pt, the card's hint).
//     Not shown, the text row and the hint are hidden, so the card's stack
//     detaches them. The text wraps at the content width less the button
//     shown.
//   - IntakePrefsRequirementsSection: card 1's "Requirements" heading with
//     Check Again at its right, the line under it and one line per missing
//     program, hidden while there is none. A fixed 12 pt gap follows, never
//     hidden, so the view after it keeps its distance whether or not the
//     finding lines show.
//
//  Each section tells the page to re-measure (IntakePrefsReflowing) when a
//  row or button shows or hides; its labels tell it themselves.
//
//  No SDK: AppKit and Core. Tested offscreen by Tests/IntakePrefsPageTests.mm.
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#import "IntakePrefsCards.h"

#include "intake/IntakePrefsRows.h"

NS_ASSUME_NONNULL_BEGIN

JL_HIDDEN NSColor *IntakePrefsToneColour(intake::PrefsTone tone);

@interface IntakePrefsRulesSection : NSObject

// Adds the section to `card` (a row gap, the text row, the hint), hidden.
// The button sends `action` to `target` with itself as the sender.
- (instancetype)initInCard:(IntakePrefsCard *)card target:(nullable id)target action:(nullable SEL)action;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSStackView *row;
@property (nonatomic, readonly) IntakePrefsCardLabel *text;
@property (nonatomic, readonly) IntakePrefsCardLabel *hint;
@property (nonatomic, readonly) NSButton *button;

- (void)show:(const intake::RulesSection &)section;

@end

@interface IntakePrefsRequirementsSection : NSObject

// Adds the heading row, the line, the finding lines and the gap to `card`.
- (instancetype)initInCard:(IntakePrefsCard *)card target:(nullable id)target action:(nullable SEL)action;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSTextField *heading;
@property (nonatomic, readonly) NSButton *button;  // Check Again
@property (nonatomic, readonly) IntakePrefsCardLabel *summary;
@property (nonatomic, readonly) IntakePrefsCardLabel *details;

- (void)show:(const intake::RequirementsState &)state;

@end

NS_ASSUME_NONNULL_END
