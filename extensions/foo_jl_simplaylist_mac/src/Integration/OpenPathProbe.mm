//
//  OpenPathProbe.mm
//  foo_simplaylist_mac
//
//  The open-path probe: an in-memory event ring, flushed to a TSV. NOT SHIPPED:
//  the generated project leaves this file out of normal builds, and only
//  Scripts/build_probe.sh puts it back and defines SIMPLAYLIST_PROBE. Even there
//  nothing arms without SPL_PROBE_PLAN in the environment. See
//  docs/OPEN_PATH_PROBE.md.
//
//  Arming has two parts. The constructor arms from the environment, because the
//  earliest events come before any SDK call works; until the interlock has passed,
//  events only go to memory. The interlock runs at the first host callback, the
//  earliest point core_api answers, and refuses unless this process's profile and
//  home directory are inside the sandbox the plan file names. A refusal disarms for
//  good, and no file but refused.txt is ever written. The order of on_init and the
//  init stages is unknown, so each of them runs the interlock if it hasn't run yet.
//
//  Once the interlock has passed, the playback guard stops any playback start, and the
//  plan file's trials run on the main queue, one at a time. Nothing here writes to a
//  media file: the only edits are to one playlist the probes trial creates in the
//  sandbox's own profile.
//

#if SIMPLAYLIST_PROBE

#import "OpenPathProbe.h"

#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistView.h"
#import "../Core/AlbumArtCache.h"
#include "../Core/OpenPathProbeCore.h"

#include <SDK/menu_helpers.h>

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <limits.h>
#include <pthread.h>
#include <pwd.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

namespace spl_probe {
std::atomic<bool> armed{false};
}

