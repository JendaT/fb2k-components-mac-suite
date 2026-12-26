//
//  IntakeActions.mm
//  foo_jl_intake
//
//  See IntakeActions.h; the lane's calls and the auto-scan are IntakeLaneRuns.
//  Threading: everything in ActionsState marked "main"
//  is touched on the main thread only; the private queue only builds and
//  starts CLI calls (and parses a `collections` reply) and hands every
//  result back to main with dispatch_async.
//

#import "../fb2k_sdk.h"

#import <AppKit/AppKit.h>

#include "IntakeActions.h"

#include "intake/fb2k/IntakeStatusProvider.h"
#include "IntakeAutoScanHost.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "IntakeService.h"
#include "IntakeSetupFlow.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/IntakeTagFlow.h"

#include "intake/IntakeActionTable.h"
#include "intake/IntakeActivity.h"
#include "../Core/IntakeCliMac.h"
#include "intake/IntakeCollectionSearch.h"
#include "intake/IntakeCollections.h"
#include "intake/IntakeErrorMap.h"
#include "intake/IntakeExecuteFollowUp.h"
#include "intake/IntakeExecutePlan.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeGcPlan.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeMutationResult.h"
#include "intake/IntakeRejectReason.h"
#include "../Core/IntakeRunFiles.h"
#include "../Core/IntakeRunProcesses.h"
#include "intake/IntakeSlowVolumeGuard.h"
#include "intake/IntakeView.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <deque>
#include <memory>
#include <optional>
#include <unordered_map>
#include <unordered_set>

// The picker's search field and list (B7; search, sections and Recent since
// B13-lite). The list is visible from the start: "Suggested" (the selected
// roots' ranked[0]), "Recent" and "All collections" (IntakeCollectionSearch
// pickerRows); nothing is highlighted then, so no choice is made for the
// user. Typing filters it live into one ranked list and highlights the
// first match (pickerHighlight); the field keeps the typed text. Up and Down
// (keys stay in the field: the table never takes focus) or a click
// highlight a row and show its name in the field, selected, so typing
// replaces it. The highlighted row is the choice: Return or a double-click
// assigns it. "Assign" is enabled while a name row is highlighted, or the
// field holds a listed name (IntakeCollections listedCollectionFor);
// Escape cancels. ObjC classes share one namespace in the process, hence
// the component prefix.
static NSString *JLIntakeNSString(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

@interface JLIntakeCollectionPicker : NSObject <NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, weak) NSTextField *field;
@property(nonatomic, weak) NSTableView *table;
@property(nonatomic, weak) NSButton *okButton;
@property(nonatomic, weak) NSButton *cancelButton;
- (instancetype)initWithNames:(const std::vector<std::string> &)names
                    suggested:(const std::vector<std::string> &)suggested
                       recent:(const std::vector<std::string> &)recent;
// Rebuilds the list for the field's text, highlights, updates Assign.
- (void)refresh;
// The choice: the highlighted name, else the listed name the field holds,
// else "".
- (std::string)chosenName;
- (void)rowDoubleClicked:(id)sender;
@end

@implementation JLIntakeCollectionPicker {
    std::vector<std::string> _names;
    std::vector<std::string> _suggested;
    std::vector<std::string> _recent;
    std::vector<intake::PickerRow> _rows;
    BOOL _selecting;  // the highlight is being moved from code, not by a click
}

- (instancetype)initWithNames:(const std::vector<std::string> &)names
                    suggested:(const std::vector<std::string> &)suggested
                       recent:(const std::vector<std::string> &)recent {
    if ((self = [super init])) {
        _names = names;
        _suggested = suggested;
        _recent = recent;
    }
    return self;
}

- (std::string)fieldText {
    const char *bytes = self.field.stringValue.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

- (BOOL)isNameRow:(NSInteger)row {
    return row >= 0 && static_cast<size_t>(row) < _rows.size() && !_rows[static_cast<size_t>(row)].header;
}

- (std::string)chosenName {
    const NSInteger row = self.table.selectedRow;
    if ([self isNameRow:row]) return _rows[static_cast<size_t>(row)].text;
    const std::string *exact = intake::listedCollectionFor(_names, [self fieldText]);
    return exact ? *exact : std::string();
}

- (void)updateOk {
    self.okButton.enabled = !self.chosenName.empty();
}

// Highlights `row` (none when it is not a name row). `showName`: the
// field shows the name, selected, so typing replaces it (a click, the
// arrows); a text change keeps the typed text.
- (void)highlightRow:(NSInteger)row showName:(BOOL)showName {
    _selecting = YES;
    if ([self isNameRow:row]) {
        [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:static_cast<NSUInteger>(row)]
                byExtendingSelection:NO];
        [self.table scrollRowToVisible:row];
    } else {
        [self.table deselectAll:nil];
    }
    _selecting = NO;
    if (showName && [self isNameRow:row]) {
        self.field.stringValue = JLIntakeNSString(_rows[static_cast<size_t>(row)].text);
        if (NSText *editor = [self.field currentEditor]) {
            editor.selectedRange = NSMakeRange(0, self.field.stringValue.length);
        }
    }
    [self updateOk];
}

- (void)refresh {
    const std::string text = [self fieldText];
    _rows = intake::pickerRows(_suggested, _recent, _names, text);
    _selecting = YES;
    [self.table reloadData];
    _selecting = NO;
    [self highlightRow:intake::pickerHighlight(_rows, _names, text) showName:NO];
}

- (void)moveHighlightBy:(NSInteger)step {
    const NSInteger count = static_cast<NSInteger>(_rows.size());
    const NSInteger row = self.table.selectedRow;
    for (NSInteger next = (row < 0 ? (step > 0 ? -1 : count) : row) + step; next >= 0 && next < count;
         next += step) {
        if ([self isNameRow:next]) {
            [self highlightRow:next showName:YES];
            return;
        }
    }
}

// --- the field ---

- (void)controlTextDidChange:(NSNotification *)notification {
    [self refresh];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(moveDown:)) {
        [self moveHighlightBy:1];
        return YES;
    }
    if (command == @selector(moveUp:)) {
        [self moveHighlightBy:-1];
        return YES;
    }
    if (command == @selector(insertNewline:)) {
        if (self.okButton.enabled) [self.okButton performClick:nil];
        return YES;  // nothing chosen: Return does nothing
    }
    if (command == @selector(cancelOperation:)) {
        [self.cancelButton performClick:nil];
        return YES;
    }
    return NO;
}

// --- the list ---

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(_rows.size());
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
    return row >= 0 && static_cast<size_t>(row) < _rows.size() && _rows[static_cast<size_t>(row)].header;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    return [self isNameRow:row];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || static_cast<size_t>(row) >= _rows.size()) return nil;
    const intake::PickerRow &r = _rows[static_cast<size_t>(row)];
    NSString *identifier = r.header ? @"JLIntakePickerHeader" : @"JLIntakePickerName";
    NSTextField *label = [tableView makeViewWithIdentifier:identifier owner:self];
    if (label == nil) {
        label = [NSTextField labelWithString:@""];
        label.identifier = identifier;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        if (r.header) {
            label.font = [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]];
            label.textColor = [NSColor secondaryLabelColor];
        }
    }
    label.stringValue = JLIntakeNSString(r.text);
    return label;
}

// A click (the table never has focus and the code's own moves are flagged,
// so nothing else reaches here): its row is the choice.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_selecting) return;
    [self highlightRow:self.table.selectedRow showName:YES];
}

// A double-click on a name row assigns it.
- (void)rowDoubleClicked:(id)sender {
    const NSInteger row = self.table.clickedRow;
    if (![self isNameRow:row]) return;
    [self highlightRow:row showName:YES];
    if (self.okButton.enabled) [self.okButton performClick:nil];
}

@end

// The Reject… sheet's reason (IntakeRejectReason): a pop-up of presets
// above the free-text field. A preset shows its text in the field, which is
// disabled; "Other…" enables the field (and gives it the focus) for any
// text, keeping what was typed there in this sheet across preset switches.
@interface JLIntakeRejectReason : NSObject
@property(nonatomic, weak) NSPopUpButton *popup;
@property(nonatomic, weak) NSTextField *field;
// The field for the pop-up's current choice; call once both are set.
- (void)start;
- (void)choiceChanged:(id)sender;
- (size_t)choice;
// The reason to send: the preset's text, or the free text trimmed.
- (std::string)reason;
@end

@implementation JLIntakeRejectReason {
    std::string _otherText;  // typed under Other… in this sheet
    size_t _shown;           // the choice the field shows
}

- (size_t)choice {
    const NSInteger index = self.popup.indexOfSelectedItem;
    return index < 0 ? intake::rejectReasonOtherIndex() : static_cast<size_t>(index);
}

- (std::string)fieldText {
    const char *bytes = self.field.stringValue.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

- (void)showChoice:(BOOL)focus {
    _shown = [self choice];
    if (intake::rejectChoiceIsOther(_shown)) {
        self.field.enabled = YES;
        self.field.stringValue = JLIntakeNSString(_otherText);
        if (focus && self.field.window != nil) [self.field.window makeFirstResponder:self.field];
    } else {
        self.field.enabled = NO;
        self.field.stringValue = JLIntakeNSString(intake::rejectReasonChoices()[_shown]);
    }
}

- (void)start {
    [self showChoice:NO];
}

- (void)choiceChanged:(id)sender {
    if (intake::rejectChoiceIsOther(_shown)) _otherText = [self fieldText];
    [self showChoice:YES];
}

- (std::string)reason {
    const size_t c = [self choice];
    return intake::rejectReasonFor(c, intake::rejectChoiceIsOther(c) ? [self fieldText] : std::string());
}

@end

// The Execute sheet's follow-ups (IntakeExecuteFollowUp), its accessory
// view: "Swap playlist rows to the library copies when done" and, indented
// under it, "Then delete the local copies", enabled only while the first is
// ticked and shown unticked while disabled (followUpCheckboxes); ticking
// the first again brings back the second's tick. The second always starts
// unticked (never saved).
@interface JLIntakeExecuteFollowUps : NSObject
@property(nonatomic, strong, readonly) NSView *view;
- (instancetype)initWithSwap:(BOOL)swap;
- (void)swapChanged:(id)sender;
- (void)deleteChanged:(id)sender;
// The choice the run records (chosenFollowUps).
- (intake::RunFollowUps)choice;
@end

@implementation JLIntakeExecuteFollowUps {
    NSButton *_swapBox;
    NSButton *_deleteBox;
    BOOL _deleteWanted;  // the delete tick, kept while swap is unticked
}

- (instancetype)initWithSwap:(BOOL)swap {
    if ((self = [super init])) {
        _deleteWanted = NO;
        _swapBox = [NSButton checkboxWithTitle:@"Swap playlist rows to the library copies when done"
                                        target:self
                                        action:@selector(swapChanged:)];
        _deleteBox = [NSButton checkboxWithTitle:@"Then delete the local copies"
                                          target:self
                                          action:@selector(deleteChanged:)];
        [_swapBox sizeToFit];
        [_deleteBox sizeToFit];
        const CGFloat indent = 18, gap = 6;
        const CGFloat swapHeight = NSHeight(_swapBox.frame), deleteHeight = NSHeight(_deleteBox.frame);
        const CGFloat width = MAX(NSWidth(_swapBox.frame), indent + NSWidth(_deleteBox.frame));
        _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, swapHeight + gap + deleteHeight)];
        [_swapBox setFrameOrigin:NSMakePoint(0, deleteHeight + gap)];
        [_deleteBox setFrameOrigin:NSMakePoint(indent, 0)];
        [_view addSubview:_swapBox];
        [_view addSubview:_deleteBox];
        _swapBox.state = swap ? NSControlStateValueOn : NSControlStateValueOff;
        [self show];
    }
    return self;
}

- (void)show {
    const intake::FollowUpCheckboxes boxes =
        intake::followUpCheckboxes(_swapBox.state == NSControlStateValueOn, _deleteWanted);
    _deleteBox.enabled = boxes.deleteEnabled;
    _deleteBox.state = boxes.deleteOn ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)swapChanged:(id)sender {
    [self show];
}

- (void)deleteChanged:(id)sender {
    _deleteWanted = _deleteBox.state == NSControlStateValueOn;
}

- (intake::RunFollowUps)choice {
    return intake::chosenFollowUps(_swapBox.state == NSControlStateValueOn,
                                   _deleteBox.enabled && _deleteBox.state == NSControlStateValueOn);
}

@end

