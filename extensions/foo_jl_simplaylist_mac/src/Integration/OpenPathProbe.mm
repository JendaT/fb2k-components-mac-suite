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

#if SIMPLAYLIST_PROBE

#import "OpenPathProbe.h"

#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistView.h"
#import "../Core/AlbumArtCache.h"
#include "../Core/OpenPathProbeCore.h"

#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>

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

// The plan's "sandbox" field, resolved. The only field the interlock needs. Empty if
// the plan can't be read or doesn't have it.
std::string sandboxFromPlan(const char *planPath) {
    NSData *data = [NSData dataWithContentsOfFile:@(planPath)];
    if (!data) return "";
    id plan = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![plan isKindOfClass:[NSDictionary class]]) return "";
    id sandbox = ((NSDictionary *)plan)[@"sandbox"];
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
        writeStateIfChanged();
        startFlushTimer();
    }

    void on_quit() override {
        if (!g_interlockPassed.load(std::memory_order_acquire)) return;
        if (g_flushTimer) {
            dispatch_source_cancel(g_flushTimer);
            g_flushTimer = nil;
        }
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
