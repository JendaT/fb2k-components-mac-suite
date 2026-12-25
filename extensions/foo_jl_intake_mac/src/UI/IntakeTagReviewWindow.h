//
//  IntakeTagReviewWindow.h
//  foo_jl_intake
//
//  The tag review window (tag plan Part 1 step 4, "The window"): one album's
//  tag fields side by side, what the files say, what MusicBrainz, Discogs
//  and the spelling list say, and the value picked for each. The
//  component's first NSWindow: programmatic AppKit with Auto Layout, no
//  SDK, so the unit tests build it offscreen (Tests/IntakeTagReviewWindowTests.mm).
//
//  What it does and doesn't do:
//   - it shows the model (intake/IntakeTagReview.h) it owns and changes the
//     picks in it: a click on a candidate cell picks it, a click on Current
//     clears the pick, a double-click or Return on New value types one, a
//     right-click offers the column ("Use Discogs for TITLE on all tracks",
//     asking first when that source matched only some tracks);
//   - it runs no CLI call. Every button that needs one (Preview, Pick all
//     better, Apply, Clear, Undo, Finish, Read again, Stop, a release
//     switch, a notice's button) asks the delegate, the flow (step 5), which
//     runs the call, feeds the reply back (openRelease:, mergeRelease:kind:,
//     the model's applyAllBetter and markApplied, then modelDidChange) and
//     shows its lines (progress, notices, the preview);
//   - the flow also says which controls a running call blocks
//     (blockControls:reason:); the window adds the model's own rules (Apply's
//     title and state, picks off while a write is owed, Clear only with
//     stored picks, Undo only with done records, Finish and Read again only
//     with their issue).
//
//  Layout, top to bottom: the header (the album, its status and where the
//  files are read from, a status change, one line per source with a
//  pull-down of the other releases, the issues, the interrupted or running
//  write with its button, the flow's header note, the progress line with
//  Stop and its note), the table (view-based NSOutlineView: Field, Current
//  or "Tidal", MusicBrainz, Discogs, Spelling list, New value; a column is
//  hidden when its source is absent; groups Album, one per track, IDs last
//  and collapsed; above 30 tracks the track groups start collapsed; a file
//  that takes no writes is greyed with its reason; an album field whose
//  files disagree expands into one line per value with its files, which
//  take no picks), the notice under the
//  table (a line, the CLI's msg under a Details disclosure, listed rows, a
//  button), and the footer (the counts, "Remember these artist spellings"
//  with the names it saves, Clear stored picks, Undo…, Pick all better,
//  Preview…, Close, Apply). No default button: Return edits New value.
//
//  Keyboard: Up and Down move between rows (the table's own), Left and Right
//  between the cells a row can pick from (Core tagStepCell; on a group row
//  they collapse and expand it), Space picks the focused cell, Return types
//  New value, Escape closes (in the field editor it cancels the typing),
//  Option+Right and Option+Left expand and collapse a field whose files
//  disagree (the outline's own). A candidate cell's VoiceOver label carries
//  its hint word.
//
//  Typing: in New value's own text field, starting from the pick or the
//  current value; the start text alone picks nothing and leaves a pick as
//  it was, an empty value removes the field. A reply that comes while
//  typing waits until the typing ends, and a button clicked while typing
//  takes the typed value first. A user's column widths are kept; they are
//  fitted again only when a column is shown or hidden.
//
//  Lifetime (ARC): releasedWhenClosed is NO; the flow owns the controller,
//  one per window, and may drop it in tagReviewWindowDidClose: (the window
//  keeps itself alive until the main queue's next turn). On close the
//  outline view's delegate and data source are cleared and the progress
//  timer stops. Size and position are kept for the session only, in a
//  static (no setting). Close, Escape and the close box ask first while
//  picks are unapplied (while a write runs: those it doesn't include);
//  closeWithoutAsking (quit) doesn't.
//
//  Prompts (discard on close, a partial column, the preview) go through
//  `prompter` when set (the tests), else an NSAlert sheet on the window.
//
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "intake/IntakeTagReview.h"
#include "../Core/IntakeNames.h"

