//
//  IntakeSetupSheet.h
//  foo_jl_intake
//
//  The "Set Up Intake…" sheet (doc 04 "Setup"): a window shown as a sheet on
//  the Preferences window, one page at a time. What it shows, down to the
//  gaps, and what a click or an edit does are core's (IntakeSetupPages,
//  IntakeSetupSheetModel); here are the AppKit views for it. It makes no CLI
//  calls and writes no settings.
//
//  A new page or mode builds the page's views; later renders of the same
//  page only apply its state, so typing and the field editor are never
//  disturbed. + and the Browse buttons open an open panel, + for several
//  folders at once.
//
//  Keyboard: core's order of the controls, then the footer's (left button,
//  Back, default button), in a loop set on every page (the window's own
//  recalculation is off). Every control has an accessibility label that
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

#include <memory>
#include <string>

#include "intake/IntakeSetupSheetModel.h"
#include "../Core/IntakeNames.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLIntakeSetupSheet : NSWindowController

// `events` hears of every click and edit.
- (instancetype)initWithEvents:(std::shared_ptr<intake::SetupSheetEvents>)events NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithWindow:(nullable NSWindow *)window NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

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
// user would: the events hear the edit. NO when there is no such field.
- (BOOL)setText:(NSString *)text forLabel:(NSString *)label;
// What + does with the folders its open panel returns.
- (void)addIncomeFolders:(NSArray<NSString *> *)paths;
// The page's key view order (page, then footer), as linked.
@property (nonatomic, readonly, copy) NSArray<NSView *> *keyOrder;

@end

NS_ASSUME_NONNULL_END