namespace intake JL_HIDDEN {

namespace {

NSString *NSStr(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

struct PickerFlow;
struct ExecuteFlow;
struct DeleteFlow;

// One ended run's follow-ups (IntakeExecuteFollowUp; main thread).
struct FollowUpJob {
    std::string stem;
    std::vector<std::string> ids;      // the run's roots
    RunFollowUps choice;               // from its run file
    bool earlierSession = false;       // adopted, or finished by the leftover scan
    std::vector<std::string> swapped;  // the roots the swap step took
};

// Leaked on purpose (like the provider's state): a CLI completion may come
// back after on_quit, and static destructors run at exit.
struct ActionsState {
    ActionsState() {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INITIATED, 0);
        queue = dispatch_queue_create("com.foobar2000.intake.mutation", attr);
        outputDirectory = defaultCliOutputDirectory();
        runs = std::make_unique<LaneRuns>(laneRunsHost());
    }

    LaneRunsHost laneRunsHost();

    // main. The lane, every call on it but execute's, and auto-scan.
    std::unique_ptr<LaneRuns> runs;
    uint32_t menuSerial = 0;
    ActionTable menuTable;
    // The picker flow in progress (`collections` running or the sheet
    // open), or null: at most one (B7).
    std::shared_ptr<PickerFlow> picker;
    uint64_t pickerSerial = 0;
    // B8: the Execute placement… flow in progress (dry run running or sheet
    // open), or null: at most one.
    std::shared_ptr<ExecuteFlow> executeFlow;
    uint64_t executeSerial = 0;
    // The Reject… confirmations open now (the other actions that ask first
    // have a flow: picker, executeFlow, deleteFlow).
    size_t rejectSheets = 0;
    // B8: the detached runs (own and adopted) and the lane token they hold
    // together (0: none); taken with the first run, released with the last.
    ExecuteTracker tracker;
    uint64_t runLaneToken = 0;
    std::unordered_map<std::string, std::unique_ptr<ExitWatch>> exitWatches;  // adopted runs, by stem
    // B9: the Delete local copy… flow in progress (sidecars being read, the
    // sheet open, or its swap running), or null: at most one.
    std::shared_ptr<DeleteFlow> deleteFlow;
    uint64_t deleteSerial = 0;
    // CLI 0.5.0: the confirmation's `gc --dry-run` that is running (its
    // lane token, 0: none) and the roots it names, until it exits: it can
    // outlive its flow (it is released at its 10 s report, killed only at
    // the 15-minute cap). At most one (gcDryRunUse).
    uint64_t gcDryRunToken = 0;
    std::shared_ptr<const std::vector<MutationRoot>> gcDryRunRoots;
    bool runScanStarted = false;  // actionsStartRunScan
    // The Execute follow-ups of ended runs, queued once their reload is
    // back: one chain at a time (swap, then the delete census and gc), the
    // running one in followUpActive (null: none). The chain's gc holds the
    // lane with followUpGcToken (0: none); its end ends the chain and
    // starts the next.
    std::deque<std::shared_ptr<FollowUpJob>> followUps;
    std::shared_ptr<FollowUpJob> followUpActive;
    uint64_t followUpGcToken = 0;
    // Every follow-up job not finished yet, in the order the runs ended:
    // from followUpsAfterReload until its chain ends (endFollowUp) or its
    // reload failed (queueFollowUp). Their run files are already gone, so
    // actionsShutdown logs one Info line for each.
    std::vector<std::shared_ptr<FollowUpJob>> followUpsUnfinished;
    // Set once above, then read on the queue.
    dispatch_queue_t queue = nil;
    std::string outputDirectory;
    // Mutating calls and detached runs. Never cancelled: destroying or
    // keeping it never signals a process (IntakeProcess), so calls outlive
    // on_quit.
    ProcessRunner runner;
    // The picker's read-only `collections` calls: killed at the 10 s budget
    // (KillAtBudget), and its read lane is closed on quit.
    ProcessRunner pickerRunner;
};

// One "Assign to other collection…" flow (main thread).
struct PickerFlow {
    uint64_t serial = 0;
    ActionEntry entry;  // as the menu captured it
    // The sheet's window, chosen at the click (sheetHostWindow): the sheet
    // comes up to 10 s later, when the pointer may be elsewhere.
    __weak NSWindow *hostWindow = nil;
    std::vector<std::string> names;  // the listed collections, once known
    // While the sheet is up (released on the next main-queue turn after it
    // ends, never inside its own completion handler).
    NSAlert *alert = nil;
    JLIntakeCollectionPicker *helper = nil;
};

ActionsState &actionsState() {
    static ActionsState *state = new ActionsState();
    return *state;
}

// The Execute follow-up's gc on `token` has ended (or never started): its
// chain ends (see the Execute follow-ups below).
void followUpGcEnded(uint64_t token);

LaneRunsHost ActionsState::laneRunsHost() {
    LaneRunsHost host;
    host.executor = intakeExecutor();
    host.lane = laneOn(queue);
    host.processes = {std::shared_ptr<ProcessService>(), &runner};  // leaked with this
    host.cli = cliHostOnMac();
    host.outputDirectory = outputDirectory;
    host.hub = &activityHub();
    host.errors = &actionsErrorStore();
    host.info = serviceActionInfo;
    host.config = serviceMutationConfig;
    host.view = providerCurrentView;
    host.refresh = serviceRefreshAfterCommand;
    host.scanWanted = [](std::uint64_t job) { return autoScanDriver().wanted(job); };
    host.muteGc = [](const std::vector<std::string> &rootPaths) { return autoScanDriver().muteGc(rootPaths); };
    host.unmuteGc = [](std::uint64_t mute) { autoScanDriver().unmuteGc(mute); };
    host.stuckTagWrite = tagFlowStuckPid;
    host.liveRunIds = [this] { return tracker.liveRunIds(); };
    host.followUps = [this] { return !followUpsUnfinished.empty() || followUpActive != nullptr; };
    host.asking = [this] { return deleteFlow || executeFlow || picker || rejectSheets > 0; };
    host.ended = followUpGcEnded;
    return host;
}

bool usableSheetHost(NSWindow *w) {
    return w != nil && w.visible && !w.miniaturized && !w.sheet && w.attachedSheet == nil && w.canBecomeKeyWindow;
}

// foobar2000's own main window. The SDK hands it out as a bridged object
// that may be the window, a view or a view controller.
NSWindow *foobarMainWindow() {
    id object = (__bridge id)core_api::get_main_window();
    if ([object isKindOfClass:[NSWindow class]]) return (NSWindow *)object;
    if ([object isKindOfClass:[NSView class]]) return ((NSView *)object).window;
    if ([object isKindOfClass:[NSViewController class]]) {
        NSViewController *controller = (NSViewController *)object;
        return controller.isViewLoaded ? controller.view.window : nil;
    }
    return nil;
}

// The main window, else the key window, else foobar2000's main window, when
// one can take a sheet now. The last one covers an app that is running but
// was never activated (started with `open -g`): it has no main or key window.
NSWindow *activeSheetHost() {
    if (usableSheetHost(NSApp.mainWindow)) return NSApp.mainWindow;
    if (usableSheetHost(NSApp.keyWindow)) return NSApp.keyWindow;
    NSWindow *foobar = foobarMainWindow();
    if (usableSheetHost(foobar)) return foobar;
    return nil;
}

// The window for a sheet, called at the click: the one under the pointer
// (the menu was opened there, and right-clicking a window that is not key
// does not make it key), else activeSheetHost(); nil when none can take a
// sheet now (the alert then runs app-modal, for example while foobar2000's
// window is minimized).
NSWindow *sheetHostWindow() {
    const NSInteger number = [NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0];
    NSWindow *under = number > 0 ? [NSApp windowWithWindowNumber:number] : nil;  // nil: another app's
    if (usableSheetHost(under)) return under;
    return activeSheetHost();
}

// The Reject… sheet's last confirmed reason choice, for this session only
// (no setting): SIZE_MAX until the first confirmed Reject, so the first
// sheet opens on "Already in library" (rejectInitialChoice). Main thread.
size_t g_lastRejectChoice = SIZE_MAX;

// Reject…: the confirmation (doc 04 v1.2, confirm_reject), with the reason
// pop-up (IntakeRejectReason) above the free-text field.
void confirmReject(const ActionEntry &entry) {
    const size_t n = entry.roots.size();
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = n == 1 ? @"Reject this album?" : [NSString stringWithFormat:@"Reject %zu albums?", n];
    alert.informativeText = [NSString
        stringWithFormat:@"%@\n\nReject only changes the intake state. No files are deleted.",
                         NSStr(affectedAlbumsText(entry.roots))];
    [alert addButtonWithTitle:@"Reject"];   // Return
    [alert addButtonWithTitle:@"Cancel"];   // Escape

    const CGFloat width = 320, popupHeight = 26, gap = 8, fieldHeight = 22;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, popupHeight + gap + fieldHeight)];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(-3, fieldHeight + gap, width + 6, popupHeight)
                                                      pullsDown:NO];
    for (const std::string &title : rejectReasonChoices()) [popup addItemWithTitle:NSStr(title)];
    popup.accessibilityLabel = @"Reason";
    const size_t initial = rejectInitialChoice(g_lastRejectChoice);
    [popup selectItemAtIndex:static_cast<NSInteger>(initial)];
    NSTextField *reasonField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, width, fieldHeight)];
    reasonField.placeholderString = @"Reason (optional)";
    reasonField.accessibilityLabel = @"Reason for rejecting";
    reasonField.usesSingleLineMode = YES;
    [box addSubview:popup];
    [box addSubview:reasonField];
    JLIntakeRejectReason *reason = [[JLIntakeRejectReason alloc] init];
    reason.popup = popup;
    reason.field = reasonField;
    popup.target = reason;
    popup.action = @selector(choiceChanged:);
    [reason start];
    alert.accessoryView = box;
    [alert layout];
    // Other…: typing at once; a preset: the pop-up (keyboard navigation
    // permitting). Return rejects and Escape cancels either way.
    alert.window.initialFirstResponder = rejectChoiceIsOther(initial) ? (NSView *)reasonField : (NSView *)popup;

    const ActionEntry captured = entry;
    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        actionsState().rejectSheets--;
        if (response != NSAlertFirstButtonReturn) {
            logDebug("reject: cancelled in the confirmation");
            return;
        }
        g_lastRejectChoice = [reason choice];
        // run logs an Error line when it cannot start (the lane or
        // the CLI path changed while the alert was open).
        const std::string what = actionsState().runs->run(captured, [reason reason]);
        logDebug("reject: " + what);
    };
    actionsState().rejectSheets++;
    if (NSWindow *host = sheetHostWindow()) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
    } else {
        finish([alert runModal]);
    }
}

// --- Assign to other collection… (B7, main unless noted) ---

// Ends the flow `flow` if it is still the current one. Its alert and helper
// are released on a later main-queue turn, never inside the alert's own
// completion handler. By value: callers pass st.picker itself, which the
// reset below empties, and the flow must outlive this call.
void endPicker(std::shared_ptr<PickerFlow> flow) {
    if (!flow) return;
    ActionsState &st = actionsState();
    if (st.picker == flow) st.picker.reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        flow->alert = nil;
        flow->helper = nil;
    });
}

// No picker: one Error line naming the cause (doc 04 "Failure behavior":
// never modal, never inert). By value, as endPicker.
void pickerFailed(std::shared_ptr<PickerFlow> flow, const std::string &cause) {
    logError("assign-other: no picker shown: " + cause);
    endPicker(flow);
}

// The sheet's OK: the lane and the configuration again, then the assign on
// the captured roots.
std::string assignChosen(const ActionEntry &entry, const std::string &collection) {
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    ActionEntry chosen = entry;
    chosen.collection = collection;
    return actionsState().runs->run(chosen, std::string());
}

// The user confirmed Assign to `chosen`: it goes to the front of the
// hidden recent_collections list (IntakeCollectionSearch), which drops the
// names no longer listed and keeps at most five.
void rememberRecentCollection(const std::string &chosen, const std::vector<std::string> &names) {
    const std::vector<std::string> stored =
        parseRecentCollections(config::getString(config::kRecentCollections, ""));
    config::setString(config::kRecentCollections,
                      formatRecentCollections(updateRecentCollections(stored, chosen, names)));
}

