//
//  IntakeActions.mm
//  foo_jl_intake
//
//  See IntakeActions.h; the lane's calls and the auto-scan are IntakeLaneRuns,
//  Reject… and Assign to other collection… IntakeAskingActions.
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
#include "Services.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/IntakeTagFlow.h"

#include "intake/IntakeActionTable.h"
#include "intake/IntakeActivity.h"
#include "../Core/IntakeCliMac.h"
#include "intake/IntakeAfterExecute.h"
#include "intake/IntakeAskingActions.h"
#include "intake/IntakeDeleteActions.h"
#include "intake/IntakeDeleteForm.h"
#include "intake/IntakeErrorMap.h"
#include "intake/IntakeExecuteActions.h"
#include "intake/IntakeExecuteForm.h"
#include "intake/IntakeIncomeSwap.h"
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

static NSString *JLIntakeNSString(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

static std::string JLIntakeText(NSTextField *field) {
    const char *bytes = field.stringValue.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

// The controls of a CollectionPicker. ObjC classes share one namespace in the
// process, hence the component prefix.
@interface JLIntakeCollectionPicker : NSObject <NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, weak) NSTextField *field;
@property(nonatomic, weak) NSTableView *table;
@property(nonatomic, weak) NSButton *okButton;
@property(nonatomic, weak) NSButton *cancelButton;
- (instancetype)initWithPicker:(std::shared_ptr<intake::CollectionPicker>)picker;
- (void)showRows;
- (void)rowDoubleClicked:(id)sender;
@end

@implementation JLIntakeCollectionPicker {
    std::shared_ptr<intake::CollectionPicker> _picker;
    BOOL _selecting;  // the highlight is being moved from code, not by a click
}

- (instancetype)initWithPicker:(std::shared_ptr<intake::CollectionPicker>)picker {
    if ((self = [super init])) _picker = std::move(picker);
    return self;
}

- (void)showHighlight {
    const NSInteger row = static_cast<NSInteger>(_picker->highlighted());
    _selecting = YES;
    if (row >= 0) {
        [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:static_cast<NSUInteger>(row)]
                byExtendingSelection:NO];
        [self.table scrollRowToVisible:row];
    } else {
        [self.table deselectAll:nil];
    }
    _selecting = NO;
    self.okButton.enabled = _picker->canAssign();
}

// The highlighted name in the field, selected, so typing replaces it.
- (void)showChosen {
    [self showHighlight];
    if (_picker->highlighted() < 0) return;
    self.field.stringValue = JLIntakeNSString(_picker->text());
    if (NSText *editor = [self.field currentEditor]) {
        editor.selectedRange = NSMakeRange(0, self.field.stringValue.length);
    }
}

- (void)showRows {
    _selecting = YES;
    [self.table reloadData];
    _selecting = NO;
    [self showHighlight];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    _picker->type(JLIntakeText(self.field));
    [self showRows];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(moveDown:) || command == @selector(moveUp:)) {
        if (_picker->move(command == @selector(moveDown:) ? 1 : -1)) [self showChosen];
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

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return static_cast<NSInteger>(_picker->rows().size());
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
    return row >= 0 && static_cast<size_t>(row) < _picker->rows().size() &&
           _picker->rows()[static_cast<size_t>(row)].header;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    return _picker->isName(row);
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || static_cast<size_t>(row) >= _picker->rows().size()) return nil;
    const intake::PickerRow &r = _picker->rows()[static_cast<size_t>(row)];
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

// Only a click reaches this: the table never has the focus.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_selecting) return;
    _picker->click(self.table.selectedRow);
    [self showChosen];
}

- (void)rowDoubleClicked:(id)sender {
    if (!_picker->doubleClick(self.table.clickedRow)) return;
    [self showChosen];
    [self.okButton performClick:nil];
}

@end