namespace {

using namespace spl_probe;

constexpr uint64_t kRingEntries = 65536;
constexpr int kSelfTimingCalls = 1000000;
constexpr uint64_t kFirstDrawWaitNs = 30 * NSEC_PER_SEC;
constexpr uint64_t kFallbackDrawWaitNs = 15 * NSEC_PER_SEC;
constexpr int64_t kPollMs = 250;
constexpr int64_t kProbeStepHopMs = 500;
constexpr size_t kProbeItems = 5;

// Set in the constructor, before armed, and never freed: other threads may still
// mark while static destructors run at exit.
Ring *g_ring = nullptr;
const char *g_planPath = nullptr;

std::once_flag g_interlockOnce;
std::atomic<bool> g_interlockPassed{false};
FILE *g_events = nullptr;  // main queue, once the interlock has passed
dispatch_source_t g_flushTimer = nil;

// Main thread only.
int32_t g_detectedUpTo = 0;
int32_t g_placeholders = 0;
std::string g_profilePath;  // what the interlock checked
std::string g_homePath;
uint64_t g_drawCount = 0;
unsigned g_guardStops = 0;
bool g_orderedFront = false;
NSArray *g_trials = nil;
NSString *g_then = nil;
NSUInteger g_nextTrial = 0;
uint64_t g_planStartNs = 0;
id g_activity = nil;  // kept for the life of the process, against App Nap
size_t g_watchedPlaylist = SIZE_MAX;
unsigned g_ensureVisibleCount = 0;

const char *const kEventNames[] = {
#define SPL_PROBE_POINT_NAME(name) #name,
    SPL_PROBE_POINTS(SPL_PROBE_POINT_NAME)
#undef SPL_PROBE_POINT_NAME
#define SPL_PROBE_SPAN_NAME(name) #name "_b", #name "_e",
    SPL_PROBE_SPANS(SPL_PROBE_SPAN_NAME)
#undef SPL_PROBE_SPAN_NAME
};
static_assert(sizeof(kEventNames) / sizeof(kEventNames[0]) == event_count, "a name per event");

uint32_t currentThreadId() {
    return pthread_mach_thread_np(pthread_self());
}

uint64_t nowNs() {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

// Out of line, so the self-timing pays what a real mark pays.
__attribute__((noinline)) void writeNow(Ring &ring, uint16_t ev, int32_t a, int32_t b, int32_t c) {
    ring.write(ev, nowNs(), currentThreadId(), a, b, c);
}

// When this process started, on the clock the events use. 0 if unknown.
uint64_t processStartNs() {
    struct kinfo_proc info = {};
    size_t size = sizeof(info);
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    if (sysctl(mib, 4, &info, &size, nullptr, 0) != 0 || size == 0) return 0;
    struct timeval wallNow;
    gettimeofday(&wallNow, nullptr);
    const uint64_t uptimeNow = nowNs();
    const struct timeval start = info.kp_proc.p_starttime;
    const int64_t ageNs = (int64_t)(wallNow.tv_sec - start.tv_sec) * NSEC_PER_SEC +
                          (int64_t)(wallNow.tv_usec - start.tv_usec) * NSEC_PER_USEC;
    if (ageNs < 0 || (uint64_t)ageNs > uptimeNow) return 0;
    return uptimeNow - (uint64_t)ageNs;
}

// Resolved and absolute, or empty if the path doesn't exist.
std::string canonicalPath(const std::string &path) {
    if (path.empty()) return "";
    char resolved[PATH_MAX];
    if (!realpath(path.c_str(), resolved)) return "";
    return resolved;
}

std::string directoryOf(const std::string &path) {
    const size_t slash = path.rfind('/');
    if (slash == std::string::npos) return ".";
    if (slash == 0) return "/";
    return path.substr(0, slash);
}

// Where a daily instance of the real user would keep its profile. Not from HOME or
// NSHomeDirectory(), which the sandbox redirects.
std::string dailyProfilePath() {
    const struct passwd *user = getpwuid(getuid());
    if (!user || !user->pw_dir) return "";
    std::string home = canonicalPath(user->pw_dir);
    if (home.empty()) return "";
    return home + "/Library/foobar2000-v2";
}

// The plan file's top-level object, or nil.
NSDictionary *readPlan(const char *planPath) {
    NSData *data = [NSData dataWithContentsOfFile:@(planPath)];
    if (!data) return nil;
    id plan = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [plan isKindOfClass:[NSDictionary class]] ? plan : nil;
}

// The plan's "sandbox" field, resolved. The only field the interlock needs. Empty if
// the plan can't be read or doesn't have it.
std::string sandboxFromPlan(const char *planPath) {
    id sandbox = readPlan(planPath)[@"sandbox"];
    if (![sandbox isKindOfClass:[NSString class]]) return "";
    return canonicalPath(((NSString *)sandbox).fileSystemRepresentation);
}

void writeRefusal(const std::string &outDir, const char *reason, const std::string &sandbox,
                  const std::string &profile, const std::string &home) {
    const std::string path = outDir + "/refused.txt";
    FILE *file = fopen(path.c_str(), "w");
    if (!file) return;
    fprintf(file, "reason\t%s\nplan\t%s\nsandbox\t%s\nprofile\t%s\nhome\t%s\n", reason, g_planPath,
            sandbox.c_str(), profile.c_str(), home.c_str());
    fclose(file);
}

// The driver finds this process by this file. It only ever kills that pid, and only
// after lsof confirms the pid holds the sandbox's lock.
void writePidFile(const std::string &outDir) {
    const std::string path = outDir + "/probe.pid";
    FILE *file = fopen(path.c_str(), "w");
    if (!file) return;
    fprintf(file, "%d\n", getpid());
    fclose(file);
}

// Times marks into a ring of its own, so the real one keeps the startup events. Off
// main, so a cold start doesn't wait for it. The QoS keeps it on the core class main
// runs on.
void runSelfTiming() {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        Ring scratch;
        scratch.allocate(kRingEntries);
        const uint64_t start = nowNs();
        for (int i = 0; i < kSelfTimingCalls; i++) {
            writeNow(scratch, comp_loaded, i, 0, 0);
        }
        const uint64_t elapsed = nowNs() - start;
        const double nsPerCall = (double)elapsed / kSelfTimingCalls;
        mark(mark_ns, (int32_t)(nsPerCall * 100.0), kSelfTimingCalls);
    });
}

