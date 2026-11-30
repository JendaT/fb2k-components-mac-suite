//
//  ActivateSelfTest.mm
//  foo_plorg_mac
//
//  [plorg activate selftest] TEMPORARY live check that the tree follows
//  foobar2000's active playlist. Logs to the foobar2000 console and
//  ~/Library/Logs/foobar2000/jl_plorg_activate_selftest.log; revert before merge.
//
//  Once per start, 8 s after the first plorg panel is ready: switches the active
//  playlist from A to B and back, and checks the tree selection after each.
//  Calls set_active_playlist only: no playback, tree file or playlist content change.
//

#include "../fb2k_sdk.h"
#import "../Core/TreeModel.h"
#include "ActivateSelfTest.h"

#include <cstdio>
#include <mutex>

namespace {

const double kStartDelay = 8.0;
const double kWait = 0.7;

NSString *clockNow() {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    });
    return [formatter stringFromDate:[NSDate date]];
}

// Also appended to ~/Library/Logs/foobar2000/jl_plorg_activate_selftest.log, so
// the live check can be read without the console window.
void appendToLogFile(const char *text) {
    static std::mutex mutex;
    static FILE *file = nullptr;
    static bool opened = false;
    std::lock_guard<std::mutex> lock(mutex);
    if (!opened) {
        opened = true;
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                   attributes:nil error:nil];
        NSString *path = [dir stringByAppendingPathComponent:@"jl_plorg_activate_selftest.log"];
        file = fopen(path.fileSystemRepresentation, "a");
        if (file) {
            NSString *stamp = [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                             dateStyle:NSDateFormatterShortStyle
                                                             timeStyle:NSDateFormatterMediumStyle];
            fprintf(file, "=== session start %s ===\n", stamp.UTF8String ?: "");
        }
    }
    if (!file) return;
    fprintf(file, "%s\n", text);
    fflush(file);
}

void logLine(NSString *line) {
    NSString *text = [NSString stringWithFormat:@"%@ %@", clockNow(), line ?: @"(unprintable)"];
    const char *utf8 = text.UTF8String ?: "(unprintable)";
    FB2K_console_formatter() << "[plorg activate selftest] " << utf8;
    appendToLogFile(utf8);
}

// Main thread only, like every hook
__weak PlaylistOrganizerController *g_controller = nil;
bool g_scheduled = false;
bool g_running = false;
int g_failures = 0;
int g_callbacks = 0;
int g_activateNamed = 0;
int g_followSelects = 0;
int g_selectionIgnored = 0;

void resetCounters() {
    g_callbacks = 0;
    g_activateNamed = 0;
    g_followSelects = 0;
    g_selectionIgnored = 0;
}

void check(bool ok, NSString *what) {
    if (!ok) g_failures++;
    logLine([NSString stringWithFormat:@"%@ %@", ok ? @"PASS" : @"FAIL", what]);
}

void finish() {
    g_running = false;
    logLine(g_failures == 0 ? @"RESULT: PASS"
                            : [NSString stringWithFormat:@"RESULT: FAIL (%d failed checks)", g_failures]);
}

NSString *playlistName(t_size index) {
    pfc::string8 name;
    if (!playlist_manager::get()->playlist_get_name(index, name)) return nil;
    return [NSString stringWithUTF8String:name.c_str()];
}

// foobar2000 name of the selected playlist node (the last one selected), nil for none or a folder
NSString *selectedFoobarName(PlaylistOrganizerController *controller, NSUInteger *rowCount) {
    NSOutlineView *outlineView = controller.outlineView;
    *rowCount = outlineView.selectedRowIndexes.count;
    NSInteger row = outlineView.selectedRow;
    if (row < 0) return nil;
    TreeNode *node = [outlineView itemAtRow:row];
    if (![node isKindOfClass:[TreeNode class]] || node.isFolder) return nil;
    return [[TreeModel shared] foobarNameForNode:node];
}

void collectTreeNames(NSArray<TreeNode *> *nodes, NSCountedSet *names) {
    for (TreeNode *node in nodes) {
        if (node.isFolder) {
            collectTreeNames(node.children, names);
        } else {
            NSString *name = [[TreeModel shared] foobarNameForNode:node];
            if (name) [names addObject:name];
        }
    }
}