// The controls of a RejectForm.
@interface JLIntakeRejectReason : NSObject
@property(nonatomic, weak) NSPopUpButton *popup;
@property(nonatomic, weak) NSTextField *field;
- (instancetype)initWithForm:(std::shared_ptr<intake::RejectForm>)form;
- (void)show;
- (void)choiceChanged:(id)sender;
@end

@implementation JLIntakeRejectReason {
    std::shared_ptr<intake::RejectForm> _form;
}

- (instancetype)initWithForm:(std::shared_ptr<intake::RejectForm>)form {
    if ((self = [super init])) _form = std::move(form);
    return self;
}

- (void)show {
    self.field.enabled = _form->freeText();
    self.field.stringValue = JLIntakeNSString(_form->text());
}

- (void)choiceChanged:(id)sender {
    _form->type(JLIntakeText(self.field));
    _form->choose(static_cast<size_t>(self.popup.indexOfSelectedItem));  // -1, none, is "Other..." too
    [self show];
    if (_form->freeText() && self.field.window != nil) [self.field.window makeFirstResponder:self.field];
}

@end

// The checkboxes of an ExecuteForm.
@interface JLIntakeExecuteFollowUps : NSObject
@property(nonatomic, strong, readonly) NSView *view;
- (instancetype)initWithForm:(std::shared_ptr<intake::ExecuteForm>)form;
@end

@implementation JLIntakeExecuteFollowUps {
    std::shared_ptr<intake::ExecuteForm> _form;
    NSButton *_swapBox;
    NSButton *_deleteBox;
}

- (instancetype)initWithForm:(std::shared_ptr<intake::ExecuteForm>)form {
    if ((self = [super init])) {
        _form = std::move(form);
        _swapBox = [NSButton checkboxWithTitle:@(intake::kExecuteSwapBox) target:self action:@selector(swapChanged:)];
        _deleteBox = [NSButton checkboxWithTitle:@(intake::kExecuteDeleteBox) target:self action:@selector(deleteChanged:)];
        [_swapBox sizeToFit];
        [_deleteBox sizeToFit];
        const CGFloat indent = intake::ExecuteFormLayout::kIndent, gap = intake::ExecuteFormLayout::kGap;
        const CGFloat swapHeight = NSHeight(_swapBox.frame), deleteHeight = NSHeight(_deleteBox.frame);
        const CGFloat width = MAX(NSWidth(_swapBox.frame), indent + NSWidth(_deleteBox.frame));
        _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, swapHeight + gap + deleteHeight)];
        [_swapBox setFrameOrigin:NSMakePoint(0, deleteHeight + gap)];
        [_deleteBox setFrameOrigin:NSMakePoint(indent, 0)];
        [_view addSubview:_swapBox];
        [_view addSubview:_deleteBox];
        [self show];
    }
    return self;
}

- (void)show {
    const intake::FollowUpCheckboxes boxes = _form->boxes();
    _swapBox.state = boxes.swapOn ? NSControlStateValueOn : NSControlStateValueOff;
    _deleteBox.enabled = boxes.deleteEnabled;
    _deleteBox.state = boxes.deleteOn ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)swapChanged:(id)sender {
    _form->tickSwap(_swapBox.state == NSControlStateValueOn);
    [self show];
}

- (void)deleteChanged:(id)sender {
    _form->tickDelete(_deleteBox.state == NSControlStateValueOn);
}

@end

namespace intake JL_HIDDEN {

namespace {

NSString *NSStr(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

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
        asking = std::make_unique<AskingActions>(*runs, askingHost());
        execute = std::make_unique<ExecuteActions>(*runs, executeHost());
        incomeSwap = std::make_unique<IncomeSwap>(*runs, incomeSwapHost());
        afterExecute = std::make_unique<AfterExecute>(*runs, *incomeSwap);
        remove = std::make_unique<DeleteActions>(*runs, *incomeSwap, deleteHost());
    }

    LaneRunsHost laneRunsHost();
    AskingHost askingHost();
    ExecuteHost executeHost();
    DeleteHost deleteHost();