void runInterlock() {
    const std::string outDir = directoryOf(g_planPath);
    std::string sandbox, profile, home;
    const char *refusal = nullptr;
    try {
        @autoreleasepool {
            sandbox = sandboxFromPlan(g_planPath);
            profile = canonicalPath(nativeProfilePath(core_api::get_profile_path()));
            home = canonicalPath(NSHomeDirectory().fileSystemRepresentation);
            refusal = interlockRefusal(sandbox, profile, home, dailyProfilePath());
        }
    } catch (...) {
        refusal = "an error while checking";
    }

    std::string eventsPath;
    if (!refusal) {
        eventsPath = outDir + "/events-" + std::to_string(getpid()) + ".tsv";
        g_events = fopen(eventsPath.c_str(), "w");
        if (!g_events) refusal = "the events file can't be created";
    }

    if (refusal) {
        armed.store(false, std::memory_order_relaxed);
        writeRefusal(outDir, refusal, sandbox, profile, home);
        FB2K_console_formatter() << "[SimPlaylist probe] Refused: " << refusal;
        return;
    }

    fprintf(g_events, "# spl_probe\t1\n# pid\t%d\n# plan\t%s\n# sandbox\t%s\n# profile\t%s\n# home\t%s\n# ring_entries\t%llu\n",
            getpid(), g_planPath, sandbox.c_str(), profile.c_str(), home.c_str(), kRingEntries);
    fprintf(g_events, "t_ns\tevent\tthread\ta\tb\tc\n");
    fflush(g_events);
    g_profilePath = profile;
    g_homePath = home;
    writePidFile(outDir);
    g_interlockPassed.store(true, std::memory_order_release);
    FB2K_console_formatter() << "[SimPlaylist probe] Armed, events: " << eventsPath.c_str();
    runSelfTiming();
}

void ensureInterlock() {
    if (!armed.load(std::memory_order_relaxed)) return;
    std::call_once(g_interlockOnce, runInterlock);
}

// What the smoke test reads: playlist count and whether this process plays. Read-only.
// Logged when it changes, because on_init may come before the playlists are loaded.
void writeStateIfChanged() {
    static int lastPlaylists = -2;
    static int lastPlaying = -2;
    int playlists = -1;
    int playing = -1;
    try {
        playlists = (int)playlist_manager::get()->get_playlist_count();
        playing = playback_control::get()->is_playing() ? 1 : 0;
    } catch (...) {
        // Stays -1, which reads as unknown.
    }
    if (playlists == lastPlaylists && playing == lastPlaying) return;
    lastPlaylists = playlists;
    lastPlaying = playing;
    fprintf(g_events, "# state\t%llu\tplaylists=%d\tis_playing=%d\n", nowNs(), playlists, playing);
    fflush(g_events);
}

// Until the driver flushes between trials, this is what gets events out of a process
// that is killed rather than quit.
void startFlushTimer() {
    g_flushTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(g_flushTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                              NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(g_flushTimer, ^{
        writeStateIfChanged();
        flush(nullptr);
    });
    dispatch_resume(g_flushTimer);
}

// One "# <tag>\t<t_ns>\t<text>" line, written at once. Main queue, and only once the
// interlock has passed.
__attribute__((format(printf, 2, 3))) void note(const char *tag, const char *format, ...) {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;
    fprintf(g_events, "# %s\t%llu\t", tag, nowNs());
    va_list args;
    va_start(args, format);
    vfprintf(g_events, format, args);
    va_end(args);
    fputc('\n', g_events);
    fflush(g_events);
}

void afterMs(int64_t ms, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), block);
}