void afterRestore(t_size a, NSString *aName, bool aHasNode) {
    PlaylistOrganizerController *controller = g_controller;
    if (!controller) {
        g_failures++;
        logLine(@"FAIL plorg panel closed during the test");
        finish();
        return;
    }
    auto pm = playlist_manager::get();
    NSUInteger rows = 0;
    NSString *selected = selectedFoobarName(controller, &rows);
    const t_size active = pm->get_active_playlist();

    check(active == a, [NSString stringWithFormat:@"restore: active playlist is A again (active #%zu)",
                        (size_t)active]);
    if (aHasNode) {
        check([selected isEqualToString:aName],
              [NSString stringWithFormat:@"restore: selection followed back to A (selected \"%@\", %lu rows)",
               selected ?: @"-", (unsigned long)rows]);
    } else {
        logLine(@"n/a  restore: A has no node in the tree, so the selection stays on B");
    }
    check(g_callbacks == 1, [NSString stringWithFormat:
          @"restore: activation callbacks during the wait: %d (expected 1)", g_callbacks]);
    check(g_activateNamed == 0, [NSString stringWithFormat:
          @"restore: activatePlaylistNamed: calls %d (expected 0); follow selects %d, "
          @"selection changes ignored %d", g_activateNamed, g_followSelects, g_selectionIgnored]);
    finish();
}

void afterSwitch(t_size a, GUID aGuid, NSString *aName, bool aHasNode, t_size b, NSString *bName) {
    PlaylistOrganizerController *controller = g_controller;
    if (!controller) {
        g_failures++;
        logLine(@"FAIL plorg panel closed during the test; active playlist left on B");
        finish();
        return;
    }
    auto pm = playlist_manager::get();
    NSUInteger rows = 0;
    NSString *selected = selectedFoobarName(controller, &rows);
    const t_size active = pm->get_active_playlist();

    check([selected isEqualToString:bName],
          [NSString stringWithFormat:@"step 1: selection follows B (selected \"%@\", %lu rows)",
           selected ?: @"-", (unsigned long)rows]);
    check(active == b, [NSString stringWithFormat:@"step 1: active playlist stays B, no flip (active #%zu)",
                        (size_t)active]);
    check(g_callbacks == 1, [NSString stringWithFormat:
          @"step 1: activation callbacks during the wait: %d (expected 1)", g_callbacks]);
    check(g_activateNamed == 0 && g_followSelects >= 1, [NSString stringWithFormat:
          @"step 1: programmatic follow did not call activatePlaylistNamed: (calls %d, expected 0; "
          @"follow selects %d, expected >= 1; selection changes ignored %d)",
          g_activateNamed, g_followSelects, g_selectionIgnored]);

    // A by GUID where possible, in case the playlist order changed during the wait
    t_size target = a;
    auto v5 = playlist_manager_v5::tryGet();
    if (!v5.is_empty() && aGuid != pfc::guid_null) {
        const t_size byGuid = v5->find_playlist_by_guid(aGuid);
        if (byGuid != pfc_infinite) target = byGuid;
    }
    if (target >= pm->get_playlist_count()) {
        g_failures++;
        logLine(@"FAIL restore: playlist A is gone; active playlist left on B");
        finish();
        return;
    }

    logLine([NSString stringWithFormat:@"restore: set_active_playlist(A #%zu)", (size_t)target]);
    resetCounters();
    pm->set_active_playlist(target);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        afterRestore(target, aName, aHasNode);
    });
}