void showPicker(const std::shared_ptr<PickerFlow> &flow) {
    const ActionEntry &entry = flow->entry;
    const size_t n = entry.roots.size();
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = n == 1 ? @"Assign to another collection"
                               : [NSString stringWithFormat:@"Assign %zu albums to another collection", n];
    std::string info = affectedAlbumsText(entry.roots);
    if (n == 1 && !entry.roots[0].targetCollection.empty()) {
        info += "\n\nNow: \xE2\x86\x92 " + entry.roots[0].targetCollection;  // U+2192
    }
    alert.informativeText = NSStr(info);
    NSButton *ok = [alert addButtonWithTitle:@"Assign"];
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)

    // A search field over the list (NSComboBox completes by prefix only,
    // and every collection name starts with "[").
    const CGFloat width = 380, fieldHeight = 24, gap = 8, listHeight = 12 * 22 + 4;  // about 12 rows
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, fieldHeight + gap + listHeight)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, listHeight + gap, width, fieldHeight)];
    field.placeholderString = @"Search collections";
    field.accessibilityLabel = @"Search collections";
    field.usesSingleLineMode = YES;
    field.cell.wraps = NO;
    field.cell.scrollable = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, listHeight)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.contentView.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.width = width - 4;
    [table addTableColumn:column];
    table.headerView = nil;
    table.style = NSTableViewStylePlain;
    table.rowHeight = 20;
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    table.refusesFirstResponder = YES;  // keys stay in the field
    table.allowsEmptySelection = YES;
    table.accessibilityLabel = @"Collections";
    scroll.documentView = table;
    [box addSubview:field];
    [box addSubview:scroll];

    std::vector<std::string> topRanked;
    for (const ActionRoot &r : entry.roots) topRanked.push_back(r.topRanked);
    const std::vector<std::string> suggested = suggestedCollections(topRanked, flow->names);
    const std::vector<std::string> recent = shownRecentCollections(
        parseRecentCollections(config::getString(config::kRecentCollections, "")), flow->names);
    JLIntakeCollectionPicker *helper = [[JLIntakeCollectionPicker alloc] initWithNames:flow->names
                                                                             suggested:suggested
                                                                                recent:recent];
    helper.field = field;
    helper.table = table;
    helper.okButton = ok;
    helper.cancelButton = cancel;
    field.delegate = helper;
    table.dataSource = helper;
    table.delegate = helper;
    table.target = helper;
    table.doubleAction = @selector(rowDoubleClicked:);
    alert.accessoryView = box;
    [alert layout];
    alert.window.initialFirstResponder = field;
    [helper refresh];  // empty field: the sections, nothing highlighted, Assign disabled
    flow->alert = alert;
    flow->helper = helper;

    std::shared_ptr<PickerFlow> current = flow;
    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        // The highlighted name, else the listed name the field holds.
        const std::string text = [helper chosenName];
        endPicker(current);
        if (actionsState().runs->stopped()) return;  // quit started: drop it
        if (response != NSAlertFirstButtonReturn) {
            logDebug("assign-other: cancelled in the picker");
        } else if (const std::string *listed = listedCollectionFor(current->names, text)) {
            // The listed name's own bytes, never the typed text.
            rememberRecentCollection(*listed, current->names);
            logDebug("assign-other: " + assignChosen(current->entry, *listed));
        } else {
            // Assign is disabled for anything else; never pass an unlisted
            // name to --collection.
            notRun(current->entry.action, "\"" + text + "\" is not a listed collection");
        }
    };

    // The window chosen at the click; if it can no longer take a sheet, the
    // main or key window as they are now.
    NSWindow *host = flow->hostWindow;
    if (!usableSheetHost(host)) host = activeSheetHost();
    if (host != nil) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
        return;
    }
    // App-modal, but not from here: this runs inside a main-queue block,
    // and libdispatch does not drain the main queue from a run loop nested
    // in one of its blocks, so every dispatch_async(main) in the process
    // (this component's results, the helper's updateSoon, the host's work)
    // would wait until the alert closes. From a run-loop callout the modal
    // loop drains it as usual.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        if (actionsState().runs->stopped()) {  // quit started meanwhile: no alert
            endPicker(current);
            return;
        }
        finish([alert runModal]);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void onCollectionsBudget(uint64_t serial) {
    ActionsState &st = actionsState();
    if (st.runs->stopped() || !st.picker || st.picker->serial != serial) return;
    // doc 03 v1.2 "Timeouts": read-only, reported at 10 s and killed (the
    // runner does that); its completion is then dropped.
    CliError timeout;
    timeout.code = kErrorCliTimeout;
    timeout.msg = "no answer within 10 s; stopped";
    pickerFailed(st.picker, "collections: " + renderError(timeout));
}

// A finished `collections` call; an Ok reply is parsed on the queue, so
// the main thread never walks it.
struct CollectionsReply {
    CliResult result;
    CollectionsParseResult parsed;   // Ok results only
    std::vector<std::string> names;  // collectionNames(parsed.collections)
};

void onCollections(uint64_t serial, CollectionsReply &reply) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    const CliResult &result = reply.result;
    logCliResult(result);
    if (!st.picker || st.picker->serial != serial) {
        logDebug("assign-other: a late collections result was ignored");
        return;
    }
    std::shared_ptr<PickerFlow> flow = st.picker;
    if (result.envelope.outcome != CliOutcome::Ok) {
        pickerFailed(flow, "collections: " + collectionsFailureText(result.envelope));
        return;
    }
    const CollectionsParseResult &parsed = reply.parsed;
    if (!parsed.ok) {
        pickerFailed(flow, "collections: unusable reply (" + parsed.error + ")");
        return;
    }
    if (parsed.skipped > 0 || parsed.duplicates > 0) {
        logDebug("collections: " + std::to_string(parsed.skipped) + " entr" + (parsed.skipped == 1 ? "y" : "ies") +
                 " without a usable name skipped, " + std::to_string(parsed.duplicates) +
                 " repeated name(s) dropped");
    }
    flow->names = std::move(reply.names);
    if (flow->names.empty()) {
        pickerFailed(flow, parsed.skipped > 0 ? "the CLI lists no usable collection" : "the CLI lists no collections");
        return;
    }
    showPicker(flow);
}

// Queue: builds and starts `collections --json` (building stats the CLI and
// bun paths).
void startCollectionsOnQueue(uint64_t serial, std::shared_ptr<const CliConfig> config) {
    ActionsState &st = actionsState();
    CliRequest request;
    request.command = CliCommand::Collections;
    CliRunOptions options;  // read-only: pipes, killed at the 10 s budget
    std::string refusal;
    const bool started = startCliCommand(
        st.pickerRunner, *config, request, options, st.queue,
        [serial](CliBudgetEvent) {
            dispatch_async(dispatch_get_main_queue(), ^{
                onCollectionsBudget(serial);
            });
        },
        [serial](CliResult &&result) {
            auto reply = std::make_shared<CollectionsReply>();
            reply->result = std::move(result);
            if (reply->result.envelope.outcome == CliOutcome::Ok) {
                reply->parsed = parseCollections(reply->result.envelope.data);
                reply->names = collectionNames(reply->parsed.collections);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                onCollections(serial, *reply);
            });
        },
        &refusal);
    if (!started) {
        dispatch_async(dispatch_get_main_queue(), ^{
            ActionsState &main = actionsState();
            if (main.runs->stopped() || !main.picker || main.picker->serial != serial) return;
            pickerFailed(main.picker, "collections: not started (" + refusal + ")");
        });
    }
}

// --- Execute placement… and Resume placement (B8, main unless noted) ---

// One Execute placement… flow (main thread).
struct ExecuteFlow {
    uint64_t serial = 0;
    ActionEntry entry;  // as the menu captured it
    // The sheet's window, chosen at the click (as for the picker).
    __weak NSWindow *hostWindow = nil;
    uint64_t laneToken = 0;  // the dry run's
    ExecutePlan plan;
    // While the sheet is up (released on a later main-queue turn).
    NSAlert *alert = nil;
    JLIntakeExecuteFollowUps *followUps = nil;  // its checkboxes
};

// Ends `flow` if it is still the current one; its alert is released on a
// later main-queue turn. By value, as endPicker.
void endExecuteFlow(std::shared_ptr<ExecuteFlow> flow) {
    if (!flow) return;
    ActionsState &st = actionsState();
    if (st.executeFlow == flow) st.executeFlow.reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        flow->alert = nil;
        flow->followUps = nil;
    });
}

// The lane token every run holds together.
bool holdRunLane() {
    ActionsState &st = actionsState();
    if (st.runLaneToken != 0) return true;
    st.runLaneToken = st.runs->lane().acquire(LaneHolder::Execute);
    return st.runLaneToken != 0;
}

void releaseRunLaneIfIdle() {
    ActionsState &st = actionsState();
    if (!st.tracker.empty() || st.runLaneToken == 0) return;
    st.runs->lane().finish(st.runLaneToken);
    st.runLaneToken = 0;
}

std::string runFileText(const std::string &stem) {
    return runFileName(stem);
}

// The roots of a run as MutationRoots: the root paths it was started with,
// else the ones the current snapshot has, and the target paths the
// snapshot has (errors that name the target, IntakeMutationResult rule 1c);
// no menu status (the run took minutes, so the first load after it decides
// the baseline).
std::vector<MutationRoot> runRoots(const std::vector<std::string> &ids, const std::vector<std::string> &rootPaths) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    std::vector<MutationRoot> out;
    for (size_t i = 0; i < ids.size(); i++) {
        MutationRoot r;
        r.id = ids[i];
        if (i < rootPaths.size()) r.rootPath = rootPaths[i];
        if (const IntakeRecord *record = view ? view->snapshot().recordForId(r.id) : nullptr) {
            if (r.rootPath.empty()) r.rootPath = record->rootPath;
            if (record->hasProposal && record->proposal.targetPathState == TargetPathState::Set) {
                r.targetPath = record->proposal.targetPath;
            }
        }
        out.push_back(std::move(r));
    }
    return out;
}

// A finished run's result: per-root errors, one console line, a refresh;
// `reloaded` (optional: the Execute follow-ups) runs on the main thread
// when that refresh has ended. Returns the summary (the status bar's
// result).
RunSummary applyRunResult(CliCommand command, const std::vector<MutationRoot> &roots, const EnvelopeResult &envelope,
                          std::function<void(const LoaderStatus &status)> reloaded = nullptr) {
    const RunSummary summary = summarizeRun(command, roots, envelope);
    RootErrorStore &errors = actionsErrorStore();
    for (const std::string &id : summary.outcome.succeeded) errors.clear(id);
    // A run is never killed, so never Timeout; kept generic, as onFinished.
    const bool timedOut = envelope.outcome == CliOutcome::Timeout;
    for (const auto &entry : summary.outcome.rootErrors) {
        const bool reverted =
            std::find(summary.reverted.begin(), summary.reverted.end(), entry.first) != summary.reverted.end();
        // Baseline: a reverted resume root ended approved; any other failed
        // root takes the status of the next load (approved again, still
        // placing, ...), and the tooltip stays until it leaves it.
        actionsState().runs->setRootTooltip(entry.first, entry.second,
                                            reverted ? IntakeStatus::Approved : IntakeStatus::Unknown, timedOut);
    }
    if (summary.outcome.isError) {
        logError(summary.outcome.consoleLine);
    } else {
        logInfo(summary.outcome.consoleLine);
    }
    serviceRefreshAfterCommand(std::move(reloaded));
    return summary;
}

void queueFollowUp(std::shared_ptr<FollowUpJob> job, const LoaderStatus &status);

// What applyRunResult waits for when an execute run has follow-ups (null:
// none): their job, queued once the reload after the run is back. From
// here the job counts as unfinished (followUpsUnfinished).
std::function<void(const LoaderStatus &)> followUpsAfterReload(const std::string &stem, CliCommand command,
                                                               const std::vector<std::string> &ids,
                                                               const RunFollowUps &choice, bool earlierSession) {
    if (command != CliCommand::Execute || !hasFollowUps(choice)) return nullptr;
    auto job = std::make_shared<FollowUpJob>();
    job->stem = stem;
    job->ids = ids;
    job->choice = choice;
    job->earlierSession = earlierSession;
    actionsState().followUpsUnfinished.push_back(job);
    return [job](const LoaderStatus &status) { queueFollowUp(job, status); };
}

// `job` is finished (its chain ended, or its reload failed): no line for
// it at quit.
void forgetFollowUp(const std::shared_ptr<FollowUpJob> &job) {
    std::vector<std::shared_ptr<FollowUpJob>> &unfinished = actionsState().followUpsUnfinished;
    unfinished.erase(std::remove(unfinished.begin(), unfinished.end(), job), unfinished.end());
}

// Queue: deletes a finished run's files.
void deleteRunFilesLater(const std::string &stem) {
    ActionsState &st = actionsState();
    const std::string dir = st.outputDirectory;
    const std::string name = stem;
    dispatch_async(st.queue, ^{
        const size_t n = deleteRunFiles(dir, name);
        logDebug("execute: deleted " + std::to_string(n) + " file(s) of " + name);
    });
}

// A tracked run has ended (own or adopted) with `envelope`: apply it (its
// follow-ups wait for the reload after it), forget the run, release the
// lane when it was the last, delete its files.
void finishRun(const std::string &stem, const EnvelopeResult &envelope, bool adopted) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;  // the files stay: the next session finishes it
    const TrackedRun *found = st.tracker.find(stem);
    if (found == nullptr) return;
    const TrackedRun run = *found;
    st.exitWatches.erase(stem);
    const std::vector<MutationRoot> roots = runRoots(run.ids, run.rootPaths);
    const RunSummary summary = applyRunResult(run.command, roots, envelope,
                                              followUpsAfterReload(stem, run.command, run.ids, run.followUps, adopted));
    st.tracker.remove(stem);
    activityHub().end(activityRunKey(stem), activityResultFor(summary.outcome, roots.size(), cliCommandName(run.command)));
    releaseRunLaneIfIdle();
    deleteRunFilesLater(stem);
}