// --- Playback guard: the sandbox stays silent, whatever starts playback. ---

void stopIfPlayingAtArm() {
    try {
        auto control = playback_control::get();
        if (!control->is_playing()) return;
        control->stop();
        g_guardStops++;
        note("guard", "stop why=arm");
    } catch (const std::exception &e) {
        note("guard", "arm_check_failed error=%s", e.what());
    }
}

class probe_playback_guard : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_starting | flag_on_playback_new_track; }

    void on_playback_starting(play_control::t_track_command, bool) override { stopStart("starting"); }
    void on_playback_new_track(metadb_handle_ptr) override { stopStart("new_track"); }

    void on_playback_stop(play_control::t_stop_reason) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info &) override {}
    void on_playback_dynamic_info_track(const file_info &) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}

private:
    static void stopStart(const char *why) {
        ensureInterlock();
        if (!g_interlockPassed.load(std::memory_order_acquire)) return;
        g_guardStops++;
        note("guard", "stop why=%s", why);
        // One hop later: this runs inside the host's playback notification.
        dispatch_async(dispatch_get_main_queue(), ^{
            try {
                playback_control::get()->stop();
            } catch (const std::exception &e) {
                note("guard", "stop_failed error=%s", e.what());
            }
        });
    }
};
FB2K_SERVICE_FACTORY(probe_playback_guard);

// --- Waiting for the panel, with the occlusion fallback. ---

// The windows that could hold the panel.
NSArray<NSWindow *> *hostWindows() {
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    for (NSWindow *window in NSApp.windows) {
        if (window.canBecomeMainWindow) [windows addObject:window];
    }
    return windows;
}

// Launched with -g, behind other windows, the panel may never get a drawRect:. Brings
// the windows in front without activating the app, and logs the state they were in.
void orderFrontFallback() {
    g_orderedFront = true;
    NSArray<NSWindow *> *windows = hostWindows();
    note("occlusion", "fallback windows=%lu", (unsigned long)windows.count);
    for (NSWindow *window in windows) {
        note("occlusion", "before state=%lu visible=%d", (unsigned long)window.occlusionState, window.isVisible ? 1 : 0);
        [window orderFrontRegardless];
    }
}

// Calls done once the panel has drawn, or the fallback has had its time. A clock from
// the start of the plan, because the host may still be starting.
void waitForFirstDraw(dispatch_block_t done) {
    if (g_drawCount > 0) {
        done();
        return;
    }
    const uint64_t elapsed = nowNs() - g_planStartNs;
    if (elapsed >= kFirstDrawWaitNs + kFallbackDrawWaitNs) {
        done();
        return;
    }
    if (elapsed >= kFirstDrawWaitNs && !g_orderedFront) orderFrontFallback();
    afterMs(kPollMs, ^{
        waitForFirstDraw(done);
    });
}

// --- The state later steps need to tell the two instances' prefs apart (D24). ---

void recordSplitViews(NSView *view) {
    if ([view isKindOfClass:[NSSplitView class]]) {
        NSSplitView *split = (NSSplitView *)view;
        if (split.autosaveName.length > 0) {
            std::string frames;
            for (NSView *subview in split.subviews) {
                const NSRect f = subview.frame;
                char frame[128];
                snprintf(frame, sizeof(frame), "%f, %f, %f, %f;", f.origin.x, f.origin.y, f.size.width, f.size.height);
                frames += frame;
            }
            note("split", "%s\t%s", split.autosaveName.UTF8String, frames.c_str());
        }
    }
    for (NSView *subview in view.subviews) recordSplitViews(subview);
}

void recordWindows() {
    for (NSWindow *window in NSApp.windows) {
        if (window.frameAutosaveName.length > 0) {
            note("window", "%s\t%s", window.frameAutosaveName.UTF8String, window.stringWithSavedFrame.UTF8String);
        }
        if (window.contentView) recordSplitViews(window.contentView);
    }
}