NS_ASSUME_NONNULL_BEGIN

@class IntakeTagReviewWindow;

// A button the window has no call for: the delegate runs it.
typedef NS_ENUM(NSInteger, IntakeTagRequest) {
    IntakeTagRequestNone = 0,
    IntakeTagRequestPreview,
    IntakeTagRequestAllBetter,
    IntakeTagRequestApply,      // read rememberArtist for --remember-artist
    IntakeTagRequestClear,
    IntakeTagRequestFinish,     // the interrupted write (--recover)
    IntakeTagRequestReadAgain,  // after write_in_progress
    IntakeTagRequestStop,       // the progress line's Stop
    IntakeTagRequestReopen,     // a notice's "Reopen the comparison"
    IntakeTagRequestLookUpByAudio,
};

// The controls a running call can block (blockControls:reason:).
typedef NS_OPTIONS(NSUInteger, IntakeTagControls) {
    IntakeTagControlPicks = 1u << 0,  // clicks, typing, column picks
    IntakeTagControlPreview = 1u << 1,
    IntakeTagControlAllBetter = 1u << 2,
    IntakeTagControlApply = 1u << 3,
    IntakeTagControlClear = 1u << 4,
    IntakeTagControlUndo = 1u << 5,
    IntakeTagControlFinish = 1u << 6,
    IntakeTagControlReadAgain = 1u << 7,
    IntakeTagControlSwitchRelease = 1u << 8,
    IntakeTagControlAll = (1u << 9) - 1,
};

@protocol IntakeTagReviewWindowDelegate <NSObject>
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window request:(IntakeTagRequest)request;
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window undo:(NSString *)undoId;
// source: intake::TagSource::Mb or Discogs.
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window
           switchSource:(intake::TagSource)source
              toRelease:(NSString *)releaseId;
// The window has closed (after any prompt). The flow stops its reads.
- (void)tagReviewWindowDidClose:(IntakeTagReviewWindow *)window;
@optional
// A pick changed through the window (not through modelDidChange).
- (void)tagReviewWindowPicksDidChange:(IntakeTagReviewWindow *)window;
@end

// A line under the table, chosen by the flow (After Apply, Errors).
@interface IntakeTagNotice : NSObject
@property (nonatomic) BOOL error;  // red text; a note otherwise
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy, nullable) NSString *detail;            // the CLI's msg, under Details; shown, never parsed
@property (nonatomic, copy, nullable) NSArray<NSString *> *lines;  // skipped or listed rows
@property (nonatomic, copy, nullable) NSString *buttonTitle;
@property (nonatomic) IntakeTagRequest buttonRequest;
+ (instancetype)noticeWithText:(NSString *)text error:(BOOL)error;
@end

// A prompt: an alert's texts, an optional list (the preview's lines, the
// tracks a column pick leaves out) and its buttons, first the default.
@interface IntakeTagPrompt : NSObject
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *info;
@property (nonatomic, copy) NSArray<NSString *> *lines;
@property (nonatomic, copy) NSArray<NSString *> *buttons;
@end

// done: the index of the button chosen (in prompt.buttons).
typedef void (^IntakeTagPrompter)(IntakeTagPrompt *prompt, void (^done)(NSInteger chosen));

@interface IntakeTagReviewWindow : NSWindowController

- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithWindow:(nullable NSWindow *)window NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, weak, nullable) id<IntakeTagReviewWindowDelegate> delegate;
@property (nonatomic, copy, nullable) IntakeTagPrompter prompter;
// Monotonic seconds for the progress line; default the system uptime.
@property (nonatomic, copy) NSTimeInterval (^clock)(void);

#pragma mark The model

