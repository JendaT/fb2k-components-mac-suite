//
//  IntakeActions.mm
//  foo_jl_intake
//
//  The questions of the actions as alerts, and what core's action flow
//  (fb2k/IntakeActionFlow) needs from the Mac.
//

#import "../fb2k_sdk.h"

#import <AppKit/AppKit.h>

#include "IntakeActions.h"

#include "../Core/IntakeCliMac.h"
#include "../Core/IntakeRunFiles.h"
#include "../Core/IntakeRunProcesses.h"
#include "IntakeAutoScanHost.h"
#include "IntakeSetupFlow.h"
#include "Services.h"
#include "intake/fb2k/IntakeActionFlow.h"

#include "intake/IntakeAskingActions.h"
#include "intake/IntakeDeleteForm.h"
#include "intake/IntakeExecuteForm.h"
#include "intake/IntakeRejectReason.h"

#include <memory>
#include <string>
#include <utility>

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
        if (actionMenu().runs().stopped()) return;  // quit meanwhile: no alert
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

// The runners of calls. Leaked on purpose: calls outlive on_quit.
std::shared_ptr<ProcessService> readRunner() {
    static auto *runner = new ProcessRunner();
    return {std::shared_ptr<ProcessService>(), runner};
}

dispatch_queue_t callQueue() {
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
        DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
    attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INITIATED, 0);
    return dispatch_queue_create("com.foobar2000.intake.mutation", attr);
}

// A question on the window chosen now, at the click.
template <class Form, class Answer>
auto onWindowOfNow(void (*ask)(NSWindow *, std::shared_ptr<Form>, std::function<void(Answer)>)) {
    return [ask] {
        __weak NSWindow *window = sheetHostWindow();
        return [ask, window](std::shared_ptr<Form> form, std::function<void(Answer)> answered) {
            ask(window, std::move(form), std::move(answered));
        };
    };
}

} // anonymous namespace

ProcessRunner &actionsRunner() {
    static auto *runner = new ProcessRunner();
    return *runner;
}

void actionsStartRunScan() {
    actionMenu().start();
}

void actionsShutdown() {
    actionMenu().shutdown();
}

RootErrorStore &actionsErrorStore() {
    return actionErrors();
}

uint64_t actionsAcquireTagWriteLane() {
    return actionMenu().runs().acquireTagWriteLane();
}

void actionsReleaseLane(uint64_t token) {
    actionMenu().runs().releaseLane(token);
}

std::string actionsWhyNotStartable() {
    return actionMenu().runs().whyNotStartable();
}

uint64_t actionsAcquireSetupLane(LaneHolder holder, std::string &why) {
    return actionMenu().runs().acquireSetupLane(holder, why);
}

std::string actionsWhyNoBootstrap() {
    return actionMenu().runs().whyNoBootstrap();
}

void actionsSetSetupHold(bool on) {
    actionMenu().runs().setSetupHold(on);
}

const std::string &actionsOutputDirectory() {
    return actionMenu().runs().host().outputDirectory;
}

void actionsSetRootTooltip(const std::string &id, const std::string &text, IntakeStatus baseline) {
    actionMenu().runs().setRootTooltip(id, text, baseline, false);
}

void actionsAfterRunScan(std::function<void()> fn) {
    actionMenu().runs().afterRunScan(std::move(fn));
}

bool actionsLaneBusy() {
    return actionMenu().runs().lane().busy();
}

bool actionsLaneFree() {
    return actionMenu().runs().laneFree();
}

AutoScanStart actionsStartAutoScan(const AutoScanJob &job, AutoScanDone done) {
    return actionMenu().runs().startAutoScan(job, std::move(done));
}

} // namespace intake

JL_COMPONENT_BEGIN(intake)

ActionFlowHost actionFlowHost() {
    using namespace ::intake;
    ActionFlowHost host;
    host.calls = {std::shared_ptr<ProcessService>(), &actionsRunner()};
    host.reads = readRunner();
    host.lane = laneOn(callQueue());
    host.cli = cliHostOnMac();
    host.outputDirectory = defaultCliOutputDirectory();
    host.calendar = jl::makeCalendar();
    host.runFiles = &posixRunFileAccess();
    host.live = processIsLive;
    host.writer = findOutputWriter;
    host.watchExit = watchExitOnMac();
    host.askReject = askReject;
    host.collectionQuestion = onWindowOfNow(askCollection);
    host.executeQuestion = onWindowOfNow(askExecute);
    host.deleteQuestion = onWindowOfNow(askDelete);
    host.autoScan = []() -> AutoScanDriver & { return autoScanDriver(); };
    host.startSetup = setupFlowInit;
    host.stopSetup = setupFlowShutdown;
    return host;
}

JL_COMPONENT_END