// --- Trial kind "smoke": what the smoke test reads. ---

void runSmokeTrial(dispatch_block_t next) {
    waitForFirstDraw(^{
        writeStateIfChanged();
        int playlists = -1;
        int playing = -1;
        try {
            playlists = (int)playlist_manager::get()->get_playlist_count();
            playing = playback_control::get()->is_playing() ? 1 : 0;
        } catch (const std::exception &e) {
            note("smoke", "read_error=%s", e.what());
        }
        NSWindow *window = hostWindows().firstObject;
        note("smoke", "profile=%s", g_profilePath.c_str());
        note("smoke", "home=%s", g_homePath.c_str());
        note("smoke", "playlists=%d", playlists);
        note("smoke", "is_playing=%d", playing);
        note("smoke", "guard_stops=%u", g_guardStops);
        note("smoke", "draw_fired=%d", g_drawCount > 0 ? 1 : 0);
        note("smoke", "draw_count=%llu", g_drawCount);
        note("smoke", "ordered_front=%d", g_orderedFront ? 1 : 0);
        note("smoke", "occlusion_state=%lu", (unsigned long)window.occlusionState);
        note("smoke", "window_visible=%d", window.isVisible ? 1 : 0);
        note("smoke", "modal=%d", NSApp.modalWindow != nil ? 1 : 0);
        note("smoke", "app_active=%d", NSApp.isActive ? 1 : 0);
        recordWindows();
        next();
    });
}

// --- Trial kind "probes": phase 1 step 2b, on a playlist only this sandbox has. ---

// Logs what the host does to the watched playlist, in order (M4), and every
// ensure-visible on any playlist (L13). Created at on_init, so a startup
// ensure-visible after that point is seen.
class probe_playlist_watch : public playlist_callback_impl_base {
public:
    probe_playlist_watch()
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_reordered | flag_on_items_removing |
                                      flag_on_items_removed | flag_on_items_modified | flag_on_items_replaced |
                                      flag_on_item_ensure_visible) {}

    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref data, const bit_array &) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=added base=%zu count=%zu", start, data.get_count());
    }
    void on_items_removing(t_size playlist, const bit_array &, t_size oldCount, t_size newCount) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=removing old=%zu new=%zu", oldCount, newCount);
    }
    void on_items_removed(t_size playlist, const bit_array &, t_size oldCount, t_size newCount) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=removed old=%zu new=%zu", oldCount, newCount);
    }
    void on_items_reordered(t_size playlist, const t_size *, t_size count) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=reordered count=%zu", count);
    }
    void on_items_modified(t_size playlist, const bit_array &) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=modified");
    }
    void on_items_replaced(t_size playlist, const bit_array &, const pfc::list_base_const_t<t_on_items_replaced_entry> &data) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=replaced count=%zu", data.get_count());
    }
    void on_item_ensure_visible(t_size playlist, t_size item) override {
        g_ensureVisibleCount++;
        note("probe", "l13 event=ensure_visible playlist=%zu item=%zu active=%d", playlist, item,
             playlist == playlist_manager::get()->get_active_playlist() ? 1 : 0);
    }
};
probe_playlist_watch *g_playlistWatch = nullptr;

struct ProbesState {
    size_t playlist = SIZE_MAX;
    size_t previousActive = SIZE_MAX;
    metadb_handle_list items;
    NSSet *visibleWindows = nil;
};

NSSet *visibleWindowSet() {
    NSMutableSet *windows = [NSMutableSet set];
    for (NSWindow *window in NSApp.windows) {
        if (window.isVisible) [windows addObject:window];
    }
    return windows;
}

using ProbeSteps = std::vector<std::function<void()>>;

