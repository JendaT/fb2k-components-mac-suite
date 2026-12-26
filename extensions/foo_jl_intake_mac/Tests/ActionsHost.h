//
//  ActionsHost.h
//  foo_jl_intake_mac
//
//  What src/Integration/IntakeActions.mm stands on, for the tests that link
//  it: the service, the views, the auto-scan, the tag, setup and swap flows
//  and foobar2000 as stand-ins over a World (core/intake/tests/ActionScenario.h),
//  the folder of run files in memory, and the alerts, which are laid out but
//  never shown. Include it once in a program, which adds ProcessRunner,
//  cliHostOnMac() and world().
//

#pragma once

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "../src/Core/IntakeCliMac.h"
#include "../src/Core/IntakeRunFiles.h"
#include "../src/Core/IntakeRunProcesses.h"
#include "../src/Integration/IntakeActions.h"
#include "../src/Integration/IntakeAutoScanHost.h"
#include "../src/Integration/IntakeService.h"
#include "../src/Integration/IntakeSetupFlow.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/IntakeTagFlow.h"
#include "intake/tests/ActionScenario.h"
#include "intake/tests/RunFilesFake.h"
#include "intake/tests/Suite.h"

// For good, like the actions' state.
actions::World &world();

namespace host {

inline std::string g_parts;  // the other flows, as they are begun and ended
inline RunFilesFake &runFiles() {
    static auto *files = new RunFilesFake;
    return *files;
}
struct Utc final : jl::LocalCalendar {
    jl::CivilTime local(jl::WallTime t) const override { return jl::utcCivil(t); }
    jl::WallTime startOfDay(jl::Date) const override { return {}; }
    std::string displayDate(jl::WallTime) const override { return {}; }
};

// The playlists' rows on income paths, and a swap that waits for the test.
inline size_t g_incomeRows = 0;
inline std::function<void()> g_swapEnds;

// --- the window ---

inline NSWindow *g_window = nil;  // foobar2000's, for sheets; nil: none

// --- the alerts ---

struct Alert {
    NSAlert *alert;
    void (^done)(NSModalResponse);  // nil: app-modal
    NSWindow *window = nil;
};
inline std::vector<Alert> g_alerts;            // open sheets
inline std::function<NSModalResponse(NSAlert *)> g_modal;  // the user before an app-modal alert
inline NSInteger g_clicked = -1;               // the row of a double-click

inline void end(NSAlert *alert, NSModalResponse response) {
    for (size_t i = 0; i < g_alerts.size(); i++) {
        if (g_alerts[i].alert != alert) continue;
        void (^done)(NSModalResponse) = g_alerts[i].done;
        g_alerts.erase(g_alerts.begin() + static_cast<std::ptrdiff_t>(i));
        done(response);
        return;
    }
}

template <typename Block>
inline void replace(Class type, SEL name, Block block) {
    method_setImplementation(class_getInstanceMethod(type, name), imp_implementationWithBlock(block));
}

} // namespace host

@interface HostWindow : NSWindow
@end
@implementation HostWindow
- (BOOL)isVisible { return YES; }
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// The target of an alert's buttons while no alert really runs.
@interface HostButtons : NSObject
@property(nonatomic, weak) NSAlert *alert;
@end
@implementation HostButtons
- (void)pressed:(NSButton *)button {
    host::end(self.alert, NSAlertFirstButtonReturn + static_cast<NSModalResponse>([self.alert.buttons indexOfObject:button]));
}
@end