    // main. The lane, every call on it but execute's, and auto-scan.
    std::unique_ptr<LaneRuns> runs;
    uint32_t menuSerial = 0;
    ActionTable menuTable;
    std::unique_ptr<AskingActions> asking;  // Reject… and Assign to other collection…
    std::unique_ptr<ExecuteActions> execute;  // Execute placement…, Resume and the detached runs
    std::unique_ptr<IncomeSwap> incomeSwap;
    std::unique_ptr<AfterExecute> afterExecute;  // what an execute run's sheet chose to follow it
    std::unique_ptr<DeleteActions> remove;       // Delete local copy…
    bool runScanStarted = false;  // actionsStartRunScan
    // Set once above, then read on the queue.
    dispatch_queue_t queue = nil;
    std::string outputDirectory;
    // Mutating calls and detached runs. Never cancelled: destroying or
    // keeping it never signals a process (IntakeProcess), so calls outlive
    // on_quit.
    ProcessRunner runner;
    // The picker's read-only `collections` calls: killed at the 10 s budget
    // (KillAtBudget) and on quit.
    ProcessRunner pickerRunner;
};

ActionsState &actionsState() {
    static ActionsState *state = new ActionsState();
    return *state;
}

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
    host.liveRunIds = [this] { return execute->liveRunIds(); };
    host.followUps = [this] { return afterExecute->pending(); };
    host.asking = [this] { return remove->asking() || execute->asking() || asking->asking(); };
    host.ended = [this](std::uint64_t token) { afterExecute->callEnded(token); };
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

// Reject…: the sheet, else, without a window for one, an alert.
void askReject(std::shared_ptr<RejectForm> form, Answered answered) {
    using Layout = RejectFormLayout;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = NSStr(form->title());
    alert.informativeText = NSStr(form->message());
    [alert addButtonWithTitle:@(kRejectButton)];  // Return
    [alert addButtonWithTitle:@"Cancel"];         // Escape

    const CGFloat popupY = Layout::kFieldHeight + Layout::kGap;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, Layout::kWidth, popupY + Layout::kPopupHeight)];
    // A pop-up's frame is 3 wider on each side than what it draws.
    NSPopUpButton *popup =
        [[NSPopUpButton alloc] initWithFrame:NSMakeRect(-3, popupY, Layout::kWidth + 6, Layout::kPopupHeight)
                                   pullsDown:NO];
    for (const std::string &title : rejectReasonChoices()) [popup addItemWithTitle:NSStr(title)];
    popup.accessibilityLabel = @(kRejectPopupName);
    [popup selectItemAtIndex:static_cast<NSInteger>(form->choice())];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, Layout::kWidth, Layout::kFieldHeight)];
    field.placeholderString = @(kRejectPlaceholder);
    field.accessibilityLabel = @(kRejectFieldName);
    field.usesSingleLineMode = YES;
    [box addSubview:popup];
    [box addSubview:field];
    JLIntakeRejectReason *reason = [[JLIntakeRejectReason alloc] initWithForm:form];
    reason.popup = popup;
    reason.field = field;
    popup.target = reason;
    popup.action = @selector(choiceChanged:);
    [reason show];
    alert.accessoryView = box;
    [alert layout];
    alert.window.initialFirstResponder = form->freeText() ? (NSView *)field : (NSView *)popup;

    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        form->type(JLIntakeText(reason.field));
        answered(response == NSAlertFirstButtonReturn);
    };
    if (NSWindow *host = sheetHostWindow()) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
    } else {
        finish([alert runModal]);
    }
}