void onRunSpawned(const std::string &stem, pid_t pid, bool startKnown, const ProcessStartTime &start,
                  bool runFileWritten, const std::string &runFileError) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    if (!st.tracker.spawned(stem, pid, start)) return;
    const TrackedRun *run = st.tracker.find(stem);
    const std::string name = cliCommandName(run->command);
    std::string where;
    if (runFileWritten) {
        where = "run file " + runFileText(stem);
    } else if (!startKnown) {
        where = "run file " + runFileText(stem) + " without its pid: it had already exited";
    } else {
        where = "run file " + runFileText(stem) + " without its pid";
        logError(name + ": the pid could not be added to the run file " + runFileText(stem) + " (" + runFileError +
                 "); if foobar2000 quits before the run ends, the next start finds it by its output file");
    }
    logInfo(name + ": started for " + rootCountText(run->ids.size()) + ": " + idList(run->ids) + " (pid " +
            std::to_string(pid) + ", " + where + ")");
}

void onOwnRunEnded(const std::string &stem, const CliResult &result) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    logCliResult(result);
    st.tracker.exited(stem);
    finishRun(stem, result.envelope, false);
}

void onRunRefused(const std::string &stem, const std::string &refusal) {
    ActionsState &st = actionsState();
    const TrackedRun *run = st.tracker.find(stem);
    const std::string name = run != nullptr ? cliCommandName(run->command) : "execute";
    st.tracker.remove(stem);
    activityHub().end(activityRunKey(stem), activityNotStarted(refusal));
    releaseRunLaneIfIdle();
    if (st.runs->stopped()) return;
    // A caller bug, not a root's error: no tooltip (as LaneRuns onRefused).
    logError(name + ": not started (" + refusal + ")");
}

// Queue: writes the provisional run file (no pid yet), builds and spawns the
// detached run, and rewrites the run file with the pid and start time as
// soon as the child exists. Nothing is spawned when the run file cannot be
// written: a run the next session could not find must not start.
// `stem` by value: the refusal blocks below run on the main thread after the
// caller's block (whose copy a reference would point at) has been released.
void startRunOnQueue(std::string stem, std::shared_ptr<const CliConfig> config,
                     std::shared_ptr<const CliRequest> request,
                     std::shared_ptr<const std::vector<std::string>> rootPaths, RunFollowUps followUps) {
    ActionsState &st = actionsState();
    const std::string dir = st.outputDirectory;
    CliRunOptions options;
    options.outputDirectory = dir;
    options.stdoutFileName = runOutputName(stem);
    options.stderrToDevNull = true;  // PLAN.md 3.7 step 3: nothing reads it, and it could grow unbounded
    const CliCommand command = request->command;
    const std::vector<std::string> ids = request->ids;
    RunFile provisional;
    provisional.command = command;
    provisional.provisional = true;
    provisional.ids = ids;
    provisional.rootPaths = *rootPaths;
    provisional.output = runOutputName(stem);
    provisional.followUps = followUps;  // the Execute sheet's choice, from the start
    std::string provisionalError;
    if (!writeRunFile(dir, stem, provisional, provisionalError)) {
        const std::string refusal = "the run file could not be written: " + provisionalError;
        dispatch_async(dispatch_get_main_queue(), ^{
            onRunRefused(stem, refusal);
        });
        return;
    }
    options.onSpawn = [stem, dir, provisional](const ProcessSpawnInfo &info) {
        // st.queue, before the completion.
        std::string error;
        bool written = false;
        if (info.startTimeKnown) {
            RunFile file = provisional;
            file.provisional = false;
            file.pid = static_cast<pid_t>(info.pid);
            file.start = info.startTime;
            written = writeRunFile(dir, stem, file, error);
        }
        const auto pid = static_cast<pid_t>(info.pid);
        const bool startKnown = info.startTimeKnown;
        const ProcessStartTime start = info.startTime;
        dispatch_async(dispatch_get_main_queue(), ^{
            onRunSpawned(stem, pid, startKnown, start, written, error);
        });
    };
    std::string refusal;
    const bool started = startCliCommand(
        st.runner, *config, *request, options, st.queue, nullptr,
        [stem](CliResult &&result) {
            auto shared = std::make_shared<CliResult>(std::move(result));
            dispatch_async(dispatch_get_main_queue(), ^{
                onOwnRunEnded(stem, *shared);
            });
        },
        &refusal);
    if (!started) {
        deleteRunFiles(dir, stem);  // the provisional run file; nothing ran
        dispatch_async(dispatch_get_main_queue(), ^{
            onRunRefused(stem, refusal);
        });
    }
}

// Starts `command` (Execute or Resume) on `roots` as a detached run: the
// lane and the configuration first. `followUps`: the Execute sheet's choice
// (a resume has none).
std::string startDetachedRun(CliCommand command, const std::vector<ActionRoot> &roots,
                             RunFollowUps followUps = RunFollowUps()) {
    ActionsState &st = actionsState();
    const IntakeAction action = command == CliCommand::Resume ? IntakeAction::Resume : IntakeAction::Execute;
    auto refuse = [&](const std::string &why) {
        const std::string what = notRun(action, why);
        logDebug(std::string(cliCommandName(command)) + ": " + what);
        return what;
    };
    if (st.runs->stopped()) return refuse("intake is not running");
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) return refuse(why);
    auto request = std::make_shared<CliRequest>();
    request->command = command;
    auto rootPaths = std::make_shared<std::vector<std::string>>();
    for (const ActionRoot &r : roots) {
        if (std::find(request->ids.begin(), request->ids.end(), r.id) != request->ids.end()) continue;
        request->ids.push_back(r.id);
        rootPaths->push_back(r.rootPath);
    }
    if (request->ids.empty()) return refuse("no qualifying root");
    auto config = std::make_shared<CliConfig>();
    if (!serviceMutationConfig(*config)) return refuse("intake is not running or has no CLI path");
    if (!holdRunLane()) return refuse("another intake command is still running");
    const std::string stem = uniqueRunStem(st.outputDirectory, std::chrono::system_clock::now());
    st.tracker.begin(stem, command, request->ids, *rootPaths, followUps);
    // B14: the status bar's entry for this run, until finishRun or
    // onRunRefused; its n/m follows the published views.
    activityHub().beginRun(stem, command, request->ids, albumLabel(roots.front()));
    logInfo(std::string(cliCommandName(command)) + ": starting for " + rootCountText(request->ids.size()) + ": " +
            idList(request->ids) +
            (hasFollowUps(followUps) ? (followUps.deleteLocal ? " (then swap and delete)" : " (then swap)") : ""));
    std::shared_ptr<const CliConfig> sharedConfig = config;
    std::shared_ptr<const CliRequest> sharedRequest = request;
    std::shared_ptr<const std::vector<std::string>> sharedPaths = rootPaths;
    dispatch_async(st.queue, ^{
        startRunOnQueue(stem, sharedConfig, sharedRequest, sharedPaths, followUps);
    });
    return "starting for " + rootCountText(request->ids.size());
}

// The sheet's Execute. The lane was free while the sheet was up, so roots
// that changed meanwhile (no longer approved, another target) are left out
// first, one Error line each (IntakeExecutePlan recheckPlaceable); then the
// lane and the configuration again (startDetachedRun), with the sheet's
// follow-ups.
void confirmExecute(const std::shared_ptr<ExecuteFlow> &flow, const RunFollowUps &followUps) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    const ExecuteRecheck recheck =
        recheckPlaceable(flow->plan, [&view](const std::string &id) -> const IntakeRecord * {
            return view ? view->snapshot().recordForId(id) : nullptr;
        });
    for (const auto &dropped : recheck.dropped) {
        logError("execute: " + dropped.first + " left out: " + dropped.second);
    }
    if (recheck.keep.empty()) {
        const std::string what = notRun(IntakeAction::Execute, "every root changed while the sheet was open");
        logDebug("execute: " + what);
        return;
    }
    startDetachedRun(CliCommand::Execute, recheck.keep, followUps);  // logs its start or refusal
}

void showExecuteSheet(const std::shared_ptr<ExecuteFlow> &flow) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = NSStr(executeSheetTitle(flow->plan));
    alert.informativeText = NSStr(executeSheetText(flow->plan));
    [alert addButtonWithTitle:@"Execute"];
    [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)
    // The follow-ups: swap as last confirmed (hidden configInt), delete
    // unticked.
    JLIntakeExecuteFollowUps *followUps = [[JLIntakeExecuteFollowUps alloc]
        initWithSwap:followUpSetting(config::getInt(config::kExecuteSwapAfter, kExecuteSwapAfterDefault))];
    alert.accessoryView = followUps.view;
    flow->alert = alert;
    flow->followUps = followUps;

    std::shared_ptr<ExecuteFlow> current = flow;
    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        const RunFollowUps choice = [current->followUps choice];
        endExecuteFlow(current);
        if (actionsState().runs->stopped()) return;  // quit started: drop it
        if (response != NSAlertFirstButtonReturn) {
            logDebug("execute: cancelled in the sheet");
        } else {
            config::setInt(config::kExecuteSwapAfter, choice.swap ? 1 : 0);  // delete is never saved
            // The lane and the configuration again (startDetachedRun).
            confirmExecute(current, choice);
        }
    };
    // The window chosen at the click; if it can no longer take a sheet, the
    // main or key window as they are now.
    NSWindow *host = flow->hostWindow;
    if (!usableSheetHost(host)) host = activeSheetHost();
    if (host != nil) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
        return;
    }
    // App-modal from a run-loop callout, never inside this main-queue block
    // (see showPicker: the main queue must keep draining while it is up).
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        if (actionsState().runs->stopped()) {
            endExecuteFlow(current);
            return;
        }
        finish([alert runModal]);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void onExecuteDryRunBudget(uint64_t serial, uint64_t token, const std::vector<MutationRoot> &roots,
                           CliBudgetEvent event) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    // The lane release and its Info line (no E_CLI_TIMEOUT: doc 03 excepts
    // execute); the late result is dropped. The confirmation still comes and
    // says the check did not finish in 10 s (doc 04 v1.2 "Mutation lane"):
    // every captured root, unchecked; execute checks each again.
    st.runs->reportBudget(token, CliCommand::Execute, roots, event);
    if (!st.executeFlow || st.executeFlow->serial != serial) return;
    std::shared_ptr<ExecuteFlow> flow = st.executeFlow;
    flow->plan = planUnchecked(flow->entry.roots);
    logDebug(std::string(kExecuteDryRunName) + ": " + executeSheetSummary(flow->plan));
    showExecuteSheet(flow);
}

void onExecuteDryRun(uint64_t serial, uint64_t token, const std::vector<MutationRoot> &roots, const CliResult &result) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    logCliResult(result);
    // B14: the dry run's entry ends with its answer, a late one included
    // (Q2: it shows until then, even after the 10 s report freed the lane).
    activityHub().end(activityLaneKey(token),
                      activityResultFor(summarizeMutation(CliCommand::Execute, roots, result.envelope, kExecuteDryRunName),
                                        roots.size(), kExecuteDryRunName));
    if (!st.runs->lane().finish(token)) {
        logInfo("execute: a late dry-run result was ignored");
        return;
    }
    if (!st.executeFlow || st.executeFlow->serial != serial) return;
    std::shared_ptr<ExecuteFlow> flow = st.executeFlow;
    flow->plan = planExecute(flow->entry.roots, result.envelope);
    const ExecutePlan &plan = flow->plan;

    // Roots the dry run refused: their error as a tooltip (doc 04 "Failure
    // behavior"), baseline the menu's status, and a refresh to show it.
    if (!plan.outcome.rootErrors.empty()) {
        std::unordered_map<std::string, IntakeStatus> menuStatus;
        for (const ActionRoot &r : flow->entry.roots) menuStatus.emplace(r.id, r.status);
        RootErrorStore &errors = actionsErrorStore();
        for (const auto &entry : plan.outcome.rootErrors) {
            auto status = menuStatus.find(entry.first);
            errors.set(entry.first, entry.second, status == menuStatus.end() ? IntakeStatus::Unknown : status->second);
            logDebug("tooltip " + entry.first + " until its status changes: " + entry.second);
        }
        serviceRefreshAfterCommand();
    }
    const bool reported = !plan.outcome.rootErrors.empty() || plan.outcome.isError;
    if (reported) logError(plan.outcome.consoleLine);
    if (plan.placeable.empty()) {
        if (!reported) {
            logError(std::string(kExecuteDryRunName) + ": no root can be placed (the dry run listed none of them)");
        }
        endExecuteFlow(flow);
        return;
    }
    logDebug(std::string(kExecuteDryRunName) + ": " + executeSheetSummary(plan));
    showExecuteSheet(flow);
}

