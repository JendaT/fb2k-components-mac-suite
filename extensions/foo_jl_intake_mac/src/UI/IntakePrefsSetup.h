//
//  IntakePrefsSetup.h
//  foo_jl_intake
//
//  The setup parts of the preferences page (doc 04 "Setup"), built into the
//  page's cards (UI/IntakePrefsCards.h) and filled from Core, so the page
//  controller only gathers the inputs:
//
//   - IntakePrefsRulesSection: card 2's section under the Rules folder field
//     (rulesCardState, the 16 rows of "Card 2 states"). A row gap, then the
//     state's text (13 pt, wrapping) with its button at the right on the
//     same row (Set Up…, Build Maps… or Show in Finder; accessibility labels
//     kSetUpButtonLabel, kBuildMapsButtonLabel, kShowRulesButtonLabel), then
//     the hint (11 pt, the card's hint). Hidden rows (1 and 16) show
//     nothing: the text row and the hint are hidden, so the card's stack
//     detaches them. The text wraps at the content width less the button
//     shown.
//   - IntakePrefsRequirementsSection: card 1's "Requirements" heading with
//     Check Again at its right (kCheckRequirementsButtonLabel; hidden when
//     doctor is not run), the line under it (kDoctorNoCliText,
//     kDoctorNotListedText, kDoctorRunningText, "All found.", "<n> missing:
//     …" in orange, "Could not be checked: …" in red) and one line per
//     Missing or Problem finding (its detail), hidden while there is none.
//     A fixed 12 pt gap follows, never hidden, so the view after it keeps
//     its distance whether or not the finding lines show.
//   - IntakePrefsSettingsWatch: the page re-reads its fields when the setup
//     flow changed the settings (IntakeSettingsDidChangeNotification posted
//     with the flow's object), and ignores the page's own posts (object
//     nil) and any other object. While the page is hidden it remembers the
//     change and re-reads once when the page is shown again.
//
//  Each section tells the page to re-measure (IntakePrefsReflowing) when a
//  row or button shows or hides; its labels tell it themselves.
//  Accessibility labels: "Rules setup" (the text; its help is the hint),
//  "Rules setup hint", "Requirements" (the line), "Requirements details".
//
//  No SDK: AppKit and Core. Tested offscreen by Tests/IntakePrefsPageTests.mm.
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <string>
#include <vector>

#import "IntakePrefsCards.h"

#include "../Core/IntakeDoctor.h"
#include "../Core/IntakeSetupState.h"

NS_ASSUME_NONNULL_BEGIN

@interface IntakePrefsRulesSection : NSObject

// Adds the section to `card` (a row gap, the text row, the hint), hidden.
// The button sends `action` to `target` with itself as the sender; read
// `state` for which button it is.
- (instancetype)initInCard:(IntakePrefsCard *)card target:(nullable id)target action:(nullable SEL)action;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSStackView *row;
@property (nonatomic, readonly) IntakePrefsCardLabel *text;
@property (nonatomic, readonly) IntakePrefsCardLabel *hint;
@property (nonatomic, readonly) NSButton *button;
@property (nonatomic, readonly) intake::RulesCardState state;

- (void)show:(const intake::RulesCardState &)state;

// The button's title for a state's button ("" for None).
+ (NSString *)titleForButton:(intake::RulesCardButton)button;

@end

@interface IntakePrefsRequirementsSection : NSObject

// Adds the heading row, the line, the finding lines and the gap to `card`.
- (instancetype)initInCard:(IntakePrefsCard *)card target:(nullable id)target action:(nullable SEL)action;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSTextField *heading;
@property (nonatomic, readonly) NSButton *button;  // Check Again
@property (nonatomic, readonly) IntakePrefsCardLabel *summary;
@property (nonatomic, readonly) IntakePrefsCardLabel *details;

// No call made (no CLI in use, doctor not listed): the text, no button.
- (void)showNotRun:(NSString *)text;
- (void)showRunning;
- (void)showFindings:(const std::vector<intake::DoctorFinding> &)findings;
- (void)showError:(const std::string &)error;

@end

@interface IntakePrefsSettingsWatch : NSObject

// Observes `name` (any object) on the default centre; `reread` runs for a
// post whose object is `object` (non-nil), at once while pageShown, else
// once when pageShown next becomes YES.
- (instancetype)initWithName:(NSNotificationName)name object:(id)object reread:(void (^)(void))reread;
- (instancetype)init NS_UNAVAILABLE;

// The page's viewWillAppear sets YES (re-reading a change that came while
// hidden), viewDidDisappear NO. Starts NO.
@property (nonatomic) BOOL pageShown;
@property (nonatomic, readonly) BOOL pending;

@end

NS_ASSUME_NONNULL_END