// The alert as a sheet on `host`; if that can't take one any more, on the main
// or key window of now, else app-modal.
void showAlert(NSAlert *alert, NSWindow *host, void (^finish)(NSModalResponse)) {
    if (!usableSheetHost(host)) host = activeSheetHost();
    if (host != nil) {
        [alert beginSheetModalForWindow:host completionHandler:finish];
        return;
    }
    // Not from here: this is a main-queue block, and libdispatch doesn't drain
    // the main queue from a run loop nested in one, so all that waits for the
    // main thread would wait until the alert closes. From a run-loop callout
    // it is drained as usual.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        if (actionsState().runs->stopped()) return;  // quit meanwhile: no alert
        finish([alert runModal]);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

// Assign to other collection…: the sheet on `host`, the window chosen at the
// click; if it can't take one any more, on the main or key window of now, else
// an alert.
void askCollection(NSWindow *host, std::shared_ptr<CollectionPicker> picker, Answered answered) {
    using Layout = PickerLayout;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = NSStr(picker->title());
    alert.informativeText = NSStr(picker->message());
    NSButton *ok = [alert addButtonWithTitle:@(kPickerAssign)];
    NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)

    const CGFloat fieldY = Layout::kListHeight + Layout::kGap;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, Layout::kWidth, fieldY + Layout::kFieldHeight)];
    NSTextField *field =
        [[NSTextField alloc] initWithFrame:NSMakeRect(0, fieldY, Layout::kWidth, Layout::kFieldHeight)];
    field.placeholderString = @(kPickerSearch);
    field.accessibilityLabel = @(kPickerSearch);
    field.usesSingleLineMode = YES;
    field.cell.wraps = NO;
    field.cell.scrollable = YES;
    NSScrollView *scroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, Layout::kWidth, Layout::kListHeight)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.contentView.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.width = Layout::kWidth - 4;
    [table addTableColumn:column];
    table.headerView = nil;
    table.style = NSTableViewStylePlain;
    table.rowHeight = Layout::kRowHeight;
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    table.refusesFirstResponder = YES;  // keys stay in the field
    table.allowsEmptySelection = YES;
    table.accessibilityLabel = @(kPickerList);
    scroll.documentView = table;
    [box addSubview:field];
    [box addSubview:scroll];

    JLIntakeCollectionPicker *helper = [[JLIntakeCollectionPicker alloc] initWithPicker:picker];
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
    [helper showRows];

    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        // Released on a later turn, never inside the alert's own handler.
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)alert;
            (void)helper;
        });
        answered(response == NSAlertFirstButtonReturn);
    };
    showAlert(alert, host, finish);
}

AskingHost ActionsState::askingHost() {
    AskingHost host;
    host.executor = intakeExecutor();
    host.lane = laneOn(queue);
    host.processes = {std::shared_ptr<ProcessService>(), &pickerRunner};  // leaked with this
    host.cli = cliHostOnMac();
    host.confirmReject = [] { return serviceActionInfo().confirmReject; };
    host.config = serviceMutationConfig;
    host.recentCollections = [] { return config::getString(config::kRecentCollections, ""); };
    host.setRecentCollections = [](const std::string &names) { config::setString(config::kRecentCollections, names); };
    host.askReject = askReject;
    host.collectionQuestion = [] {
        __weak NSWindow *window = sheetHostWindow();
        return [window](std::shared_ptr<CollectionPicker> picker, Answered answered) {
            askCollection(window, std::move(picker), std::move(answered));
        };
    };
    return host;
}

// Execute placement…: the sheet on `host`, the window chosen at the click; if
// it can't take one any more, on the main or key window of now, else an alert.
void askExecute(NSWindow *host, std::shared_ptr<ExecuteForm> form, Answered answered) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = NSStr(form->title());
    alert.informativeText = NSStr(form->message());
    [alert addButtonWithTitle:@(kExecuteButton)];
    [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)
    JLIntakeExecuteFollowUps *followUps = [[JLIntakeExecuteFollowUps alloc] initWithForm:form];
    alert.accessoryView = followUps.view;

    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        // Released on a later turn, never inside the alert's own handler.
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)alert;
            (void)followUps;
        });
        answered(response == NSAlertFirstButtonReturn);
    };
    showAlert(alert, host, finish);
}