// Queue: builds and starts `execute <ids> --dry-run --json`.
void startExecuteDryRunOnQueue(uint64_t serial, uint64_t token, std::shared_ptr<const CliConfig> config,
                               std::shared_ptr<const CliRequest> request,
                               std::shared_ptr<const std::vector<MutationRoot>> roots) {
    ActionsState &st = actionsState();
    CliRunOptions options;  // ExecuteDryRun: output files, a lane release at the budget, never killed
    options.outputDirectory = st.outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        st.runner, *config, *request, options, st.queue,
        [serial, token, roots](CliBudgetEvent event) {
            dispatch_async(dispatch_get_main_queue(), ^{
                onExecuteDryRunBudget(serial, token, *roots, event);
            });
        },
        [serial, token, roots](CliResult &&result) {
            auto shared = std::make_shared<CliResult>(std::move(result));
            dispatch_async(dispatch_get_main_queue(), ^{
                onExecuteDryRun(serial, token, *roots, *shared);
            });
        },
        &refusal);
    if (!started) {
        dispatch_async(dispatch_get_main_queue(), ^{
            ActionsState &main = actionsState();
            main.runs->refused(token, CliCommand::Execute, refusal);
            if (!main.runs->stopped() && main.executeFlow && main.executeFlow->serial == serial) {
                endExecuteFlow(main.executeFlow);
            }
        });
    }
}

// --- Swap to library paths and Delete local copy… (B9, main unless noted) ---

std::unordered_set<std::string> rootIdSet(const std::vector<ActionRoot> &roots) {
    std::unordered_set<std::string> ids;
    for (const ActionRoot &r : roots) ids.insert(r.id);
    return ids;
}

t_size activePlaylist() {
    auto pm = playlist_manager::get();
    const t_size active = pm->get_active_playlist();
    return active < pm->get_playlist_count() ? active : SIZE_MAX;
}

// How long the Delete confirmation waits for the sidecar reads, and with
// CLI 0.5.0 for gc's own list (as the execute dry run's 10 s report).
constexpr double kDeleteReadSeconds = 10.0;

// The entries of every playlist that still point at an income path of
// `ids` (IntakeSwap incomeRowCensus: fail closed, `first` first), and of
// them the entries Swap never moves, judged by each root's files[] in
// `files` (a shadow, a file files[] does not list, no target; a root
// missing from `files` counts as movable: Swap decides). `census`
// (optional) gets the census itself.
GcIncomeRows countIncomeRows(const IntakeView &view, const std::unordered_set<std::string> &ids,
                             const PlaylistRef &first,
                             const std::unordered_map<std::string, PlacedRootFiles> *files,
                             IncomeRowCensus *census = nullptr) {
    const auto started = std::chrono::steady_clock::now();
    IncomeRowCensus c = incomeRowCensus(ids, view, first);
    {
        // Main thread over every playlist: its cost on a large profile is
        // what the in-app run measures.
        const long long micros = std::chrono::duration_cast<std::chrono::microseconds>(
                                     std::chrono::steady_clock::now() - started)
                                     .count();
        char line[200];
        snprintf(line, sizeof line,
                 "delete: income-row census over %zu playlist(s): %zu income entries in %zu, %zu unchecked, %lld.%03lld ms",
                 static_cast<size_t>(playlist_manager::get()->get_playlist_count()), c.total, c.playlists.size(),
                 c.unchecked, micros / 1000, micros % 1000);
        logDebug(line);
    }
    GcIncomeRows out;
    out.rows = c.total;
    out.inFirst = c.inFirst;
    out.playlists = c.playlists.size();
    out.unchecked = c.unchecked;
    if (files != nullptr && !c.rows.empty()) {
        ViewScratch scratch;
        std::string key;
        for (size_t i = 0; i < c.rows.size(); i++) {
            auto f = files->find(c.rows[i].rootId);
            if (f == files->end()) continue;
            SwapSkip skip = SwapSkip::NotInSidecar;
            if (view.matchKey(c.rows[i].native, scratch, key)) skip = planSwap(f->second, key, jl::path::kNative).skip;
            if (skip == SwapSkip::Shadow || skip == SwapSkip::NotInSidecar || skip == SwapSkip::NoTarget) {
                out.noLibraryCopy += c.entries[i];
            }
        }
    }
    if (census != nullptr) *census = std::move(c);
    return out;
}

// One Delete local copy… flow (main thread).
struct DeleteFlow {
    uint64_t serial = 0;
    ActionEntry entry;  // its roots: gcEligibleRoots of the menu's
    // The sheet's window, chosen at the click (as for the picker).
    __weak NSWindow *hostWindow = nil;
    // The playlist the click came from (the active one then): counted first
    // and swapped first; every other playlist is counted and swapped too.
    PlaylistRef playlist;
    bool filesRead = false;  // the sidecar reads came back (the 10 s limit no longer applies)
    std::unordered_map<std::string, PlacedRootFiles> files;  // by root id, the roots that were read
    std::vector<GcConfirmRoot> confirm;
    GcIncomeRows income;
    // CLI 0.5.0: the `gc --dry-run` whose reply this flow waits for (its
    // lane token, 0: none, or it has come), that reply and the roots it
    // names, and where gc's list stands in what the sheet shows.
    uint64_t dryRun = 0;
    std::optional<EnvelopeResult> dryRunReply;
    std::shared_ptr<const std::vector<MutationRoot>> dryRunRoots;
    GcListState list;
    bool sheetOpened = false;
    bool sheetClosed = false;
    // While the sheet is up (released on a later main-queue turn).
    NSAlert *alert = nil;
};

// Ends `flow` if it is still the current one; its alert is released on a
// later main-queue turn. By value, as endPicker.
void endDeleteFlow(std::shared_ptr<DeleteFlow> flow) {
    if (!flow) return;
    ActionsState &st = actionsState();
    if (st.deleteFlow == flow) st.deleteFlow.reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        flow->alert = nil;
    });
}

// Delete confirmed: the captured roots against the current snapshot
// (IntakeGcPlan recheckGcRoots, one Error line per root dropped), then the
// lane and the configuration, then gc.
void deleteConfirmed(std::shared_ptr<DeleteFlow> flow) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    // An inert view keeps the last snapshot: nothing goes to a CLI the
    // version gate (or a failed load) has set aside.
    if (view && view->isInert()) {
        notRun(IntakeAction::DeleteLocal, "intake is inert: " + view->inertReason());
        endDeleteFlow(flow);
        return;
    }
    const GcRecheck recheck = recheckGcRoots(flow->entry.roots, [&view](const std::string &id) -> const IntakeRecord * {
        return view ? view->snapshot().recordForId(id) : nullptr;
    });
    for (const auto &dropped : recheck.dropped) {
        logError("delete-local: " + dropped.first + " left out: " + dropped.second);
    }
    if (recheck.keep.empty()) {
        notRun(IntakeAction::DeleteLocal, "every root changed while the confirmation was open");
        endDeleteFlow(flow);
        return;
    }
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) {
        notRun(IntakeAction::DeleteLocal, why);
        endDeleteFlow(flow);
        return;
    }
    ActionEntry kept = flow->entry;
    kept.roots = recheck.keep;
    const std::string what = actionsState().runs->run(kept, std::string());
    logDebug("delete-local: " + what);
    endDeleteFlow(flow);
}

// "Swap, then delete", the end: gc only when no entry of any playlist still
// points at an income path of these roots and none was left unchecked
// (deleting files that rows still point at would leave dead entries).
void deleteAfterSwapCheck(std::shared_ptr<DeleteFlow> flow) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view) {
        notRun(IntakeAction::DeleteLocal, "no intake data to check the playlists; nothing deleted");
        endDeleteFlow(flow);
        return;
    }
    const GcIncomeRows left = countIncomeRows(*view, rootIdSet(flow->entry.roots), flow->playlist, nullptr);
    if (!left.clear()) {
        std::string why;
        if (left.rows > 0) {
            why = std::to_string(left.rows) + " row(s) in " + std::to_string(left.playlists) +
                  " playlist(s) still point at the income paths of these roots";
        }
        if (left.unchecked > 0) {
            why += (why.empty() ? "" : "; ") + std::to_string(left.unchecked) +
                   " playlist row(s) on a slow volume or under a share link could not be checked";
        }
        notRun(IntakeAction::DeleteLocal, why + "; nothing deleted");
        endDeleteFlow(flow);
        return;
    }
    deleteConfirmed(flow);
}

// Swaps the playlist rows of `ids` that still point at their income paths,
// one playlist of `pending` after the other (each found again; gone or
// without such rows: skipped), then calls `done`. Used by "Swap, then
// delete" and by the Execute follow-ups.
struct SwapChain {
    std::unordered_set<std::string> ids;
    std::vector<PlaylistRef> pending;
    std::function<void()> done;
    // A swap did not start (another swap running, ...): true goes on with
    // the next playlist, false ends the chain there (`done` never runs).
    std::function<bool(const std::string &why)> notStarted;
};

// One step: the next playlist of `chain` from `next` on.
void swapChainNext(std::shared_ptr<SwapChain> chain, size_t next) {
    if (actionsState().runs->stopped()) return;
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    while (view && next < chain->pending.size()) {
        const t_size playlist = findPlaylist(chain->pending[next++]);
        if (playlist == SIZE_MAX) continue;
        NativePathMenuBudget budget;
        std::vector<SwapRow> rows = swapIncomeRows(playlist, chain->ids, *view, &budget);
        if (rows.empty()) continue;
        std::string why;
        const bool started = swapStart(
            playlist, std::move(rows), view,
            [chain, next](const SwapResult &) {
                if (actionsState().runs->stopped()) return;
                swapChainNext(chain, next);
            },
            why);
        if (started) return;
        if (!chain->notStarted(why)) return;
    }
    chain->done();
}

// "Swap, then delete": the rows of these roots that still point at income
// paths are swapped, in the playlist the click came from first, then in
// every other playlist that holds such rows (a locked one keeps them); gc
// runs only when none is left anywhere afterwards and none was unchecked
// (deleteAfterSwapCheck). A swap that does not start ends the flow.
void deleteAfterSwap(std::shared_ptr<DeleteFlow> flow) {
    if (!flow->income.offerSwap()) {
        notRun(IntakeAction::DeleteLocal, "\"Swap, then delete\" was not offered; nothing deleted");
        endDeleteFlow(flow);
        return;
    }
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    auto chain = std::make_shared<SwapChain>();
    chain->ids = rootIdSet(flow->entry.roots);
    if (view) {
        IncomeRowCensus census;
        countIncomeRows(*view, chain->ids, flow->playlist, nullptr, &census);
        chain->pending = std::move(census.playlists);
    }
    chain->done = [flow] { deleteAfterSwapCheck(flow); };
    chain->notStarted = [flow](const std::string &why) {
        notRun(IntakeAction::DeleteLocal, "the swap did not start: " + why);
        endDeleteFlow(flow);
        return false;
    };
    swapChainNext(chain, 0);
}

void showDeleteSheet(const std::shared_ptr<DeleteFlow> &flow) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = NSStr(gcConfirmTitle(flow->entry.roots.size()));
    alert.informativeText = NSStr(gcConfirmText(flow->confirm, flow->income, flow->list));
    NSButton *deleteButton = [alert addButtonWithTitle:@"Delete"];
    if ([deleteButton respondsToSelector:@selector(setHasDestructiveAction:)]) deleteButton.hasDestructiveAction = YES;
    [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)
    if (flow->income.offerSwap()) [alert addButtonWithTitle:@"Swap, then delete"];
    flow->alert = alert;

    std::shared_ptr<DeleteFlow> current = flow;
    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        current->sheetClosed = true;
        if (actionsState().runs->stopped()) {  // quit started: drop it
            endDeleteFlow(current);
            return;
        }
        if (response == NSAlertFirstButtonReturn) {
            deleteConfirmed(current);
        } else if (response == NSAlertThirdButtonReturn && current->income.offerSwap()) {
            deleteAfterSwap(current);
        } else {
            logDebug("delete-local: cancelled in the confirmation");
            endDeleteFlow(current);
        }
    };
    // The window chosen at the click; if it can no longer take a sheet, the
    // main or key window as they are now.
    NSWindow *host = flow->hostWindow;
    if (!usableSheetHost(host)) host = activeSheetHost();
    if (host != nil) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
        return;
    }
    // App-modal from a run-loop callout, never inside this main-queue block
    // (see showPicker: the main queue must keep draining while it is up).
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        if (actionsState().runs->stopped()) {
            endDeleteFlow(current);
            return;
        }
        finish([alert runModal]);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

// The sidecars are read, and gc's own list is in, not asked for, or late:
// counts the rows and opens the sheet. B14: the census entry ends here,
// failed when an album has no list (activityReadsResult).
void openDeleteSheet(const std::shared_ptr<DeleteFlow> &flow) {
    flow->sheetOpened = true;
    activityHub().end(activityCensusKey(flow->serial),
                      activityReadsResult(flow->entry.roots.size(), gcUnreadErrors(flow->confirm)));
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    flow->income = view ? countIncomeRows(*view, rootIdSet(flow->entry.roots), flow->playlist, &flow->files)
                        : GcIncomeRows();
    logDebug("delete-local: confirmation: " + gcConfirmSummary(flow->confirm, flow->income, flow->list));
    showDeleteSheet(flow);
}

