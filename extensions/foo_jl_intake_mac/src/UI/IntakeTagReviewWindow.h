//
//  IntakeTagReviewWindow.h
//  foo_jl_intake
//
//  The controls of the tag review window (core IntakeTagWindow, which says
//  what they show and what a click does): one resizable window with a view
//  based outline for the table.
//
//  Lifetime (ARC): the TagWindow owns its view, which owns the controller;
//  the controller keeps a weak pointer back and does nothing once it is
//  gone. releasedWhenClosed is NO. On close the outline view's delegate and
//  data source are cleared. Size and position are kept for the session
//  only, in a static (no setting).
//
//  Prompts go through `prompter` when set (the tests), else an NSAlert
//  sheet on the window.
//
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <functional>
#include <memory>

#include "../Core/IntakeNames.h"
#include "common/Executor.h"
#include "intake/IntakeTagWindow.h"

NS_ASSUME_NONNULL_BEGIN

@class IntakeTagReviewWindow;

namespace intake JL_HIDDEN {

// A window with its controls, not on the screen yet. `now`: see
// TagWindow::create. `controller` (the tests): the one that was made.
std::shared_ptr<TagWindow> makeTagReviewWindow(std::shared_ptr<jl::Executor> executor, std::function<double()> now,
                                               IntakeTagReviewWindow *_Nullable __strong *_Nullable controller = nullptr);

} // namespace intake

typedef void (^IntakeTagPrompter)(const intake::TagPrompt &prompt, std::function<void(int chosen)> done);

@interface IntakeTagReviewWindow : NSWindowController

- (instancetype)initWithModel:(const std::shared_ptr<intake::TagWindow> &)model NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithWindow:(nullable NSWindow *)window NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, copy, nullable) IntakeTagPrompter prompter;

#pragma mark Inspection (the tests)

@property (nonatomic, readonly) NSOutlineView *outlineView;
@property (nonatomic, readonly) NSButton *applyButton;
@property (nonatomic, readonly) NSButton *previewButton;
@property (nonatomic, readonly) NSButton *allBetterButton;
@property (nonatomic, readonly) NSButton *clearButton;
@property (nonatomic, readonly) NSButton *closeButton;
@property (nonatomic, readonly) NSButton *finishButton;
@property (nonatomic, readonly) NSButton *readAgainButton;
@property (nonatomic, readonly) NSButton *stopButton;
@property (nonatomic, readonly) NSButton *rememberBox;
@property (nonatomic, readonly) NSButton *noticeButton;
@property (nonatomic, readonly) NSButton *detailToggle;
@property (nonatomic, readonly) NSPopUpButton *undoPopup;
@property (nonatomic, readonly) NSPopUpButton *mbPopup;
@property (nonatomic, readonly) NSPopUpButton *discogsPopup;
// The texts shown, top to bottom; hidden ones left out.
@property (nonatomic, readonly) NSArray<NSString *> *headerLines;
@property (nonatomic, readonly) NSString *footerLine;          // the counts
@property (nonatomic, readonly) NSString *rememberNamesLine;   // "" when hidden
@property (nonatomic, readonly, nullable) NSString *progressLine;
@property (nonatomic, readonly, nullable) NSString *progressNoteLine;
@property (nonatomic, readonly, nullable) NSString *noticeLine;
@property (nonatomic, readonly, nullable) NSString *noticeLinesText;  // the listed rows, one per line
@property (nonatomic, readonly, nullable) NSString *noticeDetailText; // nil while Details is closed

- (nullable NSTableColumn *)tableColumnFor:(intake::TagColumn)column;
// The outline row of a TagTableRow; -1 when it isn't shown (a collapsed
// group).
- (NSInteger)rowForKey:(const std::string &)key;
// Double-click or Return: starts typing New value. NO when the row takes
// no pick.
- (BOOL)beginTypingAtRow:(NSInteger)row;
// The right-click menu's items for a cell.
- (NSArray<NSMenuItem *> *)columnMenuItemsAtRow:(NSInteger)row column:(intake::TagColumn)column;

@end

NS_ASSUME_NONNULL_END