namespace host {

inline void prepare() {
    [NSApplication sharedApplication];
    g_window = [[HostWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    g_window.releasedWhenClosed = NO;
    replace([NSAlert class], @selector(beginSheetModalForWindow:completionHandler:), ^(NSAlert *alert, NSWindow *window, void (^done)(NSModalResponse)) {
        HostButtons *buttons = [HostButtons new];
        buttons.alert = alert;
        objc_setAssociatedObject(alert, "buttons", buttons, OBJC_ASSOCIATION_RETAIN);
        for (NSButton *b in alert.buttons) {
            b.target = buttons;
            b.action = @selector(pressed:);
        }
        g_alerts.push_back({alert, [done copy], window});
    });
    replace([NSAlert class], @selector(runModal), ^NSModalResponse(NSAlert *alert) {
        return g_modal ? g_modal(alert) : NSAlertSecondButtonReturn;
    });
    replace([NSTableView class], @selector(clickedRow), ^NSInteger(NSTableView *) { return g_clicked; });
}

inline std::string text(NSString *s) { return s.UTF8String ?: ""; }

template <typename View>
View *find(NSView *in) {
    if ([in isKindOfClass:[View class]]) return static_cast<View *>(in);
    for (NSView *child in in.subviews) {
        if (View *found = find<View>(child)) return found;
    }
    return nil;
}
// The accessory's own field: not one inside the list.
inline NSTextField *fieldOf(NSAlert *alert) {
    for (NSView *child in alert.accessoryView.subviews) {
        if ([child isKindOfClass:[NSTextField class]]) return (NSTextField *)child;
    }
    return nil;
}

struct AlertSheet final : actions::Sheet {
    explicit AlertSheet(NSAlert *a) : alert(a), field(fieldOf(a)), popup(find<NSPopUpButton>(a.accessoryView)), table(find<NSTableView>(a.accessoryView)) {}
    NSAlert *alert;
    NSTextField *field;
    NSPopUpButton *popup;
    NSTableView *table;

    std::string shown() override {
        std::string out = "    " + text(alert.messageText) + "\n    " + text(alert.informativeText) + "\n    buttons:";
        for (NSButton *b in alert.buttons) out += " [" + text(b.title) + (b.enabled ? "]" : " -]");
        if (popup != nil) {
            out += "\n    " + text(popup.accessibilityLabel) + ":";
            for (NSMenuItem *item in popup.itemArray) out += (item == popup.selectedItem ? " *" : " ") + text(item.title) + ";";
        }
        out += "\n    " + text(field.accessibilityLabel) + " (" + text(field.placeholderString) + "): \"" + text(field.stringValue) + "\"" + (field.enabled ? "" : " -");
        if (table != nil) {
            out += "\n    " + text(table.accessibilityLabel) + ":";
            for (NSInteger row = 0; row < table.numberOfRows; row++) {
                NSTextField *label = (NSTextField *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:row];
                out += std::string("\n    ") + (row == table.selectedRow ? "> " : "  ") + ([table.delegate tableView:table isGroupRow:row] ? "# " : "") + text(label.stringValue);
            }
        }
        return out;
    }
    void type(const std::string &typed) override {
        field.stringValue = @(typed.c_str());
        if ([field.delegate respondsToSelector:@selector(controlTextDidChange:)])
            [field.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    }
    std::string focus() override {
        NSResponder *first = alert.window.firstResponder;
        const bool editing = [first isKindOfClass:[NSText class]] && (id)((NSText *)first).delegate == field;
        return editing || alert.window.initialFirstResponder == field ? "the field" : alert.window.initialFirstResponder == popup ? "the pop-up" : "elsewhere";
    }
    void choose(size_t reason) override {
        [popup selectItemAtIndex:static_cast<NSInteger>(reason)];
        [popup sendAction:popup.action to:popup.target];
    }
    void key(Key key) override {
        const SEL commands[] = {@selector(moveDown:), @selector(moveUp:), @selector(insertNewline:), @selector(cancelOperation:)};
        const BOOL taken = [(id<NSTextFieldDelegate>)field.delegate control:field textView:[NSTextView new] doCommandBySelector:commands[static_cast<int>(key)]];
        CHECK(taken, "a key of the picker");
    }
    void click(size_t row, bool twice) override {
        const auto at = static_cast<NSInteger>(row);
        if ([table.delegate tableView:table shouldSelectRow:at]) {
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        }
        if (!twice) return;
        g_clicked = at;
        [table sendAction:table.doubleAction to:table.target];
        g_clicked = -1;
    }
    void press(bool confirm) override {
        NSButton *button = alert.buttons[confirm ? 0 : 1];
        if (button.enabled) [button sendAction:button.action to:button.target];
    }
    void answer(bool confirm) override { end(alert, confirm ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn); }
};

inline metadb_handle_list rowsOf(const std::vector<int> &roots) {
    metadb_handle_list out;
    for (int n : roots) {
        metadb_handle_ptr h;
        h.handle = std::make_shared<metadb_handle>(metadb_handle{"/Income/" + std::to_string(n) + "/a.flac"});
        out.add_item(h);
    }
    return out;
}

// IntakeActions.mm, clicked as foobar2000 does.
struct Actions final : actions::Subject {
    metadb_handle_list rows;
    std::vector<uint32_t> ids;

    void startRunScan() override { ::intake::actionsStartRunScan(); }
    actions::ActionTable menu(const std::vector<int> &roots) override {
        rows = rowsOf(roots);
        pfc::list_t<jl_context_action> items;
        ::intake::actionsBuildMenu(rows, items);
        actions::ActionTable table;
        ids.clear();
        for (size_t i = 0; i < items.get_count(); i++) {
            actions::ActionEntry e;
            e.title = items[i].title.c_str();
            e.enabled = items[i].enabled;
            table.entries.push_back(e);
            ids.push_back(items[i].action_id);
        }
        return table;
    }
    void click(size_t item) override {
        if (item < ids.size()) ::intake::actionsExecute(ids[item], rows);
    }
    jl::intake::RootErrorStore &errors() override { return ::intake::actionsErrorStore(); }
    bool laneBusy() override { return ::intake::actionsLaneBusy(); }
    bool laneFree() override { return ::intake::actionsLaneFree(); }
    std::string whyNotStartable() override { return ::intake::actionsWhyNotStartable(); }
    std::string whyNoBootstrap() override { return ::intake::actionsWhyNoBootstrap(); }
    void afterRunScan(std::function<void()> fn) override { ::intake::actionsAfterRunScan(std::move(fn)); }
    jl::intake::AutoScanStart startAutoScan(const jl::intake::AutoScanJob &job, jl::intake::AutoScanDone done) override {
        return ::intake::actionsStartAutoScan(job, std::move(done));
    }
    std::uint64_t acquireTagWriteLane() override { return ::intake::actionsAcquireTagWriteLane(); }
    std::uint64_t acquireSetupLane(jl::intake::LaneHolder holder, std::string &why) override { return ::intake::actionsAcquireSetupLane(holder, why); }
    void releaseLane(std::uint64_t token) override { ::intake::actionsReleaseLane(token); }
    void setSetupHold(bool on) override { ::intake::actionsSetSetupHold(on); }
    void tooltip(int root, const std::string &said) override { ::intake::actionsSetRootTooltip(actions::id(root), said, jl::intake::IntakeStatus::Unknown); }
    std::shared_ptr<actions::Sheet> sheet() override { return g_alerts.empty() ? nullptr : std::make_shared<AlertSheet>(g_alerts.back().alert); }
    void shutdown() override { ::intake::actionsShutdown(); }
};

} // namespace host

// --- foobar2000 ---

void *core_api::get_main_window() { return (__bridge void *)host::g_window; }
playlist_manager *playlist_manager::get() {
    static playlist_manager one;
    return &one;
}
t_size playlist_manager::get_playlist_count() { return 1; }
t_size playlist_manager::get_active_playlist() { return 0; }

// --- the rest of the component ---

JL_COMPONENT_BEGIN(intake)

std::shared_ptr<Executor> intakeExecutor() { return world().executor; }
std::shared_ptr<Clock> intakeClock() { return {world().executor, &world().executor->clock()}; }
std::chrono::steady_clock::time_point steadyNow() { return {}; }

ActivityHub &activityHub() { return world().hub; }
std::shared_ptr<const IntakeView> providerCurrentView() { return world().view; }
const char *intakeNativePath(const char *path, pfc::string_base &, NativePathMenuBudget *, bool *) { return path; }

ServiceActionInfo serviceActionInfo() { return world().info; }
bool serviceMutationConfig(CliConfig &out) { return world().mutationConfig(out); }
void serviceReload(bool recheckVersion, std::function<void(const LoaderStatus &)> finished) {
    world().say(recheckVersion ? "reload, the version too" : "reload");
    world().refreshes.push_back(std::move(finished));
}
void serviceRefreshAfterCommand(std::function<void(const LoaderStatus &)> finished) { world().refresh(std::move(finished)); }

int64_t config::getInt(const char *key, int64_t defaultValue) {
    const std::string text = world().setting(key);
    return text.empty() ? defaultValue : std::stoll(text);
}
std::string config::getString(const char *key, const char *) { return world().setting(key); }
void config::setInt(const char *key, int64_t value) { world().stored[key] = std::to_string(value); }
void config::setString(const char *key, const std::string &value) { world().stored[key] = value; }

int tagFlowStuckPid() { return world().stuckTagWrite; }
void tagFlowInit(const std::string &directory) { host::g_parts += "tags begin in " + directory + ";"; }
void tagFlowShutdown() { host::g_parts += "tags end;"; }
std::string tagFlowOpen(const ActionEntry &entry) { return "tags: " + entry.title; }
void tagFlowAdopt(const LeftoverRun &run) { host::g_parts += "tags adopt " + run.stem + ";"; }
void tagFlowFinishLeftover(const LeftoverRun &run, const EnvelopeResult &) { host::g_parts += "tags finish " + run.stem + ";"; }

AutoScanDriver::AutoScanDriver(Host h) : host_(std::move(h)), scheduler_(host_.style) {}
bool AutoScanDriver::wanted(uint64_t) const { return world().scanWanted; }
uint64_t AutoScanDriver::muteGc(const std::vector<std::string> &rootPaths) { return world().mute(rootPaths); }
void AutoScanDriver::unmuteGc(uint64_t handle) { world().unmute(handle); }

PlaylistRef playlistRefFor(t_size playlist) { return {playlist, {}, false}; }
t_size findPlaylist(const PlaylistRef &ref) { return ref.index; }
std::vector<SwapRow> swapRowsFromHandles(metadb_handle_list_cref, const std::unordered_set<std::string> &, const IntakeView &, NativePathMenuBudget *, size_t *) {
    return std::vector<SwapRow>(host::g_incomeRows);
}
std::vector<SwapRow> swapIncomeRows(t_size, const std::unordered_set<std::string> &, const IntakeView &, NativePathMenuBudget *, size_t *) {
    return std::vector<SwapRow>(host::g_incomeRows);
}
IncomeRowCensus incomeRowCensus(const std::unordered_set<std::string> &rootIds, const IntakeView &, const PlaylistRef &first) {
    IncomeRowCensus census;
    for (size_t i = 0; i < host::g_incomeRows; i++) {
        SwapRow row;
        row.rootId = *rootIds.begin();
        for (const auto &[n, r] : world().records) {
            if (r.id == row.rootId) row.native = row.path = r.rootPath + "/a.flac";
        }
        census.rows.push_back(row);
        census.entries.push_back(1);
    }
    if (host::g_incomeRows != 0) census.playlists.push_back(first);
    census.total = census.inFirst = host::g_incomeRows;
    return census;
}
bool swapStart(t_size, std::vector<SwapRow> rows, std::shared_ptr<const IntakeView>, std::function<void(const SwapResult &)> done, std::string &) {
    world().say("swap of " + std::to_string(rows.size()));
    host::g_swapEnds = [done] {
        host::g_incomeRows = 0;
        done(SwapResult());
    };
    return true;
}
void swapReadPlacedFiles(std::vector<IntakeRecord> records, std::function<void(std::vector<PlacedFilesReply>)> done) {
    world().say("read the sidecars of " + std::to_string(records.size()));
    std::vector<PlacedFilesReply> replies;
    for (const IntakeRecord &r : records) {
        PlacedFilesReply reply;
        reply.id = r.id;
        reply.ok = true;
        reply.files.id = r.id;
        reply.files.rootPath = reply.files.rootKey = r.rootPath;
        reply.files.targetPath = r.placedTargetPath;
        reply.files.files = {{"a.flac"}, {"b.flac"}};
        replies.push_back(reply);
    }
    world().executor->postMain([done, replies] { done(replies); });
}
void swapShutdown() { host::g_parts += "swap ends;"; }

JL_COMPONENT_END

namespace intake JL_HIDDEN {

AutoScanDriver &autoScanDriver() {
    static auto *driver = new AutoScanDriver({});
    return *driver;
}
void setupFlowInit(const std::string &directory) { host::g_parts += "setup begins in " + directory + ";"; }
void setupFlowShutdown() { host::g_parts += "setup ends;"; }

RunFileAccess &posixRunFileAccess() { return host::runFiles(); }
std::string uniqueRunStem(const std::string &dir, std::chrono::system_clock::time_point, const char *prefix) {
    return jl::intake::uniqueRunStem(host::runFiles(), dir, world().executor->clock().wall(), host::Utc(), prefix);
}
bool writeRunFile(const std::string &dir, const std::string &stem, const RunFile &file, std::string &error) {
    return jl::intake::writeRunFile(host::runFiles(), dir, stem, file, error);
}
bool readRunOutput(const std::string &dir, const std::string &name, std::string &text, std::string &error) {
    return jl::intake::readRunOutput(host::runFiles(), dir, name, text, error);
}
size_t deleteRunFiles(const std::string &dir, const std::string &stem) { return jl::intake::deleteRunFiles(host::runFiles(), dir, stem); }
LeftoverScan scanLeftoverRuns(const std::string &dir, const LivenessCheck &live, const OutputWriterLookup &writer) {
    return jl::intake::scanLeftoverRuns(host::runFiles(), dir, live, writer);
}
bool processIsLive(std::int64_t pid, const ProcessStartTime &) { return pid == 99; }
bool findOutputWriter(const std::string &, std::int64_t &, ProcessStartTime &) { return false; }
const WatchExit &watchExitOnMac() {
    static const auto *watch = new WatchExit([](std::int64_t, const ProcessStartTime &, std::shared_ptr<jl::Lane>, jl::Task) {
        struct Watch final : ExitWatch {
            void cancel() override {}
        };
        return std::make_unique<Watch>();
    });
    return *watch;
}

std::string defaultCliOutputDirectory() { return world().outputDirectory; }

namespace {
struct QueueLane final : jl::Lane {
    dispatch_queue_t queue;
    explicit QueueLane(dispatch_queue_t q) : queue(q) {}
    void post(jl::Task t) override {
        dispatch_async(queue, ^{ t(); });
    }
    void runAndWait(jl::Task) override {}
    jl::TimerToken after(jl::Millis, jl::Task) override { return {}; }
    void dropPending() override {}
    void suspend() override {}
    void resume() override {}
    bool waitIdle(jl::Millis) override { return true; }
};
} // namespace
std::shared_ptr<jl::Lane> laneOn(dispatch_queue_t queue) { return std::make_shared<QueueLane>(queue); }
bool startCliCommand(ProcessRunner &runner, const CliConfig &config, const CliRequest &request, const CliRunOptions &options,
                     dispatch_queue_t queue, CliBudgetHandler onBudget, CliCompletion completion, std::string *refusal) {
    return jl::intake::startCliCommand(runner, cliHostOnMac(), config, request, options, laneOn(queue), std::move(onBudget),
                                       std::move(completion), refusal);
}


} // namespace intake