// The model the window shows. The flow may change it (applyAllBetter,
// markApplied, clearPicks), then calls modelDidChange.
- (intake::TagReviewModel *)model;
// The first reply (TagReviewModel::open); its status is the one the window
// was opened with.
- (intake::TagMergeSummary)openRelease:(intake::TagRelease)release;
// Every later reply (TagReviewModel::merge).
- (intake::TagMergeSummary)mergeRelease:(intake::TagRelease)release kind:(intake::TagReviewModel::MergeKind)kind;
// Shows the model again: the table (expanded groups and the selection
// kept), the header and the footer. While New value is being typed, waits
// until the typing ends.
- (void)modelDidChange;
@property (nonatomic, readonly) BOOL hasRelease;

#pragma mark The flow's lines

// The window title and header before a release came (Find intake record…).
@property (nonatomic, copy, nullable) NSString *placeholderTitle;
// The status from the last reload; the header says so when it differs from
// the one the window was opened with.
@property (nonatomic, copy, nullable) NSString *liveStatus;
// A grey header line of the flow's (a window opened by Look up by audio).
@property (nonatomic, copy, nullable) NSString *headerNote;

// "Reading the files… 0:12", ticking each second from `start` (on `clock`);
// detail after the time; Stop shown when stoppable.
- (void)showProgress:(NSString *)activity
              detail:(nullable NSString *)detail
           startedAt:(NSTimeInterval)start
           stoppable:(BOOL)stoppable;
// The line under it (the 60 s report, a timeout); nil hides it.
- (void)setProgressNote:(nullable NSString *)note;
- (void)hideProgress;  // the note too
// Redraws the elapsed time (the timer's tick; the tests call it).
- (void)tickProgress;

// nil hides the notice.
- (void)showNotice:(nullable IntakeTagNotice *)notice;

// A Preview dry run's reply, as a sheet (Core tagPreview).
- (void)showPreview:(const intake::TagApplyReply &)reply;

// A prompt of the flow's ("Stop playback and write tags?"): through
// `prompter` when set, else an NSAlert sheet; `done` gets the button's
// index in prompt.buttons.
- (void)runPrompt:(IntakeTagPrompt *)prompt done:(void (^)(NSInteger chosen))done;

// why nil: unblocks them. Several reasons may block one control; the last
// set is its tooltip.
- (void)blockControls:(IntakeTagControls)controls reason:(nullable NSString *)why;

// The footer checkbox (--remember-artist); off when no artist is picked.
@property (nonatomic, readonly) BOOL rememberArtist;

#pragma mark Showing and closing

- (void)showAndFocus;
// Close, Escape, the close box: asks first when unapplied picks would be
// lost (TagReviewModel::picksLostOnClose).
- (void)requestClose;
// The flow: the write that runs now. It goes on after a close, so the
// prompt leaves out the picks it writes.
@property (nonatomic) intake::TagRunningWrite runningWrite;
// Quit, or the flow's own close: never asks.
- (void)closeWithoutAsking;
@property (nonatomic, readonly) BOOL closed;

#pragma mark Inspection (the tests and the UAT aid)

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
@property (nonatomic, readonly) intake::TagColumn focusColumn;

- (nullable NSTableColumn *)tableColumnFor:(intake::TagColumn)column;
// The outline row of a field row or of a group ("album", "ids", "track:" +
// path); -1 when it isn't shown (a collapsed group).
- (NSInteger)rowForPath:(const std::string &)path field:(const std::string &)field;
- (NSInteger)rowForGroup:(NSString *)key;
// A click on a cell, as the table's action makes it: Current clears the
// pick, a source column picks its candidate. NO when nothing changed.
- (BOOL)pickAtRow:(NSInteger)row column:(intake::TagColumn)column;
// Double-click or Return: starts typing New value. NO when the row takes
// no pick.
- (BOOL)beginTypingAtRow:(NSInteger)row;
// The right-click menu's items for a cell.
- (NSArray<NSMenuItem *> *)columnMenuItemsAtRow:(NSInteger)row column:(intake::TagColumn)column;

@end

NS_ASSUME_NONNULL_END
