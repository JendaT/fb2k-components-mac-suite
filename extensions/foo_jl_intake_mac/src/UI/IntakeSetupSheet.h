//
//  IntakeSetupSheet.h
//  foo_jl_intake
//
//  The "Set Up Intake…" sheet (doc 04 "Setup"): a window shown as a sheet on
//  the Preferences window, one page at a time. It renders a SetupModel
//  (intake/IntakeSetupModel.h) and reports edits and clicks to its delegate,
//  which passes them to the SetupController (Integration/IntakeSetupFlow
//  setupFlowOpen). It makes no CLI calls and writes no settings; every text
//  about an outcome comes from Core.
//
//  Window: 560 x 440 pt of content. Header: the page title (bold) at the
//  left, "Step n of m" at the right in the secondary colour (none on
//  Checking, CheckFailed and Done). Footer: the left button (Cancel, Later or
//  Close; Escape) at the left, Back and the default button (Return) at the
//  right, per the footer table of doc 04; a page with no left button closes
//  on Escape when its only button closes the sheet. The Maps page has one
//  more line under the buttons, always: kMapsLaterText.
//
//  Pages:
//   - Checking: a spinner and kSetupCheckingText. CheckFailed: its text.
//   - Requirements: the intro, one row per finding (a symbol whose
//     VoiceOver label is Found, Missing, Problem or Info, the title, the
//     detail), Check Again, the running line or the error.
//   - Income: the intro, the table (Name and Folder editable, Type a
//     pop-up; new rows "web"), + (an open panel, several folders at once)
//     and −, the problems under the table, one line per row.
//   - Library: Library folder and Hi-res library folder, each with
//     Browse…; "Same as library" (on while the model's hi-res library is
//     empty when the page is shown) disables the second field. MapsOnly
//     shows the same fields with its own intro.
//   - Journal: Journal file with Choose Folder… (sets
//     <folder>/intake-journal.ndjson).
//   - Rules: Rules folder with Browse…, then a scroll view with the
//     summary, the dry-run line (Check Again beside it) and the error
//     lines, and the sentence above the footer (setupCreateSentence).
//   - Maps: the intro, the layout block (the model's layoutLines), then
//     the build's line: "Build waits: …", the running line with a spinner,
//     or the result (with Show in Finder for the name variants report).
//   - Done: setupDoneText.
//  A problem line shows under its field (in system red) once the field
//  holds text; an empty required field only keeps Continue disabled.
//
//  Inputs are filled from the model when a page is built (a new page or
//  mode); later renders of the same page leave them alone, so typing and
//  the field editor are never disturbed. Every edit reports the whole spec
//  (setSpec), the journal path or the rules folder at once.
//
//  Keyboard: the page's controls in reading order, then the footer's (left
//  button, Back, default button), in a loop set on every page (the
//  window's own recalculation is off); the first field (else the default
//  button) takes the focus. Every control has an accessibility label that
//  starts with "Intake setup" ("Intake setup Library folder", "Intake setup
//  Continue").
//
//  Lifetime: the flow owns the sheet through its SetupView. end keeps the
//  object alive until the main queue's next turn, so a button action that
//  ends the sheet returns into a live object. The host window closing ends
//  the sheet the same way as Cancel.
//
//  No SDK: AppKit and Core only. Tested offscreen by
//  Tests/IntakeSetupSheetTests.mm. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <string>

#include "intake/IntakeSetupModel.h"
#include "../Core/IntakeNames.h"

NS_ASSUME_NONNULL_BEGIN

@class JLIntakeSetupSheet;

@protocol JLIntakeSetupSheetDelegate <NSObject>
// Continue on Requirements, Income, Library and Journal.
- (void)setupSheetContinue:(JLIntakeSetupSheet *)sheet;
- (void)setupSheetBack:(JLIntakeSetupSheet *)sheet;
// Cancel, Later, Close and Done, Escape, and the host window closing.
- (void)setupSheetClose:(JLIntakeSetupSheet *)sheet;
// Requirements: doctor again. Rules: the dry run again.
- (void)setupSheetCheckAgain:(JLIntakeSetupSheet *)sheet;
- (void)setupSheetCreate:(JLIntakeSetupSheet *)sheet;
- (void)setupSheetBuild:(JLIntakeSetupSheet *)sheet;
// Any edit on Income or Library: the whole spec.
- (void)setupSheet:(JLIntakeSetupSheet *)sheet changedSpec:(const intake::SetupSpec &)spec;
- (void)setupSheet:(JLIntakeSetupSheet *)sheet changedJournal:(const std::string &)path;
- (void)setupSheet:(JLIntakeSetupSheet *)sheet changedRulesDir:(const std::string &)path;
@end