ExecuteHost ActionsState::executeHost() {
    ExecuteHost host;
    host.clock = intakeClock();
    host.calendar = jl::makeCalendar();
    host.runFiles = &posixRunFileAccess();
    host.live = processIsLive;
    host.writer = findOutputWriter;
    host.watchExit = watchExitOnMac();
    host.swapAfter = [] { return config::getInt(config::kExecuteSwapAfter, kExecuteSwapAfterDefault); };
    host.setSwapAfter = [](std::int64_t on) { config::setInt(config::kExecuteSwapAfter, on); };
    host.question = []() -> AskExecute {
        __weak NSWindow *window = sheetHostWindow();
        return [window](std::shared_ptr<ExecuteForm> form, Answered answered) {
            askExecute(window, std::move(form), std::move(answered));
        };
    };
    host.afterRun = [this](const std::string &stem, const std::vector<std::string> &ids, const RunFollowUps &choice,
                           bool earlierSession) { return afterExecute->after(stem, ids, choice, earlierSession); };
    host.adoptTagWrite = tagFlowAdopt;
    host.finishTagWrite = tagFlowFinishLeftover;
    return host;
}

// Delete local copy…: as askExecute. Its text may change while it is open.
void askDelete(NSWindow *host, std::shared_ptr<DeleteForm> form, std::function<void(DeleteAnswer)> answered) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = NSStr(form->title());
    alert.informativeText = NSStr(form->message());
    [alert addButtonWithTitle:@(kDeleteButton)].hasDestructiveAction = YES;
    [alert addButtonWithTitle:@"Cancel"];  // Escape (NSAlert's Cancel rule)
    if (form->offersSwap()) [alert addButtonWithTitle:@(kSwapThenDeleteButton)];
    DeleteForm *shown = form.get();
    form->onChange([alert, shown] {
        alert.informativeText = NSStr(shown->message());
        [alert layout];
    });

    void (^finish)(NSModalResponse) = ^(NSModalResponse response) {
        form->onChange(nullptr);
        // Released on a later turn, never inside the alert's own handler.
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)alert;
        });
        answered(response == NSAlertFirstButtonReturn   ? DeleteAnswer::Delete
                 : response == NSAlertThirdButtonReturn ? DeleteAnswer::SwapThenDelete
                                                        : DeleteAnswer::Cancel);
    };
    showAlert(alert, host, finish);
}

DeleteHost ActionsState::deleteHost() {
    DeleteHost host;
    host.readSidecars = swapReadPlacedFiles;
    host.question = []() -> AskDelete {
        __weak NSWindow *window = sheetHostWindow();
        return [window](std::shared_ptr<DeleteForm> form, std::function<void(DeleteAnswer)> answered) {
            askDelete(window, std::move(form), std::move(answered));
        };
    };
    return host;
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
    if (entry.action == IntakeAction::Reject) return st.asking->reject(entry);
    if (entry.action == IntakeAction::AssignOther) return st.asking->assignToOther(entry);
    if (entry.action == IntakeAction::Execute) return st.execute->place(entry);
    if (entry.action == IntakeAction::Resume) return st.execute->resume(entry);
    if (entry.action == IntakeAction::DeleteLocal) return st.remove->remove(entry);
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
    st.execute->scanLeftovers();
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
    st.asking->stop();
    // A swap's result is dropped (the playlist stays as it is).
    swapShutdown();
    st.remove->stop();
    // B12: the chunked propose is dropped. A chunk running goes on (a quit
    // never stops a mutating call; its finish only releases the lane); the
    // roots not handed out yet are not proposed in this session.
    st.runs->dropChain();
    // The log backend goes only after this (IntakeService on_quit).
    st.afterExecute->stop();
    // Detached runs keep running and keep their files (the next session
    // adopts or finishes them); only the watching stops.
    st.execute->stop();
}

} // namespace intake