// One step per main-queue hop, so anything the host defers lands between two steps.
void runSteps(std::shared_ptr<ProbeSteps> steps, size_t index, dispatch_block_t done) {
    if (index >= steps->size()) {
        done();
        return;
    }
    try {
        (*steps)[index]();
    } catch (const std::exception &e) {
        note("probe", "step=%zu error=%s", index, e.what());
    }
    afterMs(kProbeStepHopMs, ^{
        runSteps(steps, index + 1, done);
    });
}

// The first few items of the first playlist with at least two, which is only read.
void collectProbeItems(metadb_handle_list &out) {
    auto manager = playlist_manager::get();
    const size_t count = manager->get_playlist_count();
    for (size_t i = 0; i < count && out.get_count() == 0; i++) {
        const size_t items = manager->playlist_get_item_count(i);
        if (items < 2) continue;
        for (size_t item = 0; item < items && item < kProbeItems; item++) {
            out.add_item(manager->playlist_get_item_handle(i, item));
        }
    }
}

void undoRestoreStep(const ProbesState &state, const char *label) {
    auto manager = playlist_manager::get();
    note("probe", "m4 step=%s begin", label);
    const bool restored = manager->playlist_undo_restore(state.playlist);
    note("probe", "m4 step=%s end returned=%d count=%zu", label, restored ? 1 : 0,
         manager->playlist_get_item_count(state.playlist));
}

// M8: is the search command there, is it enabled, and does running it open a window.
// run_main doesn't check the disabled state, so the flag is read separately.
void searchCommandStep(ProbesState &state) {
    mainmenu_commands::ptr command;
    t_uint32 index = 0;
    const bool resolved = menu_item_resolver::g_resolve_main_command(
        standard_commands::guid_main_playlist_search, command, index);
    bool shown = false;
    t_uint32 flags = 0;
    if (resolved) {
        pfc::string8 text;
        shown = command->get_display(index, text, flags);
    }
    note("probe", "m8 resolved=%d shown=%d disabled=%d", resolved ? 1 : 0, shown ? 1 : 0,
         (flags & mainmenu_commands::flag_disabled) ? 1 : 0);
    state.visibleWindows = visibleWindowSet();
    if (resolved) note("probe", "m8 ran=%d", standard_commands::main_playlist_search() ? 1 : 0);
}

void closeNewWindowsStep(const ProbesState &state) {
    recordWindows();  // a window that opened may have written its frame to the shared prefs
    int opened = 0;
    for (NSWindow *window in visibleWindowSet()) {
        if ([state.visibleWindows containsObject:window]) continue;
        opened++;
        note("probe", "m8 new_window class=%s", NSStringFromClass([window class]).UTF8String);
        [window close];
    }
    note("probe", "m8 windows_opened=%d", opened);
}