// The sheet's own texts (the outcome texts are Core's).
FOUNDATION_EXPORT NSString *const JLIntakeSetupIncomeIntro;
FOUNDATION_EXPORT NSString *const JLIntakeSetupLibraryIntro;
FOUNDATION_EXPORT NSString *const JLIntakeSetupMapsOnlyLibraryIntro;
FOUNDATION_EXPORT NSString *const JLIntakeSetupLibraryHint;
FOUNDATION_EXPORT NSString *const JLIntakeSetupHiresHint;
FOUNDATION_EXPORT NSString *const JLIntakeSetupJournalIntro;
FOUNDATION_EXPORT NSString *const JLIntakeSetupJournalHint;
FOUNDATION_EXPORT NSString *const JLIntakeSetupRulesHint;
FOUNDATION_EXPORT NSString *const JLIntakeSetupLayoutText;
FOUNDATION_EXPORT NSString *const JLIntakeSetupReadingText;
// "Intake setup " + name: every control's accessibility label.
FOUNDATION_EXPORT NSString *JLIntakeSetupLabel(NSString *name);

@interface JLIntakeSetupSheet : NSWindowController

- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithWindow:(nullable NSWindow *)window NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, weak, nullable) id<JLIntakeSetupSheetDelegate> delegate;

// The page's title for a mode ("Set Up Intake", "Income folders", ...).
+ (NSString *)titleForPage:(intake::SetupPage)page mode:(intake::SetupMode)mode;

// Shows `model`: a new page or mode builds the page, every render updates
// what it shows.
- (void)render:(const intake::SetupModel &)model;

// beginSheet: on `host` (nil: the window is only built, as in the tests).
- (void)beginOn:(nullable NSWindow *)host;
// Ends the sheet (endSheet: on its host) and orders the window out.
- (void)end;
@property (nonatomic, readonly) BOOL ended;

// The running build's "Started n min ago" reads this (CFAbsoluteTime);
// CFAbsoluteTimeGetCurrent by default.
@property (nonatomic, copy, null_resettable) double (^clock)(void);
// Show in Finder (the name variants report); NSWorkspace by default.
@property (nonatomic, copy, null_resettable) void (^reveal)(NSString *path);

#pragma mark For the tests and the UAT aid

@property (nonatomic, readonly) intake::SetupPage shownPage;
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSTextField *stepLabel;
@property (nonatomic, readonly) NSButton *leftButton;
@property (nonatomic, readonly) NSButton *backButton;
@property (nonatomic, readonly) NSButton *rightButton;
// The page's view (the area between the header and the footer).
@property (nonatomic, readonly) NSView *pageView;
// Under the buttons (the Maps page's warning); hidden on other pages.
@property (nonatomic, readonly) NSTextField *footnote;
// The income table (Income page), else nil.
@property (nonatomic, readonly, nullable) NSTableView *incomeTable;

// The visible texts of the page and the footer, top to bottom (labels and
// fields), for the aid's setup-page line.
- (NSArray<NSString *> *)visibleTexts;
// The visible buttons, page first, then the footer's.
- (NSArray<NSButton *> *)visibleButtons;
// The visible control whose accessibility label is `label`, with or
// without the "Intake setup " prefix; nil when none.
- (nullable NSControl *)controlWithLabel:(NSString *)label;
// Types `text` into the field (or toggles the checkbox to "1"/"0") as the
// user would: the delegate hears the edit. NO when there is no such field.
- (BOOL)setText:(NSString *)text forLabel:(NSString *)label;
// What + does with the folders its open panel returns.
- (void)addIncomeFolders:(NSArray<NSString *> *)paths;
// The page's key view order (page, then footer), as linked.
@property (nonatomic, readonly, copy) NSArray<NSView *> *keyOrder;

@end

NS_ASSUME_NONNULL_END