// --- gc's own list for the confirmation (CLI 0.5.0) ---
//
// `gc <ids> --dry-run --json` runs on the lane next to the sidecar reads
// (which the rows' census needs anyway) and lists every file gc would
// dispose of. It verifies the library copies first, so it reads every
// placed file over the network and often misses the 10 s: the lane is then
// released (as for every dry run), the sheet opens on the albums' records,
// and the reply replaces that list if it comes while the sheet is open.
// This is the one late dry-run result that is used: it changes only what
// the sheet says; what is deleted is still decided by recheckGcRoots, the
// gc guard and gc itself. The call is never stopped before the 15-minute
// cap, so one runs at a time: a new Delete waits for it when it covers the
// same roots, and otherwise goes without (gcDryRunUse).

// The dry run on `token` lets go of the lane, when it still holds it: at
// its 10 s report, or when the sheet opens without it.
void releaseGcDryRun(uint64_t token) {
    if (token == 0 || !actionsState().runs->lane().reportBudget(token)) return;
    logInfo(std::string(kGcDryRunName) +
            ": no answer within 10 s; the lane is free again, and its list is shown if it comes while the "
            "confirmation is open");
}

// The dry run on `token` has ended with `reply` (`roots`: those it named):
// its list goes to the flow that waits for it, if there still is one.
void onGcList(uint64_t token, std::shared_ptr<const std::vector<MutationRoot>> roots, const EnvelopeResult &reply) {
    ActionsState &st = actionsState();
    std::shared_ptr<DeleteFlow> flow = st.deleteFlow;
    if (!flow || flow->dryRun != token || !roots) {
        logDebug(std::string(kGcDryRunName) + ": ended; no confirmation waits for its list");
        return;
    }
    flow->dryRun = 0;
    if (!flow->filesRead) {  // onDeleteFilesRead goes on with it
        flow->dryRunReply = reply;
        flow->dryRunRoots = std::move(roots);
        return;
    }
    flow->list = applyGcDryRun(flow->confirm, *roots, reply);
    if (!flow->sheetOpened) {
        openDeleteSheet(flow);
        return;
    }
    if (flow->sheetClosed || flow->alert == nil) return;
    flow->alert.informativeText = NSStr(gcConfirmText(flow->confirm, flow->income, flow->list));
    [flow->alert layout];
    logDebug("delete-local: the confirmation's list is replaced: " +
             gcConfirmSummary(flow->confirm, flow->income, flow->list));
}

// The running dry run `token` is over: the lane, and the roots it named
// (null when it is not the one running).
std::shared_ptr<const std::vector<MutationRoot>> endGcDryRun(uint64_t token) {
    ActionsState &st = actionsState();
    st.runs->lane().finish(token);
    if (st.gcDryRunToken != token) return nullptr;
    st.gcDryRunToken = 0;
    return std::move(st.gcDryRunRoots);
}

// Queue: builds and starts `gc <ids> --dry-run --json`.
void startGcDryRunOnQueue(uint64_t token, std::shared_ptr<const CliConfig> config,
                          std::shared_ptr<const CliRequest> request) {
    ActionsState &st = actionsState();
    CliRunOptions options;  // Mutating: output files, a report at the budget, killed at the hard cap
    options.outputDirectory = st.outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        st.runner, *config, *request, options, st.queue,
        [token](CliBudgetEvent) {
            dispatch_async(dispatch_get_main_queue(), ^{
                // No E_CLI_TIMEOUT on its roots: nothing is waiting but a sheet.
                if (!actionsState().runs->stopped()) releaseGcDryRun(token);
            });
        },
        [token](CliResult &&result) {
            auto shared = std::make_shared<CliResult>(std::move(result));
            dispatch_async(dispatch_get_main_queue(), ^{
                auto roots = endGcDryRun(token);
                if (actionsState().runs->stopped()) return;
                logCliResult(*shared);
                onGcList(token, std::move(roots), shared->envelope);
            });
        },
        &refusal);
    if (started) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        auto roots = endGcDryRun(token);
        if (actionsState().runs->stopped()) return;
        // A caller bug, as in LaneRuns onRefused; the sheet opens on the records.
        logError(std::string(kGcDryRunName) + ": not started (" + refusal + ")");
        EnvelopeResult failed;
        failed.outcome = CliOutcome::Failed;
        failed.errors.push_back({"E_NOT_STARTED", "not started (" + refusal + ")", std::string(), false});
        onGcList(token, std::move(roots), failed);
    });
}

// Asks gc for its list for `flow` (a 0.5.0 CLI, the lane free).
void startGcDryRun(const std::shared_ptr<DeleteFlow> &flow) {
    ActionsState &st = actionsState();
    CliRequest request;
    CliConfig config;
    std::string refusal;
    if (!requestForEntry(flow->entry, std::string(), request, &refusal) || !serviceMutationConfig(config)) {
        flow->list.list = GcList::Failed;
        flow->list.error = refusal.empty() ? "intake is not running or has no CLI path" : refusal;
        return;
    }
    request.dryRun = true;
    std::vector<std::string> running;
    if (st.gcDryRunToken != 0 && st.gcDryRunRoots) {
        for (const MutationRoot &r : *st.gcDryRunRoots) running.push_back(r.id);
    }
    switch (gcDryRunUse(request.ids, running)) {
        case GcDryRunUse::Wait:
            logDebug(std::string(kGcDryRunName) + ": the one still running covers " + idList(request.ids) +
                     "; waiting for it");
            flow->dryRun = st.gcDryRunToken;
            return;
        case GcDryRunUse::Without:
            logDebug(std::string(kGcDryRunName) + ": one for " + idList(running) + " is still running; none started for " +
                     idList(request.ids));
            flow->list.list = GcList::OtherAlbum;
            return;
        case GcDryRunUse::Start: break;
    }
    const uint64_t token = st.runs->lane().acquire(laneHolderFor(request));
    if (token == 0) {  // checked by the caller (whyNotStartable)
        flow->list.list = GcList::Failed;
        flow->list.error = "another intake command is still running";
        return;
    }
    auto roots = std::make_shared<std::vector<MutationRoot>>();
    for (const ActionRoot &r : flow->entry.roots) {
        // As gc's own call: E_VERIFY names placed.target_path (rule 1c).
        roots->push_back({r.id, r.rootPath, r.status, r.placedTargetPath.empty() ? r.targetPath : r.placedTargetPath});
    }
    st.gcDryRunToken = token;
    st.gcDryRunRoots = roots;
    flow->dryRun = token;
    logInfo(std::string(kGcDryRunName) + ": starting for " + rootCountText(request.ids.size()) + ": " +
            idList(request.ids));
    auto sharedConfig = std::make_shared<const CliConfig>(std::move(config));
    auto sharedRequest = std::make_shared<const CliRequest>(std::move(request));
    dispatch_async(st.queue, ^{
        startGcDryRunOnQueue(token, sharedConfig, sharedRequest);
    });
}

void onDeleteFilesRead(uint64_t serial, std::vector<PlacedFilesReply> &replies) {
    ActionsState &st = actionsState();
    // B14: a reply after the 10 s timeout, or the quit, finds its entry
    // ended already.
    if (st.runs->stopped() || !st.deleteFlow || st.deleteFlow->serial != serial) {
        std::vector<std::string> unread;
        for (const PlacedFilesReply &r : replies) {
            if (!r.ok) unread.push_back(r.error);
        }
        activityHub().end(activityCensusKey(serial), activityReadsResult(replies.size(), unread));
        return;
    }
    std::shared_ptr<DeleteFlow> flow = st.deleteFlow;
    flow->filesRead = true;
    flow->confirm.clear();
    flow->files.clear();
    for (const ActionRoot &root : flow->entry.roots) {
        const PlacedFilesReply *reply = nullptr;
        for (const PlacedFilesReply &r : replies) {
            if (r.id == root.id) reply = &r;
        }
        if (reply != nullptr && reply->ok) {
            flow->confirm.push_back(gcConfirmRoot(root, &reply->files, std::string()));
            flow->files[root.id] = reply->files;
        } else {
            const std::string error = reply != nullptr ? reply->error : std::string("no longer listed by intake status");
            logDebug("delete-local: no file list for " + root.id + ": " + error);
            flow->confirm.push_back(gcConfirmRoot(root, nullptr, error));
        }
    }
    if (flow->dryRun != 0) return;  // gc's list is on its way: onGcList or the 10 s limit go on
    if (flow->dryRunReply) flow->list = applyGcDryRun(flow->confirm, *flow->dryRunRoots, *flow->dryRunReply);
    openDeleteSheet(flow);
}

// --- Execute follow-ups (main) ---
//
// The Execute sheet's checkboxes, kept in the run file (RunFollowUps) and
// run when the run ends (own, adopted, or finished by the leftover scan),
// after its result and the reload that follows (applyRunResult): swap the
// rows of the roots now placed in every playlist (SwapChain, no lane), then,
// when chosen, take the lane, count the rows left (the Delete census) and
// run gc on the roots that pass the gc guard and whose census is clear
// (IntakeExecuteFollowUp); the others are kept with an Info line and a
// tooltip. The ticked checkbox is the confirm_gc confirmation for exactly
// those roots: no sheet. One chain at a time; a quit drops the rest, with
// one Info line per run whose follow-ups had not finished (actionsShutdown).

void startNextFollowUp();

// The current chain has ended (each chain gets here once).
void endFollowUp() {
    ActionsState &st = actionsState();
    if (st.followUpActive) forgetFollowUp(st.followUpActive);
    st.followUpActive.reset();
    startNextFollowUp();
}

void followUpGcEnded(uint64_t token) {
    ActionsState &st = actionsState();
    if (token == 0 || token != st.followUpGcToken) return;
    st.followUpGcToken = 0;
    endFollowUp();
}

// The run's reload is back: its follow-ups join the queue, unless that load
// failed (the statuses it would go by are not the run's).
void queueFollowUp(std::shared_ptr<FollowUpJob> job, const LoaderStatus &status) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    if (status.state != LoaderState::Ready) {
        logInfo("execute: no swap or delete after run " + job->stem + ": the reload after it did not succeed (" +
                loaderStateName(status.state) + (status.error.empty() ? std::string() : ": " + status.error) + ")");
        forgetFollowUp(job);
        return;
    }
    st.followUps.push_back(std::move(job));
    startNextFollowUp();
}

// The delete step, after the swap: the lane, the census, gc on the roots
// that pass; every path ends the chain (a started gc ends it when it ends).
void followUpDelete(std::shared_ptr<FollowUpJob> job) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    if (!job->choice.deleteLocal) {
        endFollowUp();
        return;
    }
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    std::string refusal = actionsState().runs->whyNotStartable();
    if (refusal.empty() && !view) refusal = "no intake data to check the playlists";
    if (refusal.empty() && view->isInert()) refusal = "intake is inert: " + view->inertReason();
    uint64_t token = 0;
    if (refusal.empty()) {
        token = st.runs->lane().acquire(LaneHolder::Mutating);
        if (token == 0) refusal = "another intake command is still running";
    }
    // After the swap, so swapped rows count as library rows.
    std::unordered_map<std::string, size_t> left;
    size_t unchecked = 0;
    if (refusal.empty()) {
        IncomeRowCensus census;
        const std::unordered_set<std::string> ids(job->swapped.begin(), job->swapped.end());
        countIncomeRows(*view, ids, playlistRefFor(activePlaylist()), nullptr, &census);
        for (size_t i = 0; i < census.rows.size(); i++) left[census.rows[i].rootId] += census.entries[i];
        unchecked = census.unchecked;
    }
    const FollowUpGcPlan plan = planFollowUpGc(
        job->swapped,
        [&view](const std::string &id) -> const IntakeRecord * {
            return view ? view->snapshot().recordForId(id) : nullptr;
        },
        left, unchecked, refusal);
    RootErrorStore &errors = actionsErrorStore();
    for (const FollowUpSkip &skip : plan.skipped) {
        logInfo(followUpSkipLine(job->stem, skip));
        errors.set(skip.id, followUpSkipTooltip(skip), skip.baseline);
    }
    if (!plan.gc.empty()) {
        ActionEntry entry;
        entry.action = IntakeAction::DeleteLocal;
        entry.title = "Delete local copy";
        entry.enabled = true;
        entry.roots = plan.gc;
        logDebug("delete-local: \"Then delete the local copies\" in the Execute sheet confirms gc for " +
                 rootCountText(plan.gc.size()) + " of run " + job->stem);
        st.followUpGcToken = token;
        actionsState().runs->run(entry, std::string(), token);  // logs its start, or why not (and releases the token)
        if (st.runs->lane().busy()) return;                // gc runs: followUpGcEnded ends the chain
        st.followUpGcToken = 0;
    } else if (token != 0) {
        st.runs->lane().finish(token);
    }
    if (!plan.skipped.empty()) serviceRefreshAfterCommand();  // shows the tooltips
    endFollowUp();
}