void runTest() {
    PlaylistOrganizerController *controller = g_controller;
    if (!controller || !controller.isViewLoaded) {
        logLine(@"no plorg panel");
        return;
    }
    NSString *busy = [controller plorgSelfTestBusyReason];
    if (busy) {
        logLine([@"SKIP: the tree would not follow now: " stringByAppendingString:busy]);
        return;
    }

    auto pm = playlist_manager::get();
    const t_size count = pm->get_playlist_count();
    const t_size a = pm->get_active_playlist();
    NSString *aName = (a != pfc_infinite && a < count) ? playlistName(a) : nil;
    if (!aName) {
        logLine(@"SKIP: no active playlist A");
        return;
    }

    TreeModel *model = [TreeModel shared];
    NSOutlineView *outlineView = controller.outlineView;

    // A node inside a collapsed folder would be revealed by expanding it, which saves the tree file
    TreeNode *aNode = [model findPlaylistForFoobarName:aName];
    if (aNode && [outlineView rowForItem:aNode] < 0) {
        logLine(@"SKIP: A's node is inside a collapsed folder; following back would expand it and save the tree file");
        return;
    }

    NSCountedSet *foobarNames = [NSCountedSet set];
    for (t_size i = 0; i < count; i++) {
        NSString *name = playlistName(i);
        if (name) [foobarNames addObject:name];
    }
    NSCountedSet *treeNames = [NSCountedSet set];
    collectTreeNames(model.rootNodes, treeNames);

    // B: not A, a name no other foobar2000 playlist or tree node has, a node already visible
    t_size b = pfc_infinite;
    NSString *bName = nil;
    for (t_size i = 0; i < count && b == pfc_infinite; i++) {
        if (i == a) continue;
        NSString *name = playlistName(i);
        if (!name || [foobarNames countForObject:name] != 1 || [treeNames countForObject:name] != 1) continue;
        TreeNode *node = [model findPlaylistForFoobarName:name];
        if (!node || ![[model foobarNameForNode:node] isEqualToString:name]) continue;
        if ([outlineView rowForItem:node] < 0) continue;
        b = i;
        bName = name;
    }
    if (b == pfc_infinite) {
        logLine(@"SKIP: no playlist B (not A, unique name, exactly one visible node in the tree)");
        return;
    }

    GUID aGuid = pfc::guid_null;
    auto v5 = playlist_manager_v5::tryGet();
    if (!v5.is_empty()) aGuid = v5->playlist_get_guid(a);

    NSUInteger rows = 0;
    NSString *selectedBefore = selectedFoobarName(controller, &rows);
    logLine([NSString stringWithFormat:@"A = #%zu \"%@\" (node in tree: %s), B = #%zu \"%@\"; "
             @"selected before: \"%@\" (%lu rows)",
             (size_t)a, aName, aNode ? "yes" : "no", (size_t)b, bName,
             selectedBefore ?: @"-", (unsigned long)rows]);

    g_running = true;
    g_failures = 0;
    logLine([NSString stringWithFormat:@"step 1: set_active_playlist(B #%zu)", (size_t)b]);
    resetCounters();
    pm->set_active_playlist(b);
    const bool aHasNode = aNode != nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        afterSwitch(a, aGuid, aName, aHasNode, b, bName);
    });
}

// Logs "no plorg panel" when no panel ever became ready
class plorg_activate_selftest_init : public initquit {
public:
    void on_init() override {
        logLine(@"armed: runs 8 s after the first plorg panel is ready");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!g_scheduled) logLine(@"no plorg panel");
        });
    }
};

FB2K_SERVICE_FACTORY(plorg_activate_selftest_init);

} // namespace

void PlorgActivateSelfTestControllerReady(PlaylistOrganizerController *controller) {
    if (!g_controller) g_controller = controller;
    if (g_scheduled) return;
    g_scheduled = true;
    logLine([NSString stringWithFormat:@"plorg panel ready; test runs in %.0f s", kStartDelay]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStartDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        runTest();
    });
}

void PlorgActivateSelfTestCallback(size_t from, size_t to) {
    g_callbacks++;
    if (!g_running) return;
    logLine([NSString stringWithFormat:@"callback: on_playlist_activate #%zd -> #%zd",
             (ssize_t)from, (ssize_t)to]);
}

void PlorgActivateSelfTestActivateNamed() {
    g_activateNamed++;
    if (g_running) logLine(@"activatePlaylistNamed: called");
}

void PlorgActivateSelfTestFollowSelected() {
    g_followSelects++;
}

void PlorgActivateSelfTestSelectionIgnored() {
    g_selectionIgnored++;
}