void runProbesTrial(dispatch_block_t next) {
    auto state = std::make_shared<ProbesState>();
    auto steps = std::make_shared<ProbeSteps>();

    // L13: what fired on its own between on_init and now.
    steps->push_back([] { note("probe", "l13 startup_count=%u", g_ensureVisibleCount); });

    steps->push_back([state] {
        collectProbeItems(state->items);
        if (state->items.get_count() < 2) {
            note("probe", "skipped reason=no_items");
            return;
        }
        auto manager = playlist_manager::get();
        // Never made active until the L13 switch below, so the Finder policy doesn't react.
        state->playlist = manager->create_playlist("spl probe", pfc_infinite, pfc_infinite);
        g_watchedPlaylist = state->playlist;
        note("probe", "m4 step=create playlist=%zu items=%zu", state->playlist, state->items.get_count());
        manager->playlist_add_items(state->playlist, state->items, pfc::bit_array_false());
    });

    // M4: the shape a Finder open has, clear then add at 0, then the undo that puts the
    // list back.
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        auto manager = playlist_manager::get();
        note("probe", "m4 step=clear_add begin");
        manager->playlist_undo_backup(state->playlist);
        manager->playlist_clear(state->playlist);
        manager->playlist_add_items(state->playlist, state->items, pfc::bit_array_false());
        note("probe", "m4 step=clear_add end");
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) undoRestoreStep(*state, "undo_after_clear_add");
    });

    // M4 and D42: an undo of a plain edit, which the detector must not take for a Finder
    // open.
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        auto manager = playlist_manager::get();
        note("probe", "m4 step=remove_two begin");
        manager->playlist_undo_backup(state->playlist);
        manager->playlist_remove_items(state->playlist, pfc::bit_array_range(0, 2));
        note("probe", "m4 step=remove_two end");
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) undoRestoreStep(*state, "undo_after_remove_two");
    });

    // L13: the control, so a count of 0 above means something, then a switch.
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        note("probe", "l13 step=control_ensure_visible");
        playlist_manager::get()->playlist_ensure_visible(state->playlist, 0);
    });
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        auto manager = playlist_manager::get();
        state->previousActive = manager->get_active_playlist();
        note("probe", "l13 step=switch_to_probe");
        manager->set_active_playlist(state->playlist);
    });
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        note("probe", "l13 step=switch_back");
        playlist_manager::get()->set_active_playlist(state->previousActive);
    });

    // Last, because a search window that doesn't return would end the trial here.
    steps->push_back([state] { searchCommandStep(*state); });
    steps->push_back([state] {
        closeNewWindowsStep(*state);
        note("probe", "l13 total_count=%u", g_ensureVisibleCount);
        g_watchedPlaylist = SIZE_MAX;
    });

    waitForFirstDraw(^{
        runSteps(steps, 0, next);
    });
}

// --- The plan file's trials, one at a time, on the main queue. ---

void finishPlan() {
    recordWindows();
    note("plan_done", "trials=%lu then=%s", (unsigned long)g_trials.count, g_then ? g_then.UTF8String : "none");
    flush(nullptr);
    if (![g_then isEqualToString:@"quit"]) return;
    // A clean main-queue turn: this may be running under a trial's callback.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}

void runNextTrial() {
    if (g_nextTrial >= g_trials.count) {
        finishPlan();
        return;
    }
    const NSUInteger index = g_nextTrial++;
    id trial = g_trials[index];
    id kind = [trial isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)trial)[@"kind"] : nil;
    NSString *name = [kind isKindOfClass:[NSString class]] ? kind : @"";
    flush([NSString stringWithFormat:@"index=%lu kind=%@", (unsigned long)index, name].UTF8String);

    dispatch_block_t next = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            runNextTrial();
        });
    };
    if ([name isEqualToString:@"smoke"]) {
        runSmokeTrial(next);
    } else if ([name isEqualToString:@"probes"]) {
        runProbesTrial(next);
    } else {
        note("trial_error", "index=%lu unknown_kind=%s", (unsigned long)index, name.UTF8String);
        next();
    }
}

void startPlan() {
    NSDictionary *plan = readPlan(g_planPath);
    id trials = plan[@"trials"];
    id then = plan[@"then"];
    g_trials = [trials isKindOfClass:[NSArray class]] ? trials : @[];
    g_then = [then isKindOfClass:[NSString class]] ? then : nil;
    g_planStartNs = nowNs();
    g_activity = [NSProcessInfo.processInfo
        beginActivityWithOptions:NSActivityUserInitiated | NSActivityLatencyCritical
                          reason:@"open-path probe"];
    dispatch_async(dispatch_get_main_queue(), ^{
        runNextTrial();
    });
}

class probe_init_stage : public init_stage_callback {
public:
    void on_init_stage(t_uint32 stage) override {
        ensureInterlock();
        SPL_MARK(init_stage, (int32_t)stage);
    }
};
FB2K_SERVICE_FACTORY(probe_init_stage);