void startNextFollowUp() {
    ActionsState &st = actionsState();
    if (st.runs->stopped() || st.followUpActive || st.followUps.empty()) return;
    std::shared_ptr<FollowUpJob> job = st.followUps.front();
    st.followUps.pop_front();
    st.followUpActive = job;
    if (job->earlierSession) logInfo(earlierRunFollowUpLine(job->stem, job->choice));
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view || view->isInert()) {
        logInfo("execute: no swap or delete after run " + job->stem + ": " +
                (view ? "intake is inert: " + view->inertReason() : std::string("no intake data")));
        endFollowUp();
        return;
    }
    const FollowUpSwapPlan plan = planFollowUpSwap(
        job->ids, [&view](const std::string &id) { return view->snapshot().recordForId(id); });
    for (const auto &skipped : plan.notSwapped) {
        logDebug("execute: run " + job->stem + ": no swap for " + skipped.first + ": " + skipped.second);
    }
    if (plan.swap.empty()) {
        logInfo("execute: no swap or delete after run " + job->stem +
                ": none of its roots is placed with placed.verified");
        endFollowUp();
        return;
    }
    job->swapped = plan.swap;
    auto chain = std::make_shared<SwapChain>();
    chain->ids.insert(plan.swap.begin(), plan.swap.end());
    IncomeRowCensus census;
    countIncomeRows(*view, chain->ids, playlistRefFor(activePlaylist()), nullptr, &census);
    chain->pending = std::move(census.playlists);
    logInfo("execute: after run " + job->stem + ": swap for " + rootCountText(plan.swap.size()) + " (" +
            std::to_string(census.total) + " playlist row(s) in " + std::to_string(chain->pending.size()) +
            " playlist(s))" + (job->choice.deleteLocal ? ", then delete" : ""));
    const std::string stem = job->stem;
    chain->done = [job] { followUpDelete(job); };
    chain->notStarted = [stem](const std::string &why) {
        // The delete census finds the rows it left.
        logInfo("execute: after run " + stem + ": a playlist was not swapped: " + why);
        return true;
    };
    swapChainNext(chain, 0);
}

// --- leftover runs (B8) ---

// Queue -> main: an adopted run's process has ended.
void onAdoptedRunEnded(const std::string &stem, const EnvelopeResult &envelope) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    const TrackedRun *run = st.tracker.find(stem);
    if (run == nullptr) return;
    logInfo(std::string(cliCommandName(run->command)) + ": the run adopted from an earlier session (pid " +
            std::to_string(run->pid) + ") has ended");
    st.tracker.exited(stem);
    finishRun(stem, envelope, true);
}

void watchAdoptedRun(const TrackedRun &run) {
    ActionsState &st = actionsState();
    const std::string stem = run.stem;
    const std::string dir = st.outputDirectory;
    st.exitWatches[stem] = watchExitOnMac()(run.pid, run.start, laneOn(st.queue), [stem, dir]() {
        // st.queue: the output is complete now.
        std::string text, error;
        if (!readRunOutput(dir, runOutputName(stem), text, error)) text.clear();
        auto envelope = std::make_shared<EnvelopeResult>(parseDetachedOutput(text, error));
        dispatch_async(dispatch_get_main_queue(), ^{
            onAdoptedRunEnded(stem, *envelope);
        });
    });
}

struct RunScanResult {
    LeftoverScan scan;
    std::vector<EnvelopeResult> finished;  // aligned with scan.finish
};

void onRunScan(const std::shared_ptr<RunScanResult> &result) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    const LeftoverScan &scan = result->scan;
    if (!scan.error.empty()) logError("execute: cannot check for leftover runs: " + scan.error);
    for (const std::string &note : scan.notes) logDebug("execute: removed " + note);
    if (!scan.swept.empty()) {
        logInfo("execute: removed " + std::to_string(scan.swept.size()) + " leftover file(s) from " +
                st.outputDirectory + " that belonged to no run");
    }
    for (const LeftoverRun &run : scan.adopt) {
        // Tag writes go to the tag flow; they never enter the tracker.
        if (isTagWriteStem(run.stem)) {
            tagFlowAdopt(run);
            continue;
        }
        if (!st.tracker.adopt(run.stem, run.file)) continue;
        if (!holdRunLane()) logDebug("execute: the lane was busy while adopting " + run.stem);
        const std::string name = cliCommandName(run.file.command);
        if (run.byOutput) {
            logDebug(name + ": the run file " + runFileText(run.stem) +
                     " has no pid (written before its start); pid " + std::to_string(run.file.pid) +
                     " still has its output open");
        }
        logInfo(name + ": adopted a run from an earlier session: pid " + std::to_string(run.file.pid) + ", " +
                rootCountText(run.file.ids.size()) + ": " + idList(run.file.ids) + " (run file " +
                runFileText(run.stem) + "); intake commands wait until it ends");
        // B14: an entry like an own run's, ended by finishRun.
        if (!run.file.ids.empty()) {
            activityHub().beginRun(run.stem, run.file.command, run.file.ids,
                                   activityHub().labelFor(run.file.ids.front(),
                                                          run.file.rootPaths.empty() ? std::string() : run.file.rootPaths.front()));
        }
        watchAdoptedRun(*st.tracker.find(run.stem));
    }
    for (size_t i = 0; i < scan.finish.size(); i++) {
        const LeftoverRun &run = scan.finish[i];
        if (isTagWriteStem(run.stem)) {
            tagFlowFinishLeftover(run, result->finished[i]);
            continue;
        }
        const std::string name = cliCommandName(run.file.command);
        const std::string pid = run.file.provisional ? std::string("no pid recorded")
                                                     : "pid " + std::to_string(run.file.pid);
        logInfo(name + ": a run from an earlier session has ended (" + pid + ", " +
                rootCountText(run.file.ids.size()) + ": " + idList(run.file.ids) + ", run file " +
                runFileText(run.stem) + "); applying its result");
        applyRunResult(run.file.command, runRoots(run.file.ids, run.file.rootPaths), result->finished[i],
                       followUpsAfterReload(run.stem, run.file.command, run.file.ids, run.file.followUps, true));
        deleteRunFilesLater(run.stem);
    }
    st.runs->runScanDone();
}

// Main thread: the "Assign to other collection…" flow for `entry` (see the
// top of IntakeActions.h). Returns what happened so far, for a log line.
std::string actionsAssignOther(const ActionEntry &entry) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    if (st.picker) {
        logInfo("assign-other: the collection picker is already open or loading; this request is ignored");
        return "ignored: the collection picker is already open or loading";
    }
    // No collections call (and no sheet) for an assign that could not start.
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    CliConfig config;
    if (!serviceMutationConfig(config)) {
        return notRun(entry.action, "intake is not running or has no CLI path");
    }
    auto flow = std::make_shared<PickerFlow>();
    flow->serial = ++st.pickerSerial;
    flow->entry = entry;
    flow->hostWindow = sheetHostWindow();  // now, while the pointer is where the menu was
    st.picker = flow;
    logDebug("assign-other: loading the collections for " + rootCountText(entry.roots.size()));
    const uint64_t serial = flow->serial;
    auto sharedConfig = std::make_shared<const CliConfig>(std::move(config));
    dispatch_async(st.queue, ^{
        startCollectionsOnQueue(serial, sharedConfig);
    });
    return "loading the collections";
}

// Main thread: Execute placement… for `entry` (see the top of
// IntakeActions.h). Returns what happened so far.
std::string actionsExecutePlacement(const ActionEntry &entry) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    if (st.executeFlow) {
        logInfo("execute: the execute sheet is already open or its dry run is running; this request is ignored");
        return "ignored: the execute sheet is already open or its dry run is running";
    }
    // No dry run (and no sheet) for a run that could not start.
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    CliRequest request;
    std::string refusal;
    if (!requestForEntry(entry, std::string(), request, &refusal)) return notRun(entry.action, refusal);
    request.dryRun = true;
    CliConfig config;
    if (!serviceMutationConfig(config)) {
        return notRun(entry.action, "intake is not running or has no CLI path");
    }
    const uint64_t token = st.runs->lane().acquire(laneHolderFor(request));
    if (token == 0) return notRun(entry.action, "another intake command is still running");
    auto flow = std::make_shared<ExecuteFlow>();
    flow->serial = ++st.executeSerial;
    flow->entry = entry;
    flow->hostWindow = sheetHostWindow();  // now, while the pointer is where the menu was
    flow->laneToken = token;
    st.executeFlow = flow;
    logInfo(std::string(kExecuteDryRunName) + ": starting for " + rootCountText(request.ids.size()) + ": " +
            idList(request.ids));
    // B14: until its answer (onExecuteDryRun, late or not) or its refusal
    // (LaneRuns); the 10 s report does not end it. The runner never kills
    // a dry run (ReportOnly), so an answer may never come (a hung share):
    // at the mutating calls' hard cap the entry ends failed, and an answer
    // after that is ignored like any double end.
    activityHub().begin(activityLaneKey(token), ActivityKind::ExecuteDryRun, request.ids.size(),
                        albumLabel(entry.roots.front()));  // request.ids follow entry.roots
    {
        const double capSeconds = ProcessLimits().hardCapSeconds;
        const std::string minutes = std::to_string(static_cast<long>(capSeconds / 60.0));
        ActivityResult noAnswer;
        noAnswer.succeeded = false;
        noAnswer.reason = "no answer within " + minutes + " min";
        noAnswer.detail = std::string(kExecuteDryRunName) + ": no answer after " + minutes +
                          " minutes (it may still be running); a later answer is ignored";
        activityHub().deadline(activityLaneKey(token), static_cast<int64_t>(capSeconds * 1000.0), noAnswer);
    }
    auto roots = std::make_shared<std::vector<MutationRoot>>();
    for (const ActionRoot &r : entry.roots) roots->push_back({r.id, r.rootPath, r.status, r.targetPath});
    const uint64_t serial = flow->serial;
    auto sharedConfig = std::make_shared<const CliConfig>(std::move(config));
    auto sharedRequest = std::make_shared<const CliRequest>(request);
    std::shared_ptr<const std::vector<MutationRoot>> sharedRoots = roots;
    dispatch_async(st.queue, ^{
        startExecuteDryRunOnQueue(serial, token, sharedConfig, sharedRequest, sharedRoots);
    });
    return "checking " + rootCountText(request.ids.size()) + " with a dry run";
}

// Main thread: Resume placement for `entry`. Returns what happened so far.
std::string actionsResume(const ActionEntry &entry) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (!entry.enabled || entry.roots.empty()) {
        const std::string what = !entry.enabled ? "not run: the item is disabled" : "not run: no qualifying root";
        return what;
    }
    return startDetachedRun(CliCommand::Resume, entry.roots);
}

// Main thread: Swap to library paths for `entry` on the rows of `handles`
// (see the top of IntakeActions.h). Returns what happened so far.
std::string actionsSwap(const ActionEntry &entry, metadb_handle_list_cref handles) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view) return notRun(entry.action, "no intake data yet");
    // The host frees `handles` when this returns: the rows are copied now.
    NativePathMenuBudget budget;
    size_t unchecked = 0;
    std::vector<SwapRow> rows = swapRowsFromHandles(handles, rootIdSet(entry.roots), *view, &budget, &unchecked);
    if (unchecked > 0) {
        logInfo("swap: " + std::to_string(unchecked) +
                " selected row(s) on a slow volume could not be checked and are left as they are");
    }
    if (rows.empty()) {
        return notRun(entry.action, "none of the selected rows points at an income path of these roots");
    }
    std::string why;
    const size_t count = rows.size();
    const bool started = swapStart(
        activePlaylist(), std::move(rows), view, [](const SwapResult &) {}, why);
    if (!started) return notRun(entry.action, why);
    return "swapping " + std::to_string(count) + " row(s)";
}

// Main thread: Delete local copy… for `entry`. Returns what happened so far.
std::string actionsDeleteLocal(const ActionEntry &entry) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    // The permanent guard first: placed, verified roots only
    // (requestForEntry applies it again to whatever finally runs).
    ActionEntry eligible = entry;
    eligible.roots = gcEligibleRoots(entry.roots);
    if (eligible.roots.empty()) return notRun(entry.action, "no placed root with placed.verified");
    if (st.deleteFlow) {
        logInfo("delete-local: the confirmation is already open or being prepared; this request is ignored");
        return "ignored: the delete confirmation is already open or being prepared";
    }
    // No confirmation for a call that could not start anyway.
    const std::string why = actionsState().runs->whyNotStartable();
    if (!why.empty()) return notRun(entry.action, why);
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (view && view->isInert()) return notRun(entry.action, "intake is inert: " + view->inertReason());
    if (!serviceActionInfo().confirmGc) {
        const std::string what = actionsState().runs->run(eligible, std::string());
        return "no confirmation (confirm_gc 0); gc: " + what;
    }
    std::vector<IntakeRecord> records;
    for (const ActionRoot &r : eligible.roots) {
        if (const IntakeRecord *record = view ? view->snapshot().recordForId(r.id) : nullptr) {
            records.push_back(*record);
        }
    }
    auto flow = std::make_shared<DeleteFlow>();
    flow->serial = ++st.deleteSerial;
    flow->entry = eligible;
    flow->hostWindow = sheetHostWindow();  // now, while the pointer is where the menu was
    flow->playlist = playlistRefFor(activePlaylist());
    st.deleteFlow = flow;
    const uint64_t serial = flow->serial;
    // CLI 0.5.0: gc's own list, next to the reads.
    if (cliListsGcPaths(serviceActionInfo().cli)) startGcDryRun(flow);
    const bool dryRun = flow->dryRun != 0;
    // B14: the census entry, until the sheet opens or the 10 s below.
    activityHub().begin(activityCensusKey(serial), dryRun ? ActivityKind::DeleteCheck : ActivityKind::DeleteCensus,
                        eligible.roots.size(), albumLabel(eligible.roots.front()));
    swapReadPlacedFiles(std::move(records), [serial](std::vector<PlacedFilesReply> replies) {
        onDeleteFilesRead(serial, replies);
    });
    // A share that stops answering must not hold the flow (and every later
    // click) forever: after 10 s the flow ends, and the late reply finds no
    // flow with its serial. A dry run still on its way only leaves the
    // sheet on the albums' records.
    std::weak_ptr<DeleteFlow> weakFlow = flow;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(kDeleteReadSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       std::shared_ptr<DeleteFlow> late = weakFlow.lock();
                       ActionsState &now = actionsState();
                       if (!late || now.runs->stopped() || now.deleteFlow != late || late->sheetOpened) return;
                       releaseGcDryRun(late->dryRun);
                       if (late->filesRead) {
                           late->list.list = GcList::Late;
                           openDeleteSheet(late);
                           return;
                       }
                       const std::string why =
                           "the sidecars could not be read within 10 s (the share is not answering)";
                       notRun(IntakeAction::DeleteLocal, why + "; no confirmation, nothing deleted");
                       ActivityResult timedOut;
                       timedOut.succeeded = false;
                       timedOut.reason = "no answer within 10 s";
                       timedOut.detail = why;
                       activityHub().end(activityCensusKey(serial), timedOut);
                       endDeleteFlow(late);
                   });
    return "reading the file lists of " + rootCountText(eligible.roots.size()) + (dryRun ? ", with a gc dry run" : "");
}

// Main thread: runs `entry` as a click on its menu item does. Returns what
// happened, for a log line.
std::string actionsDispatch(const ActionEntry &entry) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return "not run: intake is not running";
    if (entry.action == IntakeAction::Refresh) {
        logInfo("refresh requested");
        // Tooltips from E_CLI_TIMEOUT (a 10 s report, a call killed at the
        // hard cap) say nothing about their roots: cleared first, so this
        // reload drops them from the rows. Per-root CLI errors stay until
        // the status changes. Only here: the preferences' Reload now keeps
        // them.
        const size_t cleared = actionsErrorStore().clearTimeouts();
        if (cleared > 0) {
            logInfo("refresh: cleared " + std::to_string(cleared) +
                    (cleared == 1 ? " timeout tooltip" : " timeout tooltips"));
        }
        serviceReload(true);
        return "refresh requested";
    }
    // The tag review items open the window (IntakeTagFlow); Find intake
    // record has a folder, no root.
    if (entry.action == IntakeAction::ReviewTags || entry.action == IntakeAction::EditLibraryTags ||
        entry.action == IntakeAction::FindIntakeRecord) {
        return tagFlowOpen(entry);
    }
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    if (entry.action == IntakeAction::Reject) {
        if (serviceActionInfo().confirmReject) {
            // No confirmation for a call that could not start anyway.
            const std::string why = actionsState().runs->whyNotStartable();
            if (!why.empty()) return notRun(entry.action, why);
            confirmReject(entry);
            return "asking for confirmation";
        }
        // confirm_reject 0: no dialog, no reason.
        return actionsState().runs->run(entry, std::string());
    }
    if (entry.action == IntakeAction::AssignOther) return actionsAssignOther(entry);
    if (entry.action == IntakeAction::Execute) return actionsExecutePlacement(entry);
    if (entry.action == IntakeAction::Resume) return actionsResume(entry);
    if (entry.action == IntakeAction::DeleteLocal) return actionsDeleteLocal(entry);
    if (entry.action == IntakeAction::Swap) return "not run: Swap needs the selected rows (actionsSwap)";
    // Propose, Approve, Assign to X (its collection is in the entry).
    return actionsState().runs->run(entry, std::string());
}

} // anonymous namespace

void actionsStartRunScan() {
    ActionsState &st = actionsState();
    if (st.runs->stopped() || st.runScanStarted) return;
    st.runScanStarted = true;
    const std::string dir = st.outputDirectory;
    tagFlowInit(dir);
    setupFlowInit(dir);
    if (dir.empty()) {
        st.runs->runScanDone();
        return;
    }
    dispatch_async(st.queue, ^{
        auto result = std::make_shared<RunScanResult>();
        result->scan = scanLeftoverRuns(dir, processIsLive);
        for (const LeftoverRun &run : result->scan.finish) {
            result->finished.push_back(parseDetachedOutput(run.output, run.outputError));
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            onRunScan(result);
        });
    });
}

uint64_t actionsAcquireTagWriteLane() {
    return actionsState().runs->acquireTagWriteLane();
}

void actionsReleaseLane(uint64_t token) {
    actionsState().runs->releaseLane(token);
}

std::string actionsWhyNotStartable() {
    return actionsState().runs->whyNotStartable();
}

uint64_t actionsAcquireSetupLane(LaneHolder holder, std::string &why) {
    return actionsState().runs->acquireSetupLane(holder, why);
}

std::string actionsWhyNoBootstrap() {
    return actionsState().runs->whyNoBootstrap();
}

void actionsSetSetupHold(bool on) {
    actionsState().runs->setSetupHold(on);
}

const std::string &actionsOutputDirectory() {
    return actionsState().outputDirectory;
}

ProcessRunner &actionsRunner() {
    return actionsState().runner;
}

void actionsSetRootTooltip(const std::string &id, const std::string &text, IntakeStatus baseline) {
    actionsState().runs->setRootTooltip(id, text, baseline, false);
}

void actionsAfterRunScan(std::function<void()> fn) {
    actionsState().runs->afterRunScan(std::move(fn));
}

RootErrorStore &actionsErrorStore() {
    static RootErrorStore *store = new RootErrorStore(RootErrorStore::Clock::now);  // leaked: read by the loader queue
    return *store;
}

bool actionsLaneBusy() {
    return actionsState().runs->lane().busy();
}

bool actionsLaneFree() {
    return actionsState().runs->laneFree();
}

AutoScanStart actionsStartAutoScan(const AutoScanJob &job, AutoScanDone done) {
    return actionsState().runs->startAutoScan(job, std::move(done));
}

// The menu's table for `sel` (main thread): each row by its income path,
// else (B9) through the library index; `rootCount` gets the number of roots.
static ActionTable menuTableFor(metadb_handle_list_cref sel, size_t &rootCount) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    std::vector<const IntakeRecord *> rows;
    std::vector<const IntakeRecord *> libraryRows;
    // Find intake record for this folder…: the rows' paths while none maps
    // to a root (cleared, and not collected further, at the first that
    // does, or that could not be mapped).
    const ServiceActionInfo info = serviceActionInfo();
    bool folderRows = cliHasTagCommands(info.cli);
    std::vector<std::string> unmatched;
    // Main thread: at most 3 slow mac-volume conversions per volume in this
    // menu (IntakeSlowVolumeGuard.h, NativePathMenuBudget).
    NativePathMenuBudget budget;
    if (view && !view->rendersNothing()) {
        const t_size count = sel.get_count();
        rows.reserve(count);
        pfc::string8 native;
        ViewScratch scratch;
        for (t_size i = 0; i < count; i++) {
            @autoreleasepool {
                const metadb_handle_ptr handle = sel[i];
                const char *path =
                    handle.is_valid() ? intakeNativePath(handle->get_path(), native, &budget) : nullptr;
                const IntakeRecord *record = path != nullptr ? view->recordFor(path, scratch) : nullptr;
                rows.push_back(record);
                // A row already swapped to its library copy: Delete only.
                const IntakeRecord *library =
                    record == nullptr && path != nullptr ? view->libraryRecordFor(path, scratch) : nullptr;
                if (record == nullptr && path != nullptr) libraryRows.push_back(library);
                if (folderRows) {
                    if (path == nullptr || record != nullptr || library != nullptr) {
                        folderRows = false;
                        unmatched.clear();
                    } else {
                        unmatched.emplace_back(path);
                    }
                }
            }
        }
    }
    if (budget.spent()) {
        logInfo("menu: " + std::to_string(kSlowCallsToMark) + " mac-volume path conversions took over " +
                std::to_string(kSlowNativePathMicros / 1000) + " ms on one volume; " + std::to_string(budget.skipped()) +
                " row(s) on that volume were left out");
    }
    const std::vector<const IntakeRecord *> roots = selectionRoots(rows);
    const std::vector<const IntakeRecord *> libraryRoots = libraryOnlyRoots(roots, libraryRows);
    ActionContext context = actionsState().runs->context(view.get());
    // Rows left out may be other roots: no one-root quick assign.
    context.selectionIncomplete = budget.skipped() > 0;
    rootCount = roots.size() + libraryRoots.size();
    std::string recordFolder;
    if (folderRows && rootCount == 0 && !unmatched.empty() && view && !context.inert) {
        const std::string folder = tagAlbumFolder(unmatched);
        if (!folder.empty() && findRecordOffered(folder, info.incomeFolders, &view->aliases())) {
            recordFolder = folder;
        }
    }
    return buildActionTable(roots, context, menuActions(), libraryRoots, recordFolder);
}

void actionsBuildMenu(metadb_handle_list_cref sel, pfc::list_t<jl_context_action> &out) {
    out.remove_all();
    ActionsState &st = actionsState();
    st.menuTable = ActionTable();
    if (st.runs->stopped()) return;

    size_t rootCount = 0;
    st.menuTable = menuTableFor(sel, rootCount);
    st.menuSerial = nextMenuSerial(st.menuSerial);
    for (size_t i = 0; i < st.menuTable.entries.size(); i++) {
        const ActionEntry &e = st.menuTable.entries[i];
        jl_context_action action;
        action.title.set_string(e.title.data(), e.title.size());
        action.action_id = encodeActionId(st.menuSerial, i);
        action.enabled = e.enabled;
        out.add_item(action);
    }
    if (isLogEnabled(LogLevel::Debug)) {
        logDebug("menu: " + std::to_string(st.menuTable.entries.size()) + " item(s) for " +
                 rootCountText(rootCount) + " in " + std::to_string(sel.get_count()) + " row(s)");
    }
}

void actionsExecute(uint32_t actionId, metadb_handle_list_cref sel) {
    ActionsState &st = actionsState();
    if (st.runs->stopped()) return;
    uint32_t serial = 0;
    size_t index = 0;
    if (!decodeActionId(actionId, serial, index) || serial != st.menuSerial || index >= st.menuTable.entries.size()) {
        logInfo("context action " + std::to_string(actionId) + " ignored: not from the latest intake menu");
        return;
    }
    // A copy: the table may be replaced while a confirmation is open.
    const ActionEntry entry = st.menuTable.entries[index];
    // Swap is the one action that works on rows: they are copied now (the
    // host frees `sel` when this returns).
    const std::string what = entry.action == IntakeAction::Swap ? actionsSwap(entry, sel) : actionsDispatch(entry);
    logDebug("menu: " + entry.title + ": " + what);
}

void actionsShutdown() {
    ActionsState &st = actionsState();
    st.runs->stop();
    // The tag window closes without asking and its reads are killed; a tag
    // write goes on (its run file stays for the next session).
    tagFlowShutdown();
    // The setup sheet ends; version, doctor and a build are SIGTERMed, a
    // real init goes on without its settings steps; the hold goes.
    setupFlowShutdown();
    // B14: the status bar empties at once (one change notification); no
    // hook adds to it afterwards.
    activityHub().clear();
    st.menuTable = ActionTable();
    // A running `collections` is killed; one not yet spawned never starts.
    st.pickerRunner.closeReadLane();
    // A swap's result is dropped (the playlist stays as it is).
    swapShutdown();
    st.deleteFlow.reset();
    // B12: the chunked propose is dropped. A chunk running goes on (a quit
    // never stops a mutating call; its finish only releases the lane); the
    // roots not handed out yet are not proposed in this session.
    st.runs->dropChain();
    // Follow-ups not finished are dropped: those waiting for their reload,
    // queued, or swapping (nothing is deleted). Their run files are gone,
    // so the next start cannot do them: one Info line per run (the log
    // backend goes only after this, IntakeService on_quit). A chain whose
    // gc is already on its way is left out: a quit never stops gc, and it
    // finishes on its own.
    for (const std::shared_ptr<FollowUpJob> &job : st.followUpsUnfinished) {
        if (job == st.followUpActive && st.followUpGcToken != 0) continue;
        logInfo(followUpQuitLine(job->stem, job->choice));
    }
    st.followUpsUnfinished.clear();
    st.followUps.clear();
    // Detached runs keep running and keep their files (the next session
    // adopts or finishes them); only the watching stops.
    for (auto &watch : st.exitWatches) watch.second->cancel();
    st.exitWatches.clear();
}

} // namespace intake