class probe_initquit : public initquit {
public:
    void on_init() override {
        ensureInterlock();
        if (!g_interlockPassed.load(std::memory_order_acquire)) return;
        fprintf(g_events, "# main_thread\t%u\n", currentThreadId());
        stopIfPlayingAtArm();
        writeStateIfChanged();
        startFlushTimer();
        g_playlistWatch = new probe_playlist_watch();
        startPlan();
    }

    void on_quit() override {
        if (!g_interlockPassed.load(std::memory_order_acquire)) return;
        if (g_flushTimer) {
            dispatch_source_cancel(g_flushTimer);
            g_flushTimer = nil;
        }
        delete g_playlistWatch;
        g_playlistWatch = nullptr;
        recordWindows();
        flush("quit");
    }
};
FB2K_SERVICE_FACTORY(probe_initquit);

// dlopen time: no SDK call works yet, and this touches nothing outside this process.
__attribute__((constructor)) void armFromEnvironment() {
    const char *plan = getenv("SPL_PROBE_PLAN");
    if (!plan || !plan[0]) return;
    g_planPath = strdup(plan);
    g_ring = new Ring();
    g_ring->allocate(kRingEntries);
    armed.store(true, std::memory_order_relaxed);

    const uint64_t startedAt = processStartNs();
    if (startedAt != 0) {
        g_ring->write(proc_start, startedAt, currentThreadId(), 0, 0, 0);
    }
    mark(comp_loaded);
}

}  // namespace

namespace spl_probe {

void mark(uint16_t ev, int32_t a, int32_t b, int32_t c) {
    writeNow(*g_ring, ev, a, b, c);
}

void setDetectedUpTo(int32_t n) {
    g_detectedUpTo = n;
}

void noteArt(NSImage *image) {
    if (image && image == [AlbumArtCache placeholderImage]) g_placeholders++;
}

void onDraw(SimPlaylistView *view, NSRect dirtyRect) {
    g_drawCount++;
    NSInteger firstRow = 0;
    NSInteger lastRow = 0;
    [view probeRowsInRect:dirtyRect first:&firstRow last:&lastRow];
    const int32_t groups = (int32_t)[view probeGroupCount];

    NSInteger topIndex = -1;
    double topOffset = 0;
    id delegate = view.delegate;
    if ([delegate isKindOfClass:[SimPlaylistController class]]) {
        [(SimPlaylistController *)delegate probeAnchorIndex:&topIndex offset:&topOffset];
    }

    NSWindow *window = view.window;
    const NSWindowOcclusionState occlusion = window.occlusionState;
    int32_t flags = 0;
    if (NSContainsRect(dirtyRect, view.visibleRect)) flags |= draw_full_visible;
    if (window.isVisible) flags |= draw_window_visible;
    if (occlusion & NSWindowOcclusionStateVisible) flags |= draw_not_occluded;

    mark(draw_r1, (int32_t)firstRow, (int32_t)lastRow, groups);
    mark(draw_r2, (int32_t)topIndex, (int32_t)lround(topOffset * 100.0), g_detectedUpTo);
    mark(draw_r3, g_placeholders, flags, (int32_t)occlusion);
    g_placeholders = 0;
}

void flush(const char *trialHeader) {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;

    if (trialHeader) {
        double load[3] = {};
        getloadavg(load, 3);
        fprintf(g_events, "# trial\t%s\tloadavg=%.2f %.2f %.2f\n", trialHeader, load[0], load[1], load[2]);
    }
    const uint64_t droppedBefore = g_ring->dropped();
    const uint64_t written = g_ring->drain([](const Record &r) {
        fprintf(g_events, "%llu\t%s\t%u\t%d\t%d\t%d\n", r.t, kEventNames[r.ev], r.thread, r.a, r.b, r.c);
    });
    if (g_ring->dropped() != droppedBefore) {
        fprintf(g_events, "# dropped\t%llu\n", g_ring->dropped() - droppedBefore);
    }
    if (trialHeader || written > 0) fflush(g_events);
}

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
