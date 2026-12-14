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
//  media file. The only edits are in the sandbox's own profile: to playlists the probes
//  and fixtures trials create, a shot's selection and queue entry, which it undoes, the
//  estimated trial's clicks, which select tracks in a fixture and clear them again, and the
//  list-operations trial's three scratch playlists, which it removes, and its queue entries,
//  which it clears, and the router trial's Browser, Now Playing and Finder target, which it
//  removes, with the router's owner keys, which stay in the run copy (W12), and the roles trial's
//  Browser, Now Playing and copies of the Browser, which its second launch removes (W13), and the shell
//  trial's UI-Layout.txt and simplaylist_shell/ in the run copy's profile, after a check that the profile is
//  the one the interlock passed (P9-9), and the status trial's scratch playlist, which it removes (S6). The fields trial
//  (P9S-F) edits no list: its metadb_io::dispatch_refresh opens no file and writes none. The search trial (U1-0) edits
//  no list either: custom indexes only, and two forced metadb hints for one location nowhere, in no playlist and never
//  opened, for its tag-edit check. From W12 nothing
//  here starts playback at all: the router's start, the panel's default action and its
//  play/pause are recorders (K2).
//
//  A timing trial does no file work between its start and its settling: events stay in
//  the ring, and flush and every note come between trials. See "Timing trials" below.
//
//  Armed, the constructor also keeps this process's defaults writes in memory, because
//  the sandbox shares its prefs domain with the daily instance. See "Prefs overlay" below.
//  And it watches the main runloop and the window's calls up to the first draw. See "The gap
//  before the first draw" below.
//

#if SIMPLAYLIST_PROBE

#import "OpenPathProbe.h"

#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistController+HeaderSort.h"
#import "../UI/SimPlaylistCustomColumnsPreferences.h"
#import "../UI/SimPlaylistDragItem.h"
#import "../UI/SimPlaylistMenuSearch.h"
#import "../UI/SimPlaylistPreferences.h"
#import "../UI/SimPlaylistPrefsCards.h"
#import "../UI/SimPlaylistPrefsPage.h"
#import "../UI/SimPlaylistStatusPill.h"
#import "../UI/SimPlaylistStatusPopover.h"
#import "../UI/SimPlaylistView.h"
#import "../UI/SimPlaylistWelcomeSheet.h"
#import "../UI/IconGlyphs.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/DecorationStore.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../Core/PlaylistCommands.h"
#import "../Core/SimPlaylistNotifications.h"
#import "PlaylistCallbacks.h"
#include "../Core/ColumnSort.h"
#include "../Core/ConfigHelper.h"
#include "../Core/DisplayStyle.h"
#include "../Core/DisplayStyleOptions.h"
#include "../Core/OpenPathProbeCore.h"
#include <foobar2000/SDK/metadb_info_container_impl.h>
#include "../Core/PlaylistRef.h"
#include "../Core/TitleFormatHelper.h"
#include "../Core/WelcomeSheetPolicy.h"
#include "BackgroundLayoutBuilder.h"
#include "../Core/ShutdownGate.h"
#include "../Core/SimPlaylistSettings.h"
#include "DragNativePath.h"
#include "DragSourceBuilder.h"
#include "GroupDetectionService.h"
#include "PlayRouterService.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#include "ShellTrialService.h"
#include "SimPlaylistSettingsLoader.h"
#import "StatusHost.h"
#import "WelcomeCoordinator.h"
#import "../../../../shared/jl_decorator_api.h"
#import "../../../../shared/jl_status_api.h"
#include "../../../../shared/jl_pasteboard.h"

#include <SDK/menu_helpers.h>

#include <algorithm>
#include <cctype>
#include <climits>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <limits>
#include <memory>
#include <mutex>
#include <numeric>
#include <optional>
#include <set>
#include <shared_mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include <crt_externs.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <fcntl.h>
#include <limits.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <poll.h>
#include <pwd.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/wait.h>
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
constexpr uint64_t kTrialTimeoutNs = 60 * NSEC_PER_SEC;
// Only a cold trial the host has switched away from can settle sooner than kSettledQuietNs, and it
// measures up to the switch whenever it notices. So nothing polls before that, which keeps a fast
// open free of wakeups from the probe.
constexpr int64_t kFirstSettledPollMs = 300;
constexpr int64_t kSettledPollMs = 100;
// The background builder (N1): how long a switch waits for it to be in a build, how often it looks, and how long a
// builder trial waits for its pass. It starts some seconds after the first open, once that list has settled.
constexpr uint64_t kBuilderWaitNs = 180 * NSEC_PER_SEC;
constexpr int64_t kBuilderPollMs = 2;
// How many times a switch during a build goes back to waiting when the chunk a poll saw has ended by switch_req.
constexpr int kBuilderSwitchTries = 20;
constexpr uint64_t kBuilderPassTimeoutNs = 900 * NSEC_PER_SEC;
constexpr int64_t kBetweenTrialsMs = 500;
// The longest host call measured over SMB is 1.7 s, so a recheck that has had its abort and isn't back after
// this is held in a kernel wait, and it could be any length of time.
constexpr uint64_t kRecheckWaitNs = 3 * NSEC_PER_SEC;
// A launch that never draws can't fill the ring with runloop marks: a launch on record has under 3,000 lines.
constexpr uint32_t kGapRunLoopMarks = 16384;
// More than a draw's stack holds, and what's past it is the host's start of the call anyway.
constexpr int kFirstDrawFrames = 128;
// 2 s of sampling, then its symbols. A launch that asks for it waits this long at most before it quits.
constexpr uint64_t kSampleWaitNs = 30 * NSEC_PER_SEC;
// How long loadView waits for sample to say it has started. Over 1.5 s the first time on a scratch process.
constexpr uint64_t kSampleAttachWaitNs = 5 * NSEC_PER_SEC;
// And then for its first stack, which came 1.2 to 2.4 times that later on a scratch process: three times that,
// within these bounds, as it only samples for 2 s.
constexpr uint64_t kSampleLeadMinNs = 300 * NSEC_PER_MSEC;
constexpr uint64_t kSampleLeadMaxNs = 1 * NSEC_PER_SEC;

// Set in the constructor, before armed, and never freed: other threads may still
// mark while static destructors run at exit.
Ring *g_ring = nullptr;
const char *g_planPath = nullptr;

std::once_flag g_interlockOnce;
std::atomic<bool> g_interlockPassed{false};
FILE *g_events = nullptr;  // main queue, once the interlock has passed

// What "settled" reads, from mark(). Written on the main thread, where the rebuild and the
// completion marks are.
std::atomic<uint64_t> g_rebuildsBegun{0};
std::atomic<uint64_t> g_completions{0};
std::atomic<bool> g_detectionOpen{false};
std::atomic<uint64_t> g_drawsAtLastRebuild{0};
std::atomic<uint64_t> g_settingsApplied{0};
// What the settings_applied marks since the last reset said, their classes ORed (SimPlaylistSettings.h: kAppearance 1,
// kLayout 2, kGrouping 4). A shot resets it as its settings step begins.
std::atomic<uint32_t> g_settingsClassesSeen{0};
// job_compile_b marks: a detection job's start (GroupDetectionService::detectAsync). With g_rebuildsBegun, what a shot's
// rebuilds= counts: an open of the list (rebuild_b) and a detection job's start, never a derive. Not an edit's refresh
// that doesn't open the list (PlaylistViewportSession::applyEdits) nor a span read on main (detectSpanNow).
std::atomic<uint64_t> g_jobsBegun{0};
std::atomic<uint64_t> g_flushMarks{0};  // item, b_edits (W4) and metadb marks: a flush has reached the panels
std::atomic<uint64_t> g_finderActs{0};  // finder_exit marks that changed a list: finder_acted, finder_cleared
std::atomic<uint64_t> g_finderDetects{0};    // finder_detect marks with a = 1: an add the detector read as a Finder open
std::atomic<uint64_t> g_finderRoleSkips{0};  // finder_role_skip marks (W13): a role playlist's clear kept from the detector
// move_readback marks (BT3f): a cross-playlist Move's read-back of its insert found the tracks, or didn't.
std::atomic<uint64_t> g_readbacksFound{0};
std::atomic<uint64_t> g_readbacksMissing{0};

// A cold trial's watch on the host's own switch (D46), from mark(). Main thread, where the load
// view, rebuild and cb_switch marks are.
bool g_watchHostSwitch = false;
size_t g_firstRebuildPlaylist = SIZE_MAX;
bool g_firstRebuildFinished = false;
bool g_switchFirst = false;   // it came before the panel's first rebuild
bool g_hostSwitched = false;  // it came after, and moved away from what that rebuild was on
uint64_t g_loadViewNs = 0;
uint64_t g_hostSwitchNs = 0;
NSInteger g_anchorAtSwitch = -2;
double g_anchorOffsetAtSwitch = 0;

// Main thread only.
int32_t g_detectedUpTo = 0;
// The anchor track a cold or switch trial's draws follow in Grid (draw_r5), -1 for none: a switch's saved anchor, as its
// trial_end has it, and a cold trial's plan's anchor_seed, as nothing can read the panel's own before it draws. Each trial
// starts with none (runNextTrial).
NSInteger g_drawAnchorIndex = -1;
int32_t g_placeholders = 0;
bool g_artRedrawAwaitingDraw = false;  // art_redraw asked for a draw, and none has come since
struct DrawnArt {
    NSInteger group;
    NSRect rect;
    bool loading;  // the placeholder, as an answer is on its way
    bool image;
};
std::vector<DrawnArt> g_drawnArt;  // what the draw under way has looked up
__weak SimPlaylistView *g_artShownView = nil;
uint64_t g_artShownGeneration = 0;
std::unordered_map<NSInteger, ArtRectShown> g_artShown;  // by group, in one panel's layout
std::string g_profilePath;  // what the interlock checked
std::string g_homePath;
uint64_t g_drawCount = 0;
uint64_t g_lastDrawNs = 0;
__weak SimPlaylistController *g_controller = nil;  // the panel, from its first draw
double g_loadAtPlanStart[3] = {};
unsigned g_guardStops = 0;
bool g_orderedFront = false;
NSArray *g_trials = nil;
NSString *g_then = nil;
NSUInteger g_nextTrial = 0;
uint64_t g_planStartNs = 0;
id g_activity = nil;  // kept for the life of the process, against App Nap
size_t g_watchedPlaylist = SIZE_MAX;
unsigned g_ensureVisibleCount = 0;

// The estimated trial's hold on detection's worker, and what it reads of art and badges by group: see "Trial kind estimated".
DetectionHold g_detectionHold;
struct EstimatedSpy {
    bool on = false;
    unsigned artEstimated = 0;      // an art look-up for an estimated group
    unsigned artReal = 0;
    unsigned badgeEstimated = 0;    // a provider's badge looked up for one
    unsigned badgeReal = 0;
    unsigned prepareEstimated = 0;  // one sent to the providers
    unsigned prepareReal = 0;
};
EstimatedSpy g_estimatedSpy;  // main thread
std::atomic<uint64_t> g_decorateCalls{0};
std::atomic<uint64_t> g_decorateGroupCalls{0};
bool g_probeDecoratorRegistered = false;  // SPL_PROBE_DECORATOR=1 registered probe_decorator (the decorated trial's provider=)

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
__attribute__((noinline)) uint64_t writeNow(Ring &ring, uint16_t ev, int32_t a, int32_t b, int32_t c) {
    const uint64_t t = nowNs();
    ring.write(ev, t, currentThreadId(), a, b, c);
    return t;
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

// --- Prefs overlay: what this process writes to its own defaults stays in memory. ---
//
// The second process shares the com.foobar2000.mac domain with the daily instance. HOME and
// CFFIXED_USER_HOME don't redirect it, and an app copy with its own bundle id would bring a
// TCC prompt (D25). So from the constructor on, before any panel exists, every NSUserDefaults
// write to this app's domain goes to the argument domain instead. That domain is volatile,
// never reaches cfprefsd, and reads consult it first, so the process still sees its own
// writes. It stays on for the life of the process, also after an interlock refusal.
//
// Each replacement is final for this app's domain: it never calls its original, so a write
// is applied and counted once, however the setters funnel into each other on this OS. For
// any other suite it calls the original and changes nothing.
//
// A direct CFPreferencesSetAppValue gets past all of this. prefs-diff is what catches that.

struct DivertedWrite {
    uint64_t t;
    const char *op;
    std::string key;
};

// Set up in the constructor, before any replacement is in place. The two vectors are never
// freed: a write can still come while static destructors run at exit.
NSString *g_overlayDomain = nil;
SEL g_instanceNameSelector = nullptr;  // null: no way to tell instances apart
id g_overlayWriteGate = nil;  // one copy-update-set at a time. @synchronized, so recursive:
                              // setVolatileDomain: can run observers, and they may write.
id g_overlayStateGate = nil;  // only around the containers below, and nothing inside calls
                              // out, so a read never waits on CFPreferences.
NSMutableSet<NSString *> *g_removedKeys = nil;
std::vector<DivertedWrite> *g_divertedLog = nullptr;  // not in the events file yet
std::vector<std::string> *g_overlayStatus = nullptr;
uint64_t g_overlayInstalledAt = 0;
std::atomic<size_t> g_removedCount{0};
std::atomic<uint64_t> g_divertedTotal{0};

IMP g_setObject, g_setValue, g_setInteger, g_setLong, g_setFloat, g_setDouble, g_setBool, g_setURL,
    g_removeObject, g_setObjectInDomain, g_removeObjectInDomain, g_setPersistentDomain,
    g_removePersistentDomain, g_objectForKey, g_boolForKey, g_integerForKey,
    g_dictionaryRepresentation;

template <typename Result = void, typename... Args>
Result callOriginal(IMP original, id self, SEL cmd, Args... args) {
    return reinterpret_cast<Result (*)(id, SEL, Args...)>(original)(self, cmd, args...);
}

bool isThisAppsDomain(CFStringRef name) {
    if (!name) return false;
    if (name == kCFPreferencesCurrentApplication) return true;
    return g_overlayDomain && CFEqual(name, (__bridge CFStringRef)g_overlayDomain);
}

// The standard instance and a plain init carry the current-application constant, a suite
// instance its suite's name. initWithSuiteName: refuses this app's own id, but the name is
// compared anyway. A name that can't be read counts as this app's: diverting another suite's
// write costs the sandbox nothing, and missing one of this domain's reaches the daily prefs.
bool writesToOwnDomain(NSUserDefaults *defaults) {
    if (!g_instanceNameSelector) return true;
    const CFStringRef name = reinterpret_cast<CFStringRef (*)(id, SEL)>(objc_msgSend)(defaults, g_instanceNameSelector);
    return !name || isThisAppsDomain(name);
}

void recordDiverted(const char *op, NSString *key) {
    g_divertedTotal.fetch_add(1, std::memory_order_relaxed);
    if (!armed.load(std::memory_order_relaxed)) return;  // refused: nothing would ever drain it
    std::string name = key.UTF8String ?: "";
    for (char &c : name) {
        if (c == '\t' || c == '\n' || c == '\r') c = ' ';
    }
    const uint64_t t = nowNs();
    @synchronized (g_overlayStateGate) {
        g_divertedLog->push_back({t, op, std::move(name)});
    }
}

void setMarkedRemoved(NSString *key, bool removed) {
    @synchronized (g_overlayStateGate) {
        if (removed) {
            [g_removedKeys addObject:key];
        } else {
            [g_removedKeys removeObject:key];
        }
        g_removedCount.store(g_removedKeys.count, std::memory_order_relaxed);
    }
}

// A nil value takes the key out. The caller holds g_overlayWriteGate.
void setInArgumentDomain(NSUserDefaults *defaults, NSString *key, id value) {
    NSMutableDictionary *arguments = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy]
                                         ?: [NSMutableDictionary dictionary];
    arguments[key] = value;
    [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
}

// The argument domain can only add values, so it can't hide a persistent one. A key with a
// value below it in the search list, in NSGlobalDomain or the registered defaults, gets that
// value, which is what a real removal would uncover. A key with nothing below it is marked,
// and the read replacements answer absent for it. The will/did pair is for a key only the
// disk holds: nothing changes in CFPreferences' view then, so KVO wouldn't fire by itself.
void divertRemove(NSString *key) {
    if (![key isKindOfClass:NSString.class]) return;  // the real one ignores a nil key too
    key = [key copy];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    @synchronized (g_overlayWriteGate) {
        id below = [defaults persistentDomainForName:NSGlobalDomain][key]
                       ?: [defaults volatileDomainForName:NSRegistrationDomain][key];
        [defaults willChangeValueForKey:key];
        setMarkedRemoved(key, below == nil);
        setInArgumentDomain(defaults, key, below);
        [defaults didChangeValueForKey:key];
    }
    recordDiverted("remove", key);
}

void divertSet(NSString *key, id value) {
    if (!value) {
        divertRemove(key);  // the real setter treats nil the same way
        return;
    }
    if (![key isKindOfClass:NSString.class]) return;
    // The same refusal as the real setter, so the host's code sees no difference.
    if (![NSPropertyListSerialization propertyList:value isValidForFormat:NSPropertyListBinaryFormat_v1_0]) {
        [NSException raise:NSInvalidArgumentException
                    format:@"Attempt to insert non-property list object %@ for key %@", value, key];
    }
    // A copy, so a container the caller changes later doesn't change what reads return.
    id frozen = CFBridgingRelease(CFPropertyListCreateDeepCopy(kCFAllocatorDefault, (__bridge CFPropertyListRef)value,
                                                               kCFPropertyListImmutable));
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    @synchronized (g_overlayWriteGate) {
        setMarkedRemoved(key, false);
        setInArgumentDomain(defaults, key, frozen);
        // setVolatileDomain: leaves KVO for the next read. The real setter notifies at once.
        (void)[defaults objectForKey:key];
    }
    recordDiverted("set", key);
}

bool isMarkedRemoved(NSUserDefaults *defaults, NSString *key) {
    if (g_removedCount.load(std::memory_order_relaxed) == 0 || !key) return false;
    if (!writesToOwnDomain(defaults)) return false;
    @synchronized (g_overlayStateGate) {
        return [g_removedKeys containsObject:key];
    }
}

id boxed(NSInteger value) { return @(value); }
id boxed(float value) { return @(value); }
id boxed(double value) { return @(value); }
id boxed(BOOL value) { return @(value); }

// What setURL:forKey: stores: the path for a file URL, abbreviated, else an archive.
id storedFormOfURL(NSURL *url) {
    NSURL *absolute = url.absoluteURL;
    if (absolute.isFileURL) return absolute.path.stringByAbbreviatingWithTildeInPath;
    return [NSKeyedArchiver archivedDataWithRootObject:absolute requiringSecureCoding:NO error:nil];
}

void splSetObject(NSUserDefaults *self, SEL cmd, id value, NSString *key) {
    if (writesToOwnDomain(self)) divertSet(key, value);
    else callOriginal(g_setObject, self, cmd, value, key);
}

void splSetValue(NSUserDefaults *self, SEL cmd, id value, NSString *key) {
    if (writesToOwnDomain(self)) divertSet(key, value);
    else callOriginal(g_setValue, self, cmd, value, key);
}

template <IMP *Original, typename T>
void splSetScalar(NSUserDefaults *self, SEL cmd, T value, NSString *key) {
    if (writesToOwnDomain(self)) divertSet(key, boxed(value));
    else callOriginal(*Original, self, cmd, value, key);
}

void splSetURL(NSUserDefaults *self, SEL cmd, NSURL *url, NSString *key) {
    if (writesToOwnDomain(self)) divertSet(key, url ? storedFormOfURL(url) : nil);
    else callOriginal(g_setURL, self, cmd, url, key);
}

void splRemoveObject(NSUserDefaults *self, SEL cmd, NSString *key) {
    if (writesToOwnDomain(self)) divertRemove(key);
    else callOriginal(g_removeObject, self, cmd, key);
}

void splSetObjectInDomain(NSUserDefaults *self, SEL cmd, id value, NSString *key, NSString *domain) {
    if (isThisAppsDomain((__bridge CFStringRef)domain)) divertSet(key, value);
    else callOriginal(g_setObjectInDomain, self, cmd, value, key, domain);
}

void splRemoveObjectInDomain(NSUserDefaults *self, SEL cmd, NSString *key, NSString *domain) {
    if (isThisAppsDomain((__bridge CFStringRef)domain)) divertRemove(key);
    else callOriginal(g_removeObjectInDomain, self, cmd, key, domain);
}

// A whole-domain write to this app's domain is dropped and logged, and reads don't see it.
// Neither the host nor a component the sandbox clones calls these, so what they would mean
// over earlier diverted writes isn't modelled.
void splSetPersistentDomain(NSUserDefaults *self, SEL cmd, NSDictionary *domain, NSString *name) {
    if (isThisAppsDomain((__bridge CFStringRef)name)) recordDiverted("dropped", NSStringFromSelector(cmd));
    else callOriginal(g_setPersistentDomain, self, cmd, domain, name);
}

void splRemovePersistentDomain(NSUserDefaults *self, SEL cmd, NSString *name) {
    if (isThisAppsDomain((__bridge CFStringRef)name)) recordDiverted("dropped", NSStringFromSelector(cmd));
    else callOriginal(g_removePersistentDomain, self, cmd, name);
}

// Reads only matter for a removed key. These four are the ones to cover: the other typed
// getters and valueForKey: go through objectForKey: by message send, and boolForKey:,
// integerForKey: and dictionaryRepresentation don't. persistentDomainForName: is left alone,
// and keeps answering what's on disk.
id splObjectForKey(NSUserDefaults *self, SEL cmd, NSString *key) {
    if (isMarkedRemoved(self, key)) return nil;
    return callOriginal<id>(g_objectForKey, self, cmd, key);
}

BOOL splBoolForKey(NSUserDefaults *self, SEL cmd, NSString *key) {
    if (isMarkedRemoved(self, key)) return NO;
    return callOriginal<BOOL>(g_boolForKey, self, cmd, key);
}

NSInteger splIntegerForKey(NSUserDefaults *self, SEL cmd, NSString *key) {
    if (isMarkedRemoved(self, key)) return 0;
    return callOriginal<NSInteger>(g_integerForKey, self, cmd, key);
}

NSDictionary *splDictionaryRepresentation(NSUserDefaults *self, SEL cmd) {
    NSDictionary *all = callOriginal<id>(g_dictionaryRepresentation, self, cmd);
    if (g_removedCount.load(std::memory_order_relaxed) == 0 || !writesToOwnDomain(self)) return all;
    NSMutableDictionary *visible = [all mutableCopy];
    @synchronized (g_overlayStateGate) {
        [visible removeObjectsForKeys:g_removedKeys.allObjects];
    }
    return visible;
}

// Whether the argument domain really is read first here, on a key no one else uses.
bool overlayReadsBack() {
    @try {
        NSString *key = @"spl_probe_overlay_check";
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        @synchronized (g_overlayWriteGate) {  // the replacements are live by now
            setInArgumentDomain(defaults, key, @YES);
            const bool seen = [[defaults objectForKey:key] isEqual:@YES];
            setInArgumentDomain(defaults, key, nil);
            return seen && [defaults objectForKey:key] == nil;
        }
    } @catch (NSException *) {
        return false;
    }
}

// Only a method NSUserDefaults has itself: replacing an inherited one would change NSObject.
Method ownMethod(Class cls, SEL selector) {
    unsigned count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method found = nullptr;
    for (unsigned i = 0; i < count && !found; i++) {
        if (method_getName(methods[i]) == selector) found = methods[i];
    }
    free(methods);
    return found;
}

void installPrefsOverlay() {
    @autoreleasepool {
        g_overlayInstalledAt = nowNs();
        g_overlayDomain = NSBundle.mainBundle.bundleIdentifier;
        g_overlayWriteGate = [NSObject new];
        g_overlayStateGate = [NSObject new];
        g_removedKeys = [NSMutableSet set];
        g_divertedLog = new std::vector<DivertedWrite>();
        g_overlayStatus = new std::vector<std::string>();

        const SEL nameSelector = sel_registerName("_identifier");
        if ([NSUserDefaults instancesRespondToSelector:nameSelector]) g_instanceNameSelector = nameSelector;

        const struct {
            const char *name;
            IMP replacement;
            IMP *original;
        } swizzles[] = {
            {"setObject:forKey:", (IMP)splSetObject, &g_setObject},
            {"setValue:forKey:", (IMP)splSetValue, &g_setValue},
            {"setInteger:forKey:", (IMP)splSetScalar<&g_setInteger, NSInteger>, &g_setInteger},
            {"setLong:forKey:", (IMP)splSetScalar<&g_setLong, NSInteger>, &g_setLong},
            {"setFloat:forKey:", (IMP)splSetScalar<&g_setFloat, float>, &g_setFloat},
            {"setDouble:forKey:", (IMP)splSetScalar<&g_setDouble, double>, &g_setDouble},
            {"setBool:forKey:", (IMP)splSetScalar<&g_setBool, BOOL>, &g_setBool},
            {"setURL:forKey:", (IMP)splSetURL, &g_setURL},
            {"removeObjectForKey:", (IMP)splRemoveObject, &g_removeObject},
            {"setObject:forKey:inDomain:", (IMP)splSetObjectInDomain, &g_setObjectInDomain},
            {"removeObjectForKey:inDomain:", (IMP)splRemoveObjectInDomain, &g_removeObjectInDomain},
            {"setPersistentDomain:forName:", (IMP)splSetPersistentDomain, &g_setPersistentDomain},
            {"removePersistentDomainForName:", (IMP)splRemovePersistentDomain, &g_removePersistentDomain},
            {"objectForKey:", (IMP)splObjectForKey, &g_objectForKey},
            {"boolForKey:", (IMP)splBoolForKey, &g_boolForKey},
            {"integerForKey:", (IMP)splIntegerForKey, &g_integerForKey},
            {"dictionaryRepresentation", (IMP)splDictionaryRepresentation, &g_dictionaryRepresentation},
        };
        const Class cls = [NSUserDefaults class];
        int replaced = 0;
        for (const auto &swizzle : swizzles) {
            const Method method = ownMethod(cls, sel_registerName(swizzle.name));
            if (!method) {
                g_overlayStatus->push_back(std::string("not_swizzled selector=") + swizzle.name);
                continue;
            }
            *swizzle.original = method_getImplementation(method);
            method_setImplementation(method, swizzle.replacement);
            replaced++;
        }

        const int total = (int)(sizeof(swizzles) / sizeof(swizzles[0]));
        const bool readsBack = overlayReadsBack();
        std::string status = replaced == total && readsBack ? "installed" : "failed";
        status += std::string(" domain=") + (g_overlayDomain.UTF8String ?: "unknown");
        status += " selectors=" + std::to_string(replaced) + "/" + std::to_string(total);
        status += std::string(" read_back=") + (readsBack ? "ok" : "failed");
        status += std::string(" instance_names=") + (g_instanceNameSelector ? "ok" : "unavailable");
        g_overlayStatus->insert(g_overlayStatus->begin(), status);
    }
}

// What the installer found. Once, as the events file opens.
void writeOverlayStatus(FILE *file) {
    for (const std::string &line : *g_overlayStatus) {
        fprintf(file, "# prefs_overlay\t%llu\t%s\n", g_overlayInstalledAt, line.c_str());
    }
}

// Key names only: values can be personal.
void drainDivertedWrites(FILE *file) {
    std::vector<DivertedWrite> pending;
    @synchronized (g_overlayStateGate) {
        pending.swap(*g_divertedLog);
    }
    if (pending.empty()) return;
    for (const DivertedWrite &write : pending) {
        fprintf(file, "# prefs_diverted\t%llu\t%s\t%s\n", write.t, write.op, write.key.c_str());
    }
    fflush(file);
}

void writeOverlayTotal(FILE *file) {
    fprintf(file, "# prefs_overlay\t%llu\ttotal diverted=%llu marked_removed=%zu\n", nowNs(),
            g_divertedTotal.load(std::memory_order_relaxed), g_removedCount.load(std::memory_order_relaxed));
    fflush(file);
}

// --- The gap before the first draw (N3). ---
//
// About 100 ms pass between loadView and the panel's first draw, whatever the playlist, the launch kind or
// the load, and about 8-16 ms of that is ours (D62). This says where the rest goes, in the ring, with no file
// work, from the constructor to the first draw with the window visible:
//
// - Two observers on the main runloop. One runs before anything else at every activity, the other after
//   everything else at BeforeWaiting and Exit. So between a pass's two BeforeWaiting marks are the observers
//   that commit and display, and from the last of them to the next AfterWaiting the main thread sleeps.
// - The NSWindow calls that order, lay out and display, wrapped. A wrapper always calls its original, with what
//   it was given, and only says when it went in and came out. Only the outermost of a span marks:
//   makeKeyAndOrderFront: can call orderWindow:relativeTo:, and the report pairs a begin with the next end.
//
// At that first draw the observers go away and each wrapper is down to one relaxed load, so a later trial's
// window has none of it. win_note isn't part of that: a window changing is rare, and may matter later too.

std::atomic<bool> g_gapWatch{false};
CFRunLoopObserverRef g_runLoopFirst = nullptr;  // main thread
CFRunLoopObserverRef g_runLoopLast = nullptr;
uint32_t g_runLoopMarks = 0;
uint64_t g_gapWatchInstalledAt = 0;
std::string *g_gapWatchStatus = nullptr;  // never freed, as g_overlayStatus

IMP g_makeKeyAndOrderFront, g_orderWindow, g_setFrameDisplay, g_layoutIfNeeded, g_display, g_displayIfNeeded;
int g_orderDepth = 0;  // main thread, as is everything a wrapper marks
int g_layoutDepth = 0;
int g_displayDepth = 0;

// Main thread. Fine from inside an observer's or a draw's callout: a runloop walks a copy of its observers, and
// skips any that's no longer valid.
void stopGapWatch() {
    g_gapWatch.store(false, std::memory_order_relaxed);
    if (g_runLoopFirst) {
        CFRunLoopObserverInvalidate(g_runLoopFirst);
        CFRelease(g_runLoopFirst);
        g_runLoopFirst = nullptr;
    }
    if (g_runLoopLast) {
        CFRunLoopObserverInvalidate(g_runLoopLast);
        CFRelease(g_runLoopLast);
        g_runLoopLast = nullptr;
    }
}

void markRunLoop(CFRunLoopActivity activity, RunLoopObserver which) {
    if (!g_gapWatch.load(std::memory_order_relaxed)) return;
    if (++g_runLoopMarks > kGapRunLoopMarks) {
        stopGapWatch();
        return;
    }
    mark(rl, (int32_t)activity, which);
}

void onRunLoopFirst(CFRunLoopObserverRef, CFRunLoopActivity activity, void *) {
    markRunLoop(activity, observer_first);
}

void onRunLoopLast(CFRunLoopObserverRef, CFRunLoopActivity activity, void *) {
    markRunLoop(activity, observer_last);
}

// One wrapped call. A span that began ends, even if the first draw has stopped the watch inside it. The
// window's number comes from the end, as a window has none until it's first ordered in.
class GapCall {
public:
    GapCall(int &depth, uint16_t begin, uint16_t end, WindowCall call, NSWindow *window) {
        if (!g_gapWatch.load(std::memory_order_relaxed) || !pthread_main_np()) return;
        m_depth = &depth;
        if (depth++ > 0) return;
        m_end = end;
        m_call = call;
        m_window = window;
        mark(begin);
    }
    ~GapCall() {
        if (m_depth && --*m_depth == 0) mark(m_end, m_call, (int32_t)m_window.windowNumber);
    }
    GapCall(const GapCall &) = delete;
    GapCall &operator=(const GapCall &) = delete;

private:
    int *m_depth = nullptr;
    uint16_t m_end = 0;
    int32_t m_call = 0;
    NSWindow *m_window = nil;
};

void splMakeKeyAndOrderFront(NSWindow *self, SEL cmd, id sender) {
    GapCall call(g_orderDepth, win_order_b, win_order_e, call_make_key_and_order_front, self);
    callOriginal(g_makeKeyAndOrderFront, self, cmd, sender);
}

void splOrderWindow(NSWindow *self, SEL cmd, NSWindowOrderingMode place, NSInteger otherWindow) {
    GapCall call(g_orderDepth, win_order_b, win_order_e, call_order_window, self);
    callOriginal(g_orderWindow, self, cmd, place, otherWindow);
}

void splSetFrameDisplay(NSWindow *self, SEL cmd, NSRect frame, BOOL display) {
    GapCall call(g_layoutDepth, win_layout_b, win_layout_e, call_set_frame, self);
    callOriginal(g_setFrameDisplay, self, cmd, frame, display);
}

void splLayoutIfNeeded(NSWindow *self, SEL cmd) {
    GapCall call(g_layoutDepth, win_layout_b, win_layout_e, call_layout_if_needed, self);
    callOriginal(g_layoutIfNeeded, self, cmd);
}

void splDisplay(NSWindow *self, SEL cmd) {
    GapCall call(g_displayDepth, win_display_b, win_display_e, call_display, self);
    callOriginal(g_display, self, cmd);
}

void splDisplayIfNeeded(NSWindow *self, SEL cmd) {
    GapCall call(g_displayDepth, win_display_b, win_display_e, call_display_if_needed, self);
    callOriginal(g_displayIfNeeded, self, cmd);
}

// From queue:nil, so on the thread that posts, which for these is main.
void watchWindowNotes() {
    const struct {
        NSNotificationName name;
        WindowNote what;
    } notes[] = {
        {NSWindowDidChangeOcclusionStateNotification, window_occlusion},
        {NSWindowDidChangeScreenNotification, window_screen},
        {NSWindowDidChangeBackingPropertiesNotification, window_backing},
    };
    for (const auto &entry : notes) {
        const WindowNote what = entry.what;
        [NSNotificationCenter.defaultCenter addObserverForName:entry.name object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSWindow *window = notification.object;
            const int32_t detail = what == window_occlusion ? (int32_t)window.occlusionState
                                   : what == window_backing ? (int32_t)lround(window.backingScaleFactor * 100.0)
                                                            : 0;
            SPL_MARK(win_note, what, (int32_t)window.windowNumber, detail);
        }];
    }
}

// In the constructor, after comp_loaded. objc_getClass, as [NSWindow class] would run its +initialize now.
void installGapWatch() {
    @autoreleasepool {
        g_gapWatchInstalledAt = nowNs();
        const struct {
            const char *name;
            IMP replacement;
            IMP *original;
        } wrappers[] = {
            {"makeKeyAndOrderFront:", (IMP)splMakeKeyAndOrderFront, &g_makeKeyAndOrderFront},
            {"orderWindow:relativeTo:", (IMP)splOrderWindow, &g_orderWindow},
            {"setFrame:display:", (IMP)splSetFrameDisplay, &g_setFrameDisplay},
            {"layoutIfNeeded", (IMP)splLayoutIfNeeded, &g_layoutIfNeeded},
            {"display", (IMP)splDisplay, &g_display},
            {"displayIfNeeded", (IMP)splDisplayIfNeeded, &g_displayIfNeeded},
        };
        const Class cls = objc_getClass("NSWindow");
        const int total = (int)(sizeof(wrappers) / sizeof(wrappers[0]));
        int replaced = 0;
        std::string missing;
        for (const auto &wrapper : wrappers) {
            const Method method = cls ? ownMethod(cls, sel_registerName(wrapper.name)) : nullptr;
            if (!method) {
                missing += std::string(" not_swizzled=") + wrapper.name;
                continue;
            }
            *wrapper.original = method_getImplementation(method);
            method_setImplementation(method, wrapper.replacement);
            replaced++;
        }

        g_gapWatch.store(true, std::memory_order_relaxed);
        g_runLoopFirst = CFRunLoopObserverCreate(kCFAllocatorDefault, kCFRunLoopAllActivities, true, LONG_MIN, onRunLoopFirst, nullptr);
        g_runLoopLast = CFRunLoopObserverCreate(kCFAllocatorDefault, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, LONG_MAX, onRunLoopLast, nullptr);
        const CFRunLoopRef mainLoop = CFRunLoopGetMain();
        CFRunLoopAddObserver(mainLoop, g_runLoopFirst, kCFRunLoopCommonModes);
        CFRunLoopAddObserver(mainLoop, g_runLoopLast, kCFRunLoopCommonModes);
        watchWindowNotes();

        const uint64_t tookNs = nowNs() - g_gapWatchInstalledAt;
        g_gapWatchStatus = new std::string(replaced == total ? "installed" : "failed");
        *g_gapWatchStatus += " selectors=" + std::to_string(replaced) + "/" + std::to_string(total);
        *g_gapWatchStatus += " install_us=" + std::to_string(tookNs / NSEC_PER_USEC) + missing;
    }
}

void writeGapWatchStatus(FILE *file) {
    fprintf(file, "# gap_watch\t%llu\t%s\n", g_gapWatchInstalledAt, g_gapWatchStatus->c_str());
}

// --- The interlock. ---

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
        stopGapWatch();
        writeRefusal(outDir, refusal, sandbox, profile, home);
        FB2K_console_formatter() << "[SimPlaylist probe] Refused: " << refusal;
        return;
    }

    fprintf(g_events, "# spl_probe\t1\n# pid\t%d\n# plan\t%s\n# sandbox\t%s\n# profile\t%s\n# home\t%s\n# ring_entries\t%llu\n",
            getpid(), g_planPath, sandbox.c_str(), profile.c_str(), home.c_str(), kRingEntries);
    fprintf(g_events, "t_ns\tevent\tthread\ta\tb\tc\n");
    writeOverlayStatus(g_events);
    writeGapWatchStatus(g_events);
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

void writeNote(const char *tag, uint64_t t, const char *format, va_list args) {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;
    fprintf(g_events, "# %s\t%llu\t", tag, t);
    vfprintf(g_events, format, args);
    fputc('\n', g_events);
    fflush(g_events);
}

// One "# <tag>\t<t_ns>\t<text>" line, written at once. Main queue, and only once the
// interlock has passed.
__attribute__((format(printf, 2, 3))) void note(const char *tag, const char *format, ...) {
    va_list args;
    va_start(args, format);
    writeNote(tag, nowNs(), format, args);
    va_end(args);
}

// The same with a time taken earlier, for a line that can't be written when it happens.
__attribute__((format(printf, 3, 4))) void noteAt(const char *tag, uint64_t t, const char *format, ...) {
    va_list args;
    va_start(args, format);
    writeNote(tag, t, format, args);
    va_end(args);
}

void afterMs(int64_t ms, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), block);
}

// --- The first draw's note: the stack, the runloop mode and the screen. ---
//
// Taken inside that draw, after draw_e and draw_r4, so no draw's own time holds it. What it costs the rest is
// capture_ns. Only addresses and references here: a timing trial does no file work and no symbol lookups, so
// the line waits for the next flush.

struct FirstDrawNote {
    bool taken = false;
    bool written = false;
    uint64_t t = 0;
    uint64_t captureNs = 0;
    int frameCount = 0;
    void *frames[kFirstDrawFrames];
    CFStringRef mode = nullptr;
    NSScreen *screen = nil;
    NSWindowOcclusionState occlusion = 0;  // as the draw read it
    bool screenWritten = false;            // its "# screen" line, which writeScreenNotes writes
};
FirstDrawNote g_firstDraw;  // main thread

void takeFirstDrawNote(NSWindow *window, NSWindowOcclusionState occlusion) {
    g_firstDraw.taken = true;
    g_firstDraw.t = nowNs();
    stopGapWatch();
    g_firstDraw.frameCount = backtrace(g_firstDraw.frames, kFirstDrawFrames);
    g_firstDraw.mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain());
    g_firstDraw.screen = window.screen;
    g_firstDraw.occlusion = occlusion;
    g_firstDraw.captureNs = nowNs() - g_firstDraw.t;
}

// One frame, by the image's file name and not its path: a path can hold a name.
std::string describeFrame(void *frame) {
    Dl_info info = {};
    if (!dladdr(frame, &info)) return "?";
    const char *slash = info.dli_fname ? strrchr(info.dli_fname, '/') : nullptr;
    std::string text = slash ? slash + 1 : (info.dli_fname ?: "?");
    text += " ";
    text += info.dli_sname ?: "?";
    return text;
}

// Once, at the first flush after that draw. The fields are what the report goes by. The stack comes after a
// tab, innermost first.
// What AppKit has prepared of the view at the first scroll, for whether it paints past what's in view: a mark
// that's outside the view is only good for what's still not painted. Taken in memory, as a scroll can come
// in a timing trial. Written by the next flush.
struct PreparedNote {
    bool taken = false;
    bool written = false;
    uint64_t t = 0;
    NSRect prepared = NSZeroRect;
    NSRect visible = NSZeroRect;
};
PreparedNote g_preparedNote;  // main thread

void writePreparedNote() {
    if (!g_preparedNote.taken || g_preparedNote.written) return;
    g_preparedNote.written = true;
    const NSRect p = g_preparedNote.prepared;
    const NSRect v = g_preparedNote.visible;
    noteAt("prepared_content", g_preparedNote.t,
           "prepared_x=%.2f prepared_y=%.2f prepared_w=%.2f prepared_h=%.2f visible_x=%.2f visible_y=%.2f visible_w=%.2f visible_h=%.2f",
           p.origin.x, p.origin.y, p.size.width, p.size.height, v.origin.x, v.origin.y, v.size.width, v.size.height);
}

void writeFirstDrawNote() {
    if (!g_firstDraw.taken || g_firstDraw.written) return;
    g_firstDraw.written = true;
    char mode[128] = "none";
    if (g_firstDraw.mode && !CFStringGetCString(g_firstDraw.mode, mode, sizeof(mode), kCFStringEncodingUTF8)) {
        strlcpy(mode, "unknown", sizeof(mode));
    }
    for (char *c = mode; *c; c++) {
        if (isspace((unsigned char)*c)) *c = '_';
    }
    std::string screenText = "screen=none";
    NSScreen *screen = g_firstDraw.screen;
    if (screen) {
        const NSSize size = screen.frame.size;
        const CGDirectDisplayID display = [(NSNumber *)screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        screenText = formatted("screen=%ldx%ld scale=%.2f fps=%ld builtin=%d", (long)size.width, (long)size.height,
                               screen.backingScaleFactor, (long)screen.maximumFramesPerSecond, CGDisplayIsBuiltin(display) ? 1 : 0);
    }
    std::string stack;
    for (int i = 0; i < g_firstDraw.frameCount; i++) {
        if (i > 0) stack += " | ";
        stack += describeFrame(g_firstDraw.frames[i]);
    }
    noteAt("first_draw", g_firstDraw.t, "%s mode=%s capture_ns=%llu\t%s", screenText.c_str(), mode, g_firstDraw.captureNs,
           stack.c_str());
}

// --- The screen, per launch (X1). ---
//
// A draw waits for its screen's next refresh: up to 16.7 ms on a 60 Hz screen, 8.3 on a 120 Hz one. So a first paint's
// number depends on the screen as well as the code: an afternoon run read 15-20 ms higher than the morning's, an old build
// with it, after a 6K screen had become the main one (D121). Each launch notes its screen twice, as "# screen":
//
// - when=start, at the plan's start: the screen with the menu bar, screens[0], which is where a window opens when its
//   saved place doesn't put it elsewhere, and where the sandbox's opened in D121. There's no panel window to ask yet, as
//   on_init comes before instantiate (D19), so window=none.
// - when=first_draw, at the first draw with the window visible: the screen the panel's window is on, and that draw's
//   occlusion, as draw_r3 has it.
//
// Only the NSScreen is kept at those moments. Its name and numbers are read, and the lines written, at the next flush,
// between trials, as the first draw's note is. No library data: a screen's name, its display number, whether it's built
// in, its backing scale, its top refresh rate (maximumFramesPerSecond) and its size in points.

struct StartScreenNote {
    bool taken = false;
    bool written = false;
    uint64_t t = 0;
    NSScreen *screen = nil;
    NSUInteger screens = 0;
};
StartScreenNote g_startScreen;  // main thread

void takeStartScreenNote() {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    g_startScreen.taken = true;
    g_startScreen.t = nowNs();
    g_startScreen.screen = screens.firstObject;
    g_startScreen.screens = screens.count;
}

// A screen's fields. The name keeps its letters, UTF-8 included, with a space, '=' or a control character as '_', since a
// line's fields split on spaces and on their first '='.
std::string screenFields(NSScreen *screen) {
    if (!screen) return "name=none display=0 builtin=0 scale=0.00 fps=0 w=0 h=0";
    std::string name = screen.localizedName.UTF8String ?: "";
    if (name.empty()) name = "unnamed";
    for (char &c : name) {
        if ((unsigned char)c <= ' ' || c == '=' || c == 0x7f) c = '_';
    }
    const CGDirectDisplayID display = [(NSNumber *)screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    const NSSize size = screen.frame.size;
    return "name=" + name +
           formatted(" display=%u builtin=%d scale=%.2f fps=%ld w=%ld h=%ld", display, CGDisplayIsBuiltin(display) ? 1 : 0,
                     screen.backingScaleFactor, (long)screen.maximumFramesPerSecond, (long)size.width, (long)size.height);
}

// Each once, at the first flush that has it.
void writeScreenNotes() {
    if (g_startScreen.taken && !g_startScreen.written) {
        g_startScreen.written = true;
        noteAt("screen", g_startScreen.t, "when=start window=none %s screens=%lu", screenFields(g_startScreen.screen).c_str(),
               (unsigned long)g_startScreen.screens);
    }
    if (g_firstDraw.taken && !g_firstDraw.screenWritten) {
        g_firstDraw.screenWritten = true;
        const NSWindowOcclusionState occlusion = g_firstDraw.occlusion;
        noteAt("screen", g_firstDraw.t, "when=first_draw window=panel %s screens=%lu occluded=%d occlusion=%lu visible=1",
               screenFields(g_firstDraw.screen).c_str(), (unsigned long)NSScreen.screens.count,
               (occlusion & NSWindowOcclusionStateVisible) ? 0 : 1, (unsigned long)occlusion);
    }
}

// --- The plan's sample_load_view: a launch perturbed on purpose. ---
//
// For what the marks can't say, which is whose code the gap is. /usr/bin/sample stops this process every
// millisecond to read its stacks, so nothing this launch times is worth using: the plan and "# sample" say so,
// and the report leaves the launch out. It's off unless the plan asks. The plan is read at on_init, and with
// no key g_sampleWanted stays false, and mark's one test of it is all that's left of this.
//
// sample takes 90-230 ms to its first stack on a scratch process with AppKit in it, as much as the gap itself or
// more, and over 1.5 s the first time. There's no signal for that first stack, but there is a "Sampling process"
// line before it, so loadView waits for the line and then a few times that long, as nothing here is timed. That
// sleep is in the sample, under loadView, which is what shows the sample started in time.

bool g_sampleWanted = false;     // main thread
uint64_t g_sampleStartNs = 0;    // 0: none started
uint64_t g_sampleAttachNs = 0;   // how long it took to say it had started
bool g_sampleAttached = false;
int g_sampleError = 0;           // posix_spawn's answer, or pipe's
pid_t g_samplePid = 0;
bool g_sampleNoted = false;
std::atomic<bool> g_sampleBack{false};
std::atomic<int> g_sampleStatus{0};

// Whether what comes down fd says it has started, within kSampleAttachWaitNs.
bool waitForSampleLine(int fd) {
    const uint64_t deadline = nowNs() + kSampleAttachWaitNs;
    std::string seen;
    char buffer[256];
    while (true) {
        const uint64_t now = nowNs();
        if (now >= deadline) return false;
        struct pollfd entry = {fd, POLLIN, 0};
        const int ready = poll(&entry, 1, (int)((deadline - now) / NSEC_PER_MSEC) + 1);
        if (ready < 0 && errno == EINTR) continue;
        if (ready <= 0) return false;
        const ssize_t got = read(fd, buffer, sizeof(buffer));
        if (got <= 0) return false;  // it has gone
        seen.append(buffer, (size_t)got);
        if (seen.find("Sampling process") != std::string::npos) return true;
    }
}

// As loadView starts, on main. It inherits only stdin and stdout going nowhere and stderr to here, so it can't
// hold the sandbox's lock or the events file open after this process has gone. The pipe's read end stays
// open until sample has gone, as it writes twice more on its way out.
void startSample() {
    g_sampleWanted = false;
    g_sampleStartNs = nowNs();
    int ends[2] = {-1, -1};
    if (pipe(ends) != 0) {
        g_sampleError = errno;
        return;
    }
    fcntl(ends[0], F_SETFD, FD_CLOEXEC);
    fcntl(ends[1], F_SETFD, FD_CLOEXEC);

    const std::vector<std::string> command = sampleCommand(getpid(), directoryOf(g_planPath));
    std::vector<char *> arguments;
    for (const std::string &argument : command) arguments.push_back(const_cast<char *>(argument.c_str()));
    arguments.push_back(nullptr);

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, ends[1], STDERR_FILENO);
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
    g_sampleError = posix_spawn(&g_samplePid, "/usr/bin/sample", &actions, &attributes, arguments.data(), *_NSGetEnviron());
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    close(ends[1]);
    if (g_sampleError != 0) {
        close(ends[0]);
        return;
    }

    g_sampleAttached = waitForSampleLine(ends[0]);
    g_sampleAttachNs = nowNs() - g_sampleStartNs;
    if (g_sampleAttached) {
        usleep((useconds_t)(std::min(std::max(3 * g_sampleAttachNs, kSampleLeadMinNs), kSampleLeadMaxNs) / NSEC_PER_USEC));
    }
    const pid_t pid = g_samplePid;
    const int readEnd = ends[0];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int status = 0;
        const pid_t waited = waitpid(pid, &status, 0);
        close(readEnd);
        g_sampleStatus.store(waited == pid && WIFEXITED(status) ? WEXITSTATUS(status) : -1, std::memory_order_relaxed);
        g_sampleBack.store(true, std::memory_order_release);
    });
}

void writeSampleNote() {
    if (g_sampleStartNs == 0 || g_sampleNoted) return;
    g_sampleNoted = true;
    noteAt("sample", g_sampleStartNs, "status=%s pid=%d error=%d attached=%d attach_ms=%.1f file=%s", g_sampleError == 0 ? "started" : "failed",
           (int)g_samplePid, g_sampleError, g_sampleAttached ? 1 : 0, (double)g_sampleAttachNs / 1e6, kSampleFile);
}

// At the plan's end: a sample still running would be on top of whatever launch comes next, and its file isn't
// there until it's done. Nothing is timed from here on.
void waitForSampleBack(uint64_t startNs, dispatch_block_t next) {
    if (g_sampleStartNs == 0 || g_sampleError != 0) {
        next();
        return;
    }
    const uint64_t waitedNs = nowNs() - startNs;
    const bool back = g_sampleBack.load(std::memory_order_acquire);
    if (back || waitedNs >= kSampleWaitNs) {
        struct stat info;
        const std::string path = directoryOf(g_planPath) + "/" + kSampleFile;
        const long long bytes = stat(path.c_str(), &info) == 0 ? (long long)info.st_size : -1;
        note("sample", "status=%s exit=%d file_bytes=%lld waited_ms=%llu", back ? "back" : "timeout",
             back ? g_sampleStatus.load(std::memory_order_relaxed) : -1, bytes, waitedNs / NSEC_PER_MSEC);
        next();
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForSampleBack(startNs, next);
    });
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
                frames += formatted("%f, %f, %f, %f;", f.origin.x, f.origin.y, f.size.width, f.size.height);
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

static const size_t kDragChecks = 20;
static const t_size kDragItemsPerPlaylist = 200;

// What the sample reads, and what going through the playlists for it passed over.
struct DragPathList {
    std::vector<std::string> paths;
    std::vector<uint32_t> subsongs;                 // each one's, for the drag source's capture
    std::vector<simplaylist::HostFileStats> stats;  // what the host keeps for each one's file, as a drag start takes it
    // What the drag source built for these tracks, as one drag of them in this order (dragSourceOf): each file's
    // writer, a URL or a promise. Empty for none.
    NSArray<id<NSPasteboardWriting>> *sourceWriters = @[];
    size_t volumes = 0;
    size_t longPlaylists = 0;
    size_t links = 0;  // of the volumes, the links to a share
};

// What lstat says of a folder, not following it, and readlink of a symlink: shareLinkOnPath's look, which asks only
// about folders on a local volume.
spl_probe::PathFolder lookFolder(const std::string &folder) {
    spl_probe::PathFolder seen;
    struct stat info;
    if (lstat(folder.c_str(), &info) != 0) return seen;
    if (S_ISDIR(info.st_mode)) {
        seen.kind = spl_probe::PathFolder::Kind::folder;
    } else if (S_ISLNK(info.st_mode)) {
        char target[PATH_MAX];
        const ssize_t length = readlink(folder.c_str(), target, sizeof(target));
        if (length > 0 && (size_t)length < sizeof(target)) {
            seen.kind = spl_probe::PathFolder::Kind::link;
            seen.target.assign(target, (size_t)length);
        }
    }
    return seen;
}

// A drag start takes a mac-volume:// path's POSIX path from the host's text, with no resolve. A promise asks the
// resolver when it's read, as a mount name in that text can be out of date (D82). This is the one place that asks
// both. On a worker, as the resolver is the way to the volume. It starts no track past 5 s, but one already going
// has no limit: the resolver is asked twice per track and can wait 10 s each on a worker, and the read back's stat
// on a share that has stopped answering doesn't come back. So a hung share holds this trial until the launch's own
// wait ends it.
// The first track of each volume first. A mount name that's out of date belongs to one of the host's volume rows,
// so a volume whose first track gets read has a track with that text in the sample. That doesn't hold for a volume
// past the list's limit, past the deadline, or with no track in the first items of any playlist, and smoke-check
// says when any of those happened (dragSampleCut).
// A file:// track whose path reaches a share through a symlink (shareLinkOnPath), as the base's and the daily profile's
// music paths do since D293, is sampled too, its link counting as its volume. Its text is its path, so text and resolver
// are the same by their making, but the drag source still has to promise it, as the local check stops at the link
// (dragOffer), and the read back, the stats on the share's file and the entity list are as for a mac-volume track. Other
// file:// tracks aren't sampled, though dragOffer promises some of them too: one whose text is off the local volumes (a
// share's mount path in the track's own text) and a local one its check can't answer for (a folder it can't search, an I/O
// error, a symlink that stays local). The sample is for the tracks the base and the daily profile keep on the share, which
// reach it through the link since D293 (by mac-volume:// before): a mount path in the text is how neither does, and a local
// track the check can't answer for has no share behind it for the read back and the stats to look at.
DragPathList dragPathsToSample() {
    DragPathList list;
    std::vector<std::string> &paths = list.paths;
    std::vector<uint32_t> &subsongs = list.subsongs;
    std::vector<simplaylist::HostFileStats> &stats = list.stats;
    std::vector<std::string> rest;
    std::vector<uint32_t> restSubsongs;
    std::vector<simplaylist::HostFileStats> restStats;
    std::set<std::string> volumes;
    // Each folder asked once: the playlists' tracks share most of theirs.
    const std::vector<simplaylist::MountedVolume> mounts = simplaylist::mountedVolumes();
    std::map<std::string, spl_probe::PathFolder> folders;
    const auto look = [&folders](const std::string &folder) {
        auto found = folders.find(folder);
        if (found == folders.end()) found = folders.emplace(folder, lookFolder(folder)).first;
        return found->second;
    };
    auto manager = playlist_manager::get();
    const t_size playlists = manager->get_playlist_count();
    for (t_size p = 0; p < playlists; p++) {
        const t_size count = manager->playlist_get_item_count(p);
        if (count > kDragItemsPerPlaylist) list.longPlaylists++;
        const t_size items = pfc::min_t<t_size>(count, kDragItemsPerPlaylist);
        for (t_size i = 0; i < items; i++) {
            metadb_handle_ptr handle;
            if (!manager->playlist_get_item_handle(handle, p, i)) continue;
            const char *path = handle->get_path();
            // A volume's id, or a link's path behind a mark no id has.
            std::string volume;
            if (strncmp(path, "mac-volume://", 13) == 0) {
                const char *guid = path + 13;
                const char *slash = strchr(guid, '/');
                volume = slash ? std::string(guid, (size_t)(slash - guid)) : std::string(guid);
            } else if (strncmp(path, "file://", 7) == 0) {
                pfc::string8 native;
                if (!foobar2000_io::extract_native_path(path, native)) continue;
                const std::optional<spl_probe::ShareLink> link = spl_probe::shareLinkOnPath(native.c_str(), mounts, look);
                if (!link) continue;
                volume = "link " + link->link;
            } else {
                continue;
            }
            const t_filestats seen = handle->get_filestats();
            if (volumes.insert(volume).second) {
                if (volume.compare(0, 5, "link ") == 0) list.links++;
                paths.push_back(path);
                subsongs.push_back(handle->get_subsong_index());
                stats.push_back({seen.m_size, seen.m_timestamp});
            } else if (rest.size() < kDragChecks) {
                rest.push_back(path);
                restSubsongs.push_back(handle->get_subsong_index());
                restStats.push_back({seen.m_size, seen.m_timestamp});
            }
        }
    }
    list.volumes = volumes.size();
    paths.insert(paths.end(), rest.begin(), rest.end());
    subsongs.insert(subsongs.end(), restSubsongs.begin(), restSubsongs.end());
    stats.insert(stats.end(), restStats.begin(), restStats.end());
    if (paths.size() > kDragChecks) {
        paths.resize(kDragChecks);
        subsongs.resize(kDragChecks);
        stats.resize(kDragChecks);
    }
    return list;
}

// What the drag source the app builds a drag with (DragSourceBuilder.h) builds for these tracks, as one drag of them in
// this order: the writers a drag start puts on its pasteboard, the entity list and the capture. So the read back takes the
// promises the app makes, with the path and stats the builder pairs for each track, not a pairing of the sample's own. The
// capture holds the playlists' own handles, made again from the tracks' locations, as the metadb keeps one a location: a
// panel's commands capture only from the playlist on screen while it's the active one, and the sample takes tracks
// from every playlist. On main, as a drag start: nothing here reads a file, as a mac-volume path is always promised, a
// link track's local check stops at its link, and a remote one has no file. The capture's handles go with the source, on
// main. nil with no track.
SimPlaylistDragSource *dragSourceOf(const std::vector<std::string> &paths, const std::vector<uint32_t> &subsongs) {
    if (paths.empty()) return nil;
    simplaylist::SdkPlaylistHost host;
    simplaylist::DragCapture capture;
    capture.tracks = host.tracksFromLocations(paths, subsongs);
    if (!capture.tracks || capture.tracks->count() == 0) return nil;
    const size_t count = capture.tracks->count();
    for (size_t i = 0; i < count; i++) capture.indices.push_back(i);
    SimPlaylistDragCapture *box = [[SimPlaylistDragCapture alloc] initWithCapture:std::move(capture)];
    // No playlist and no ref: the payload's, which the sample doesn't read. No console line.
    return simplaylist::buildDragSource([NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, count)], box, -1, nil, true,
                                        false);
}

// What readBackDragEntities found.
struct DragEntitiesBack {
    size_t captured = 0;     // the capture's tracks
    size_t read = 0;         // locations read back
    size_t same = 0;         // of those, the ones with the capture's location and subsong at their place
    bool allLocal = false;   // the reader's allLocal
    const char *first = "none";  // the item: item_promise, item_url, pasteboard_item or none
};

// W10 (D219, K5): what a drag's one item carries as the JL entity list, read back as another component's drop reads it:
// the item's kEntities value (the writer's own pasteboardPropertyListForType:, or the plain item's), on a pasteboard of its
// own through jl_pb::readEntities, against the capture's tracks, place by place. The value goes onto a fresh item rather
// than the drag's item being written, so no file URL is written and no promise read: nothing here reaches a file. On main.
DragEntitiesBack readBackDragEntities(id<NSPasteboardWriting> firstItem, id capture) {
    DragEntitiesBack back;
    id value = nil;
    if ([(NSObject *)firstItem isKindOfClass:[SimPlaylistDragItem class]]) {
        SimPlaylistDragItem *item = (SimPlaylistDragItem *)firstItem;
        back.first = item.promisesFileURL ? "item_promise" : "item_url";
        value = [item pasteboardPropertyListForType:jl_pb::kEntities];
    } else if ([(NSObject *)firstItem isKindOfClass:[NSPasteboardItem class]]) {
        back.first = "pasteboard_item";
        value = [(NSPasteboardItem *)firstItem propertyListForType:jl_pb::kEntities];
    }
    std::vector<std::pair<std::string, uint32_t>> captured;
    if ([capture isKindOfClass:[SimPlaylistDragCapture class]]) {
        const simplaylist::DragCapture &held = [(SimPlaylistDragCapture *)capture capture];
        if (held.tracks) {
            const metadb_handle_list &handles = simplaylist::handlesOf(*held.tracks);
            for (t_size i = 0; i < handles.get_count(); i++) {
                captured.emplace_back(handles[i]->get_path(), handles[i]->get_subsong_index());
            }
        }
    }
    back.captured = captured.size();
    if (!value) return back;
    NSPasteboardItem *fresh = [[NSPasteboardItem alloc] init];
    if (![fresh setPropertyList:value forType:jl_pb::kEntities]) return back;
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    if ([board writeObjects:@[fresh]]) {
        const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(board);
        if (drop) {
            back.read = drop->locations.count;
            back.allLocal = drop->allLocal;
            for (size_t i = 0; i < back.read && i < captured.size(); i++) {
                const char *location = drop->locations[i].UTF8String;
                if (location && captured[i].first == location && captured[i].second == drop->subsongs[i].unsignedIntValue) {
                    back.same++;
                }
            }
        }
    }
    [board releaseGlobally];
    return back;
}

// The smoke line for a drag source's entity list, read back in process (readBackDragEntities) from the drag's one item as
// -[SimPlaylistView buildDragStart:] makes it. With no source, nothing captured.
void noteDragEntities(const char *key, SimPlaylistDragSource *source) {
    DragEntitiesBack back;
    if (source) {
        id<NSPasteboardWriting> first = [SimPlaylistDragItem firstItemForWriters:source.fileWriters
                                                                    internalData:source.internalData
                                                                   entitiesPlist:source.entitiesPlist
                                                                           reads:source.reads];
        back = readBackDragEntities(first, source.capture);
    }
    note("smoke", "%s=%zu of %zu the same, in order, %zu read back, first %s, local %d", key, back.same, back.captured, back.read,
         back.first, back.allLocal ? 1 : 0);
}

// K5's scratch list: remote tracks, whose drag has no file to offer, so the entity list goes on the plain item. Handles
// made from these locations alone, in no playlist; nothing is looked up for them.
const char *const kDragRemoteLocations[] = {"tidal://track/3", "tidal://track/1", "tidal://track/2"};

SimPlaylistDragSource *remoteDragSource() {
    const std::vector<std::string> remote(std::begin(kDragRemoteLocations), std::end(kDragRemoteLocations));
    return dragSourceOf(remote, std::vector<uint32_t>(remote.size(), 0));
}

struct DragPathSample {
    spl_probe::DragSampleCounts counts;
    // Of the list's tracks, those through a link to a share, and of its volumes, the links (P9-DS).
    size_t linkTracks = 0;
    size_t links = 0;
    int checked = 0;
    int same = 0;
    int unresolved = 0;
    int unresolvedReadText = 0;
    int promises = 0;
    int promisesSame = 0;
    // Of the tracks the resolver answered for, whether the file it names has the stats the drag source's promise for the
    // track carries: what a read with no answer would go by, here where the right file is known. None from the host is
    // no match.
    int statsMatch = 0;
    int statsNone = 0;
    // Of the tracks with a text path, which the drag source has to promise, how many it did. And of the tracks the
    // resolver answered for whose file has the host's stats for the track, how many promises carry other stats.
    int sourceDue = 0;
    int sourcePromised = 0;
    int sourceStatsOff = 0;
    std::string firstDifference;
    std::string firstPromiseDifference;
    std::string firstStatsDifference;
};

// How the file at a path differs from the host's stats, with no path in it: its size against the host's, and its time
// from the host's. A clock that's off by a constant says the units are wrong; a few files off, that they changed since.
std::string statsDifference(const char *path, const simplaylist::HostFileStats &seen) {
    struct stat info;
    if (stat(path, &info) != 0) return std::string("no stat: ") + strerror(errno);
    if (!S_ISREG(info.st_mode)) return "not a file";
    const __int128 fileTime = (__int128)info.st_mtimespec.tv_sec * simplaylist::kHostTimeSecond +
                              info.st_mtimespec.tv_nsec / 100 + simplaylist::kHostTimeAtUnixEpoch;
    const double seconds = (double)(fileTime - (__int128)seen.timestamp) / (double)simplaylist::kHostTimeSecond;
    return formatted("size %llu against the host's %llu, time %+.3f s from the host's", (unsigned long long)info.st_size,
                     (unsigned long long)seen.size, seconds);
}

// As a reader has it: NSURL can change a name's Unicode form on the way in.
NSString *pathThroughURL(const char *path) {
    NSString *string = [NSString stringWithUTF8String:path];
    return string ? [NSURL fileURLWithPath:string isDirectory:NO].path : nil;
}

// The drag source's promise for the track with this host path and text path, from writers at next on, which it moves
// past what it takes. The writers are in the tracks' order, one at most a track, and a track whose paths have no UTF-8
// form has none (DragSourceBuilder.mm), so a writer for another file is left for a later track. A writer for this file
// that isn't a promise is taken and gives none: a mac-volume path is always promised (dragOfferForTrack), and so is a
// sampled file:// track, as its local check stops at its link (dragOffer).
SimPlaylistDragItem *takeSourcePromise(NSArray<id<NSPasteboardWriting>> *writers, NSUInteger &next,
                                       const std::string &hostPath, const char *textPath, DragPathSample &sample) {
    NSString *host = [NSString stringWithUTF8String:hostPath.c_str()];
    NSString *text = [NSString stringWithUTF8String:textPath];
    if (!host || !text) return nil;
    sample.sourceDue++;
    if (next >= writers.count) return nil;
    id<NSPasteboardWriting> writer = writers[next];
    SimPlaylistDragItem *item = [(id)writer isKindOfClass:[SimPlaylistDragItem class]] ? (SimPlaylistDragItem *)writer : nil;
    NSURL *url = item ? item.fileURL : [(id)writer isKindOfClass:[NSURL class]] ? (NSURL *)writer : nil;
    if (![url.path isEqualToString:[NSURL fileURLWithPath:text isDirectory:NO].path]) return nil;
    next++;
    if (!item.promisesFileURL) return nil;
    sample.sourcePromised++;
    return item;
}

// What a reader gets for a drag's promise, through a pasteboard. Off main AppKit asks the writer on this
// thread, so nothing here waits for main, and logs "synchronous promise fulfillment requested from a
// background thread" for each read. A drag's reader is on main, where the same code runs with less time: the
// resolver gives up after 1 s there and up to 10 s here, and a drag can stop asking (SimPlaylistDragReads), which
// this has none of. So an answer here that takes over 1 s isn't one a drag would get, and that drag has the text path
// if its file has the host's stats for the track, and no URL if not. nil for no URL.
NSString *promiseReadBack(NSPasteboard *board, SimPlaylistDragItem *promise) {
    [board clearContents];
    // With no drag's reads, as the sample's about what each track's read gives: with the drag's, one track with no
    // answer would stop the rest asking. Nothing here limits how long a read takes: the sample's 5 s only stops another
    // track starting (dragPathsToSample).
    promise.reads = nil;
    if (![board writeObjects:@[promise]]) return nil;
    NSURL *read = [board readObjectsForClasses:@[[NSURL class]] options:nil].firstObject;
    return read.path;
}

// Whether the file at path has these stats, through a URL as a promise's read has the text path: textIsTheTrack's
// check (SimPlaylistDragItem.h). A promise's own block goes by the stats it carries.
bool fileHasStats(BOOL (^textIsTheTrack)(NSURL *), const char *path) {
    NSString *string = [NSString stringWithUTF8String:path];
    return string && textIsTheTrack && textIsTheTrack([NSURL fileURLWithPath:string isDirectory:NO]);
}

// One track of the sample, on the worker: its text path against the resolver, and what the drag source's promise for it
// gives a reader. seen is what the host keeps for its file, as the sample took it; writers and next as for
// takeSourcePromise.
void sampleDragTrack(DragPathSample &sample, const std::string &path, const simplaylist::HostFileStats &seen,
                     NSArray<id<NSPasteboardWriting>> *writers, NSUInteger &next, NSPasteboard *board,
                     filesystem::ptr &reuse) {
    sample.checked++;
    pfc::string8 fromText;
    pfc::string8 resolved;
    const bool hasText = simplaylist::dragNativePath(path.c_str(), fromText, reuse);
    // With no text a drag start leaves the track out, so there's nothing to read back.
    SimPlaylistDragItem *promise = hasText ? takeSourcePromise(writers, next, path, fromText.c_str(), sample) : nil;
    NSString *read = promise ? promiseReadBack(board, promise) : nil;
    if (!filesystem::g_get_native_path(path.c_str(), resolved)) {
        sample.unresolved++;
        if (read && [read isEqualToString:pathThroughURL(fromText.c_str())]) sample.unresolvedReadText++;
        return;
    }
    if (hasText && strcmp(fromText.c_str(), resolved.c_str()) == 0) {
        sample.same++;
    } else if (sample.firstDifference.empty()) {
        sample.firstDifference = std::string(hasText ? fromText.c_str() : "(none)") + " against " + resolved.c_str();
    }
    sample.promises++;
    if (read && [read isEqualToString:pathThroughURL(resolved.c_str())]) {
        sample.promisesSame++;
    } else if (sample.firstPromiseDifference.empty()) {
        sample.firstPromiseDifference = std::string(read ? read.UTF8String : "(none)") + " against " + resolved.c_str();
    }
    // The read back has had AppKit stat this file already, so this waits on nothing new.
    if (!seen.known()) {
        sample.statsNone++;
    } else if (promise && fileHasStats(promise.textIsTheTrack, resolved.c_str())) {
        sample.statsMatch++;
    } else {
        // The same check with the host's own stats for the track: the file having them and the promise's check not says
        // the drag source paired the track's path with other stats.
        const bool fileHasTheTracks = fileHasStats(simplaylist::textIsTheTrackByStats(seen), resolved.c_str());
        if (promise && fileHasTheTracks) sample.sourceStatsOff++;
        if (sample.firstStatsDifference.empty()) {
            sample.firstStatsDifference = !promise           ? "no promise from the drag source"
                                          : fileHasTheTracks ? "the drag source's stats aren't the host's for the track"
                                                             : statsDifference(resolved.c_str(), seen);
        }
    }
}

// The sample's lines, on main.
void noteDragSample(const DragPathSample &sample) {
    const spl_probe::DragSampleCounts &counts = sample.counts;
    note("smoke", "drag_sample=%zu of %zu tracks read, the first track of %zu of %zu volumes", counts.read, counts.planned, spl_probe::dragSampleVolumesRead(counts), counts.volumes);
    // Which paths those were: a base on mac-volume paths, or on a link to the share as since D293 (P9-DS).
    note("smoke", "drag_sample_kinds=%zu tracks on mac-volume paths from %zu volumes, %zu through a link to a share from %zu links",
         counts.planned - sample.linkTracks, counts.volumes - sample.links, sample.linkTracks, sample.links);
    const std::string cut = spl_probe::dragSampleCut(counts);
    if (!cut.empty()) note("smoke", "drag_sample_cut=%s", cut.c_str());
    note("smoke", "drag_paths=%d of %d the same, %d with no answer from the resolver", sample.same, sample.checked, sample.unresolved);
    if (!sample.firstDifference.empty()) note("smoke", "drag_path_differs=%s", sample.firstDifference.c_str());
    // The promises read back are the drag source's (dragSourceOf).
    note("smoke", "promise_source=%d of %d tracks with a text path have one from the drag source, %d with stats that aren't the track's",
         sample.sourcePromised, sample.sourceDue, sample.sourceStatsOff);
    note("smoke", "promise_read_back=%d of %d", sample.promisesSame, sample.promises);
    // The rest gave no URL: the file at the text path didn't have the host's stats for the track (FX5).
    note("smoke", "promise_no_answer=%d of %d read the text path", sample.unresolvedReadText, sample.unresolved);
    if (!sample.firstPromiseDifference.empty()) note("smoke", "promise_differs=%s", sample.firstPromiseDifference.c_str());
    // Whether that check would pass on the right file. Below all, a drag after no answer or a slow one leaves the
    // rest out of a Finder drop though their text path is right.
    note("smoke", "promise_stats=%d of %d the resolver answered for have the host's stats, %d with none from the host",
         sample.statsMatch, sample.promises, sample.statsNone);
    if (!sample.firstStatsDifference.empty()) note("smoke", "promise_stats_differ=%s", sample.firstStatsDifference.c_str());
}

void noteDragPaths(dispatch_block_t next) {
    DragPathList list;
    try {
        list = dragPathsToSample();
        SimPlaylistDragSource *source = dragSourceOf(list.paths, list.subsongs);
        list.sourceWriters = source ? source.fileWriters : @[];
        // The sample's drag and K5's scratch list, each read back as another component's drop reads its entities (W10).
        noteDragEntities("drag_entities", source);
        noteDragEntities("drag_entities_remote", remoteDragSource());
    } catch (const std::exception &e) {
        note("smoke", "drag_paths_error=%s", e.what());
    }
    auto held = std::make_shared<simplaylist::GateHeld<DragPathList>>(simplaylist::hostShutdownGate(), std::move(list));
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        auto sample = std::make_shared<DragPathSample>();
        const uint64_t deadline = nowNs() + 5 * NSEC_PER_SEC;
        filesystem::ptr reuse;
        if (*held) {
            NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
            const DragPathList &asked = held->value();
            NSUInteger nextWriter = 0;
            for (size_t at = 0; at < asked.paths.size(); at++) {
                if (nowNs() > deadline) break;
                @autoreleasepool {
                    sampleDragTrack(*sample, asked.paths[at], asked.stats[at], asked.sourceWriters, nextWriter, board, reuse);
                }
            }
            [board clearContents];
            [board releaseGlobally];
            const DragPathList &sampled = held->value();
            sample->counts = {(size_t)sample->checked, sampled.paths.size(), kDragChecks, sampled.volumes, sampled.longPlaylists, kDragItemsPerPlaylist};
            sample->linkTracks = (size_t)std::count_if(sampled.paths.begin(), sampled.paths.end(),
                                                       [](const std::string &path) { return path.compare(0, 7, "file://") == 0; });
            sample->links = sampled.links;
        }
        // No place in the gate on the way to main: see ShutdownGate.h.
        dispatch_async(dispatch_get_main_queue(), ^{
            noteDragSample(*sample);
            next();
        });
    });
}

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
        noteDragPaths(^{
            recordWindows();
            next();
        });
    });
}

// --- Trial kind "probes": phase 1 step 2b, on a playlist only this sandbox has. ---

int redoAvailable(size_t playlist) {
    return playlist_manager::get()->playlist_is_redo_available(playlist) ? 1 : 0;
}

// Logs what the host does to the watched playlist, in order (M4), and every
// ensure-visible on any playlist (L13). Created at on_init, so a startup
// ensure-visible after that point is seen. redo_before on removing and redo_after
// on added are the values the Finder-open detector gets, read at the same points.
class probe_playlist_watch : public playlist_callback_impl_base {
public:
    probe_playlist_watch()
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_reordered | flag_on_items_removing |
                                      flag_on_items_removed | flag_on_items_modified | flag_on_items_replaced |
                                      flag_on_item_ensure_visible) {}

    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref data, const bit_array &) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=added base=%zu count=%zu redo_after=%d", start, data.get_count(), redoAvailable(playlist));
    }
    void on_items_removing(t_size playlist, const bit_array &, t_size oldCount, t_size newCount) override {
        if (playlist == g_watchedPlaylist) note("probe", "m4 event=removing old=%zu new=%zu redo_before=%d", oldCount, newCount, redoAvailable(playlist));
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

// The shape a Finder open has: clear, then add at 0. Redo is read after each call, as a
// reset by the backup or by the clear is what lets the detector pass an open that follows
// an undo, including the undo in the override itself.
void clearAddStep(const ProbesState &state, const char *label, bool backup) {
    auto manager = playlist_manager::get();
    note("probe", "m4 step=%s begin redo_before=%d", label, redoAvailable(state.playlist));
    if (backup) {
        manager->playlist_undo_backup(state.playlist);
        note("probe", "m4 step=%s after_backup redo=%d", label, redoAvailable(state.playlist));
    }
    manager->playlist_clear(state.playlist);
    note("probe", "m4 step=%s after_clear redo=%d", label, redoAvailable(state.playlist));
    manager->playlist_add_items(state.playlist, state.items, pfc::bit_array_false());
    note("probe", "m4 step=%s end redo_after=%d", label, redoAvailable(state.playlist));
}

void restoreStep(const ProbesState &state, const char *label, bool undo) {
    auto manager = playlist_manager::get();
    note("probe", "m4 step=%s begin redo_before=%d", label, redoAvailable(state.playlist));
    const bool restored = undo ? manager->playlist_undo_restore(state.playlist)
                               : manager->playlist_redo_restore(state.playlist);
    note("probe", "m4 step=%s end returned=%d count=%zu redo_after=%d", label, restored ? 1 : 0,
         manager->playlist_get_item_count(state.playlist), redoAvailable(state.playlist));
}

// M8: the title walk Cmd+F does (SimPlaylistMenuSearch.h, the same walk), up to the
// point of running anything. Every match: Cmd+F sends the first one's action, enabled or
// not (D45), so the enabled states are what the menu bar would go by, not the walk. All
// as-is states are read before any update changes them. The context is logged because menu
// validation follows the responder chain, and a sandbox launched in the background has no
// key window. The key equivalent is logged because if the walk finds nothing, or nothing
// takes the action, Cmd+F returns NO, and AppKit goes on to the menu bar, which validates
// for itself and takes the item if Cmd+F is its key.
void searchMenuWalkStep() {
    NSMutableArray<NSMenuItem *> *matches = [NSMutableArray array];
    NSMutableArray<NSNumber *> *enabledAsIs = [NSMutableArray array];
    simplaylist::eachSearchMenuItem(NSApp.mainMenu, ^(NSMenuItem *item, BOOL *) {
        [matches addObject:item];
        [enabledAsIs addObject:@(item.isEnabled)];
    });
    NSResponder *responder = NSApp.keyWindow.firstResponder;
    note("probe", "m8 walk matches=%lu app_active=%d key_window=%d first_responder=%s",
         (unsigned long)matches.count, NSApp.isActive ? 1 : 0, NSApp.keyWindow ? 1 : 0,
         responder ? NSStringFromClass([responder class]).UTF8String : "none");
    for (NSUInteger i = 0; i < matches.count; i++) {
        NSMenuItem *item = matches[i];
        [item.menu update];
        note("probe", "m8 walk index=%lu menu=%s title=%s action=%s target=%s key=%s mods=%lu autoenables=%d enabled=%d enabled_after_update=%d",
             (unsigned long)i, item.menu.title.UTF8String, item.title.UTF8String,
             NSStringFromSelector(item.action).UTF8String,
             item.target ? NSStringFromClass([item.target class]).UTF8String : "nil",
             item.keyEquivalent.UTF8String, (unsigned long)item.keyEquivalentModifierMask,
             item.menu.autoenablesItems ? 1 : 0, enabledAsIs[i].boolValue ? 1 : 0, item.isEnabled ? 1 : 0);
    }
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
    recordWindows();  // a window that opened may have saved a frame; prefs-diff compares with this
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

    // M4: a clear then add at 0, then the undo that puts the list back and the redo that
    // takes it forward again. Before any undo, so redo has never been available: first with
    // no backup, then with one.
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) clearAddStep(*state, "plain_clear_add", false);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) clearAddStep(*state, "clear_add", true);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) restoreStep(*state, "undo_after_clear_add", true);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) restoreStep(*state, "redo_after_undo", false);
    });

    // M4: the same clear then add while an undo has left redo available, with a backup and
    // without, which shows which call resets it, if any does.
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) restoreStep(*state, "undo_before_backup_clear_add", true);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) clearAddStep(*state, "clear_add_on_redo", true);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) restoreStep(*state, "undo_before_plain_clear_add", true);
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) clearAddStep(*state, "plain_clear_add_on_redo", false);
    });

    // M4 and D42: an undo of a plain edit, which the detector must not take for a Finder
    // open.
    steps->push_back([state] {
        if (state->playlist == SIZE_MAX) return;
        auto manager = playlist_manager::get();
        note("probe", "m4 step=remove_two begin redo_before=%d", redoAvailable(state->playlist));
        manager->playlist_undo_backup(state->playlist);
        manager->playlist_remove_items(state->playlist, pfc::bit_array_range(0, 2));
        note("probe", "m4 step=remove_two end redo_after=%d", redoAvailable(state->playlist));
    });
    steps->push_back([state] {
        if (state->playlist != SIZE_MAX) restoreStep(*state, "undo_after_remove_two", true);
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

    // Before the command below, so these states are the ones the host left, and whether or
    // not the trial had a playlist to work on.
    steps->push_back([] { searchMenuWalkStep(); });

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

// --- Timing trials: "cold" and "switch". ---
//
// A trial waits until it has settled (OpenPathProbeCore.h): a rebuild has begun, the latest
// one has signalled groups_complete, no key in view is waiting for art or for the draw of its
// answer, the panel has drawn since that rebuild, and it has stayed undrawn for kSettledQuietNs. The poll below is all the
// probe does on the main queue meanwhile, and it does no file work. 60 s without settling ends
// the trial as "timeout", and the report says so.
//
// A cold trial also settles when the host switches away by itself (isColdSettled, D46). It then
// says so at trial_end, with when, and the report uses nothing from after that. What the switch
// set off finishes between the trials, so the next one doesn't run on top of it.
//
// A trial's lines: "# trial_begin" and "# trial_end". A switch trial's window runs between
// them. A cold trial's begins with the process: its begin line is only written once it has
// settled, because nothing on the startup path should wait for a file. A report matches
// events to trials by t_ns, not by where they are in the file.

struct TimedTrial {
    NSUInteger index = 0;
    NSDictionary *spec = nil;
    bool cold = false;
    uint64_t startNs = 0;
    uint64_t rebuildsAtStart = 0;
    uint64_t completionsAtStart = 0;
    uint64_t drawsAtStart = 0;
    size_t target = SIZE_MAX;
    NSInteger anchorIndex = -2;  // -1: no saved position. -2: not known.
    double anchorOffset = 0;
    std::string resolvedBy = "none";
    // W18's flick on the Browser (the spec's "browser": 1): the target is the playlist the panel shows, which is never the
    // active one (K12), so active_ok says whether the panel still shows it.
    bool panelTarget = false;
};

NSString *stringField(NSDictionary *fields, NSString *key) {
    id value = fields[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

bool integerField(NSDictionary *fields, NSString *key, NSInteger *out) {
    id value = fields[key];
    if (![value isKindOfClass:[NSNumber class]]) return false;
    *out = [(NSNumber *)value integerValue];
    return true;
}

// A plan field as it goes in a "key=value" line. Plans hold labels, not names, and this keeps
// a bad one from breaking the line.
std::string tokenField(NSDictionary *fields, NSString *key) {
    NSString *value = stringField(fields, key);
    if (value.length == 0) return "-";
    std::string token = value.UTF8String ?: "-";
    for (char &c : token) {
        if (!isalnum((unsigned char)c) && c != '-' && c != '_' && c != '.') c = '_';
    }
    return token;
}

// By "guid", or by "name" for a playlist the probe owns. "index" is the driver's reading of
// index.txt, the fallback if the host doesn't resolve the GUID text it wrote there.
size_t resolvePlaylist(NSDictionary *fields, std::string *resolvedBy) {
    auto manager = playlist_manager::get();
    *resolvedBy = "none";
    NSString *guid = stringField(fields, @"guid");
    if (guid.length > 0) {
        // GUID_from_text doesn't throw on bad text: it gives the null GUID, which finds nothing, and
        // then the index below would answer for a playlist nobody could name.
        if (!isGuidText(guid.UTF8String ?: "")) return SIZE_MAX;
        playlist_manager_v5::ptr manager5;
        size_t found = SIZE_MAX;
        if (playlist_manager_v5::tryGet(manager5)) {
            found = manager5->find_playlist_by_guid(pfc::GUID_from_text(guid.UTF8String));
        }
        if (found != SIZE_MAX) {
            *resolvedBy = "guid";
            return found;
        }
        NSInteger index = -1;
        if (integerField(fields, @"index", &index) && index >= 0 &&
            (size_t)index < manager->get_playlist_count()) {
            *resolvedBy = "index";
            return (size_t)index;
        }
        return SIZE_MAX;
    }
    NSString *name = stringField(fields, @"name");
    if (name.length == 0) return SIZE_MAX;
    const size_t found = manager->find_playlist(name.UTF8String);
    if (found != SIZE_MAX) *resolvedBy = "name";
    return found;
}

// -1: no saved position. -2: not known, as the panel hasn't drawn yet.
void readSavedAnchor(size_t playlist, NSInteger *outIndex, double *outOffset) {
    *outIndex = -2;
    SimPlaylistController *controller = g_controller;
    if (!controller || playlist == SIZE_MAX) return;
    NSInteger index = -1;
    double offset = 0;
    if ([controller probeSavedAnchorForPlaylist:playlist index:&index offset:&offset]) {
        *outIndex = index;
        *outOffset = offset;
    } else {
        *outIndex = -1;
        *outOffset = 0;
    }
}

void writeTrialBegin(const TimedTrial &trial, uint64_t t, const double load[3]) {
    auto manager = playlist_manager::get();
    const long items = trial.target == SIZE_MAX ? -1 : (long)manager->playlist_get_item_count(trial.target);
    noteAt("trial_begin", t,
           "index=%lu kind=%s label=%s anchor=%s visit=%s expect=%s expect_art=%s target=%ld items=%ld resolved_by=%s\tloadavg=%.2f %.2f %.2f",
           (unsigned long)trial.index, tokenField(trial.spec, @"kind").c_str(),
           tokenField(trial.spec, @"label").c_str(), tokenField(trial.spec, @"anchor").c_str(),
           tokenField(trial.spec, @"visit").c_str(), tokenField(trial.spec, @"expect").c_str(),
           tokenField(trial.spec, @"expect_art").c_str(),
           trial.target == SIZE_MAX ? -1L : (long)trial.target, items, trial.resolvedBy.c_str(), load[0], load[1],
           load[2]);
}

// An answer the panel hasn't drawn yet: its batch hasn't fired, or that has and its draw hasn't come. Not
// -needsDisplay, which on a layer-backed view reads NO straight after -setNeedsDisplayInRect:.
bool artRedrawPending() {
    return g_artRedrawAwaitingDraw || [g_controller probeArtRedrawScheduled];
}

TrialProgress progressOf(const TimedTrial &trial, uint64_t now) {
    TrialProgress progress;
    progress.rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed) - trial.rebuildsAtStart;
    progress.completions = g_completions.load(std::memory_order_relaxed) - trial.completionsAtStart;
    progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
    // Only a draw after the latest rebuild can show what it did.
    if (progress.rebuilds > 0) progress.draws = g_drawCount - g_drawsAtLastRebuild.load(std::memory_order_relaxed);
    progress.sinceLastDrawNs = progress.draws > 0 ? now - g_lastDrawNs : 0;
    progress.panelWorkOut = [g_controller probeEditWorkPending];
    // Last, and only when it can decide: it takes the cache's lock.
    if (progress.rebuilds > 0 && progress.completions > 0 && !progress.detectionOpen && !progress.panelWorkOut &&
        progress.draws > 0 && progress.sinceLastDrawNs >= kSettledQuietNs) {
        progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];
        progress.artRedrawPending = artRedrawPending();
    }
    progress.firstRebuildFinished = g_firstRebuildFinished;
    progress.hostSwitched = g_hostSwitched;
    progress.totalDraws = g_drawCount;
    return progress;
}

// After the host's switch: its playlist's rebuild, detection and art are running, and the target's
// art may be. Outside any trial's window, so the next trial doesn't run on top of them. Overscan can
// still be running after this, as after any trial. finishPlan is what waits for it before a quit.
void waitForPanelQuiet(uint64_t startNs, dispatch_block_t next) {
    const uint64_t now = nowNs();
    const TrialProgress progress = progressOf(TimedTrial(), now);
    const bool quiet = isSettled(progress);
    if (quiet || now - startNs >= kTrialTimeoutNs) {
        if (!quiet) note("quiet_timeout", "waited_ms=%llu", (now - startNs) / NSEC_PER_MSEC);
        afterMs(kBetweenTrialsMs, next);
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForPanelQuiet(startNs, next);
    });
}

// What only a cold trial's end line has. switch_first is the host's switch coming before the
// panel's first rebuild, host_switched its coming after. host_switch_ms is from load_view_b, so
// below zero for switch_first, and in ns's worth of decimals so a report can find the event.
std::string coldEndFields(bool firstRebuildOk) {
    std::string when = "none";
    if ((g_hostSwitched || g_switchFirst) && g_loadViewNs != 0) {
        when = formatted("%.6f", (double)((int64_t)g_hostSwitchNs - (int64_t)g_loadViewNs) / 1e6);
    }
    return formatted(" first_rebuild_ok=%d first_rebuild_on=%ld switch_first=%d host_switched=%d host_switch_ms=%s",
                     firstRebuildOk ? 1 : 0, g_firstRebuildPlaylist == SIZE_MAX ? -1L : (long)g_firstRebuildPlaylist,
                     g_switchFirst ? 1 : 0, g_hostSwitched ? 1 : 0, when.c_str());
}

// Ends a trial: flush, the end line, the pause, the next trial. status is "settled" or "timeout".
void endTimedTrial(std::shared_ptr<TimedTrial> trial, const char *status, dispatch_block_t next) {
    const uint64_t endNs = nowNs();
    const uint64_t rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed) - trial->rebuildsAtStart;
    const uint64_t completions = g_completions.load(std::memory_order_relaxed) - trial->completionsAtStart;
    const uint64_t draws = g_drawCount - trial->drawsAtStart;
    const NSUInteger artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];

    std::string coldFields;
    bool firstRebuildOk = false;
    if (trial->cold) {
        g_watchHostSwitch = false;
        trial->target = resolvePlaylist(trial->spec, &trial->resolvedBy);
        if (g_hostSwitched) {
            trial->anchorIndex = g_anchorAtSwitch;
            trial->anchorOffset = g_anchorOffsetAtSwitch;
        } else {
            readSavedAnchor(trial->target, &trial->anchorIndex, &trial->anchorOffset);
        }
        writeTrialBegin(*trial, trial->startNs, g_loadAtPlanStart);
        firstRebuildOk = trial->target != SIZE_MAX && trial->target == g_firstRebuildPlaylist;
        coldFields = coldEndFields(firstRebuildOk);
    }

    const bool activeOk = trial->target != SIZE_MAX && trial->target == playlist_manager::get()->get_active_playlist();
    NSInteger seed = 0;
    // Not known means the host switched before any draw, and the report says that already.
    const bool anchorUnknownToSwitch = trial->cold && g_hostSwitched && trial->anchorIndex == -2;
    const bool anchorOk = !integerField(trial->spec, @"anchor_seed", &seed) || seed == trial->anchorIndex ||
                          anchorUnknownToSwitch;

    // Where a list with no anchor should land, for the report to hold its first paint to. -1 for none.
    long focusIndex = -1;
    if (trial->target != SIZE_MAX && trial->target < playlist_manager::get()->get_playlist_count()) {
        const t_size focus = playlist_manager::get()->playlist_get_focus_item(trial->target);
        if (focus != SIZE_MAX) focusIndex = (long)focus;
    }

    writeStateIfChanged();
    flush(nullptr);
    noteAt("trial_end", endNs,
           "index=%lu kind=%s status=%s elapsed_ms=%llu draws=%llu rebuilds=%llu completions=%llu art_pending=%lu ordered_front=%d active_ok=%d anchor_ok=%d anchor_index=%ld anchor_offset=%.2f focus_index=%ld%s",
           (unsigned long)trial->index, trial->cold ? "cold" : "switch", status, (endNs - trial->startNs) / NSEC_PER_MSEC,
           draws, rebuilds, completions, (unsigned long)artPending, g_orderedFront ? 1 : 0, activeOk ? 1 : 0,
           anchorOk ? 1 : 0, (long)trial->anchorIndex, trial->anchorOffset, focusIndex, coldFields.c_str());
    if (trial->cold && g_switchFirst && !firstRebuildOk) {
        // The driver throws this launch away, so its other trials would only cost time.
        g_nextTrial = g_trials.count;
    }
    if (trial->cold && g_hostSwitched) {
        waitForPanelQuiet(nowNs(), next);
        return;
    }
    afterMs(kBetweenTrialsMs, next);
}

void waitUntilSettled(std::shared_ptr<TimedTrial> trial, dispatch_block_t next) {
    // An SDK exception ends the trial, not the host: this runs under libdispatch, which isn't
    // exception-transparent.
    try {
        const uint64_t now = nowNs();
        const TrialProgress progress = progressOf(*trial, now);
        if (trial->cold ? isColdSettled(progress) : isSettled(progress)) {
            endTimedTrial(trial, "settled", next);
            return;
        }
        if (now - trial->startNs >= kTrialTimeoutNs) {
            endTimedTrial(trial, "timeout", next);
            return;
        }
        // Behind other windows the panel has still drawn, in every launch so far. If it ever
        // doesn't, this is what the first-draw wait does too, and trial_end says it happened.
        if (progress.draws == 0 && now - trial->startNs >= kFirstDrawWaitNs && !g_orderedFront) orderFrontFallback();
        afterMs(kSettledPollMs, ^{
            waitUntilSettled(trial, next);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->index, e.what());
        next();
    }
}

// The panel loading is the trial: nothing here touches it, and its counts start at zero, from
// the process's start. Only as the first trial.
void runColdTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    if (index != 0) {
        note("trial_error", "index=%lu reason=cold_not_first", (unsigned long)index);
        next();
        return;
    }
    auto trial = std::make_shared<TimedTrial>();
    trial->index = index;
    trial->spec = spec;
    trial->cold = true;
    trial->startNs = g_planStartNs;
    NSInteger seed = -1;
    if (integerField(spec, @"anchor_seed", &seed) && seed >= 0) g_drawAnchorIndex = seed;
    afterMs(kFirstSettledPollMs, ^{
        waitUntilSettled(trial, next);
    });
}

// One switch-in. Everything up to switch_req is between trials. switch_req to switch_ret holds
// all synchronous callbacks, the host's and other panels'. The panel's rebuild comes a
// main-queue hop later.
//
// What comes before the switch itself: the target resolved, its saved anchor, the load, the
// events so far written out and trial_begin. Null if the trial ended here, with next called.
std::shared_ptr<TimedTrial> prepareSwitch(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    // As in waitUntilSettled: libdispatch isn't exception-transparent.
    try {
        auto trial = std::make_shared<TimedTrial>();
        trial->index = index;
        trial->spec = spec;
        trial->target = resolvePlaylist(spec, &trial->resolvedBy);
        if (trial->target == SIZE_MAX) {
            note("trial_error", "index=%lu reason=playlist_not_found label=%s", (unsigned long)index,
                 tokenField(spec, @"label").c_str());
            next();
            return nullptr;
        }
        if (trial->target == playlist_manager::get()->get_active_playlist()) {
            // Nothing would happen, and nothing would ever settle. A plan may do this on
            // purpose, so it isn't an error.
            note("trial_skipped", "index=%lu reason=already_active label=%s", (unsigned long)index,
                 tokenField(spec, @"label").c_str());
            next();
            return nullptr;
        }
        readSavedAnchor(trial->target, &trial->anchorIndex, &trial->anchorOffset);

        double load[3] = {};
        getloadavg(load, 3);
        flush(nullptr);
        trial->startNs = nowNs();
        writeTrialBegin(*trial, trial->startNs, load);
        return trial;
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
        next();
        return nullptr;
    }
}

// The switch, from switch_req, with nothing between the counts it starts from and that mark.
void switchNow(std::shared_ptr<TimedTrial> trial, dispatch_block_t next) {
    try {
        trial->rebuildsAtStart = g_rebuildsBegun.load(std::memory_order_relaxed);
        trial->completionsAtStart = g_completions.load(std::memory_order_relaxed);
        trial->drawsAtStart = g_drawCount;
        g_drawAnchorIndex = trial->anchorIndex >= 0 ? trial->anchorIndex : -1;
        trial->startNs = nowNs();
        SPL_MARK(switch_req);
        playlist_manager::get()->set_active_playlist(trial->target);
        SPL_MARK(switch_ret);
        afterMs(kFirstSettledPollMs, ^{
            waitUntilSettled(trial, next);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->index, e.what());
        next();
    }
}

void startSwitch(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    if (std::shared_ptr<TimedTrial> trial = prepareSwitch(index, spec, next)) switchNow(trial, next);
}

// --during_build: the switch waits for the background builder to begin reading a chunk, its second or later, so the
// window's read comes while that chunk's query is out: one poll sees the build between chunks, in its pacing sleep or
// a pause, and the next sees a chunk out, caught within a poll of its start. It's off unless the plan turns it on.
void waitForBuildInFlight(NSUInteger index, uint64_t startNs, bool sawGap, dispatch_block_t then, dispatch_block_t next) {
    const simplaylist::BackgroundBuilderProbeState builder = simplaylist::probeBackgroundBuilderState();
    const bool pastFirstChunk = builder.reading && builder.chunksRead >= 1;
    if (pastFirstChunk && builder.chunkOut && sawGap) {
        then();
        return;
    }
    if (!builder.enabled || builder.passOver || nowNs() - startNs >= kBuilderWaitNs) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index,
             !builder.enabled ? "builder_off" : builder.passOver ? "builder_done" : "no_build_in_flight");
        next();
        return;
    }
    // A new build starts with chunksRead at 0, so a gap seen in the last one doesn't carry over.
    const bool gap = pastFirstChunk && (sawGap || !builder.chunkOut);
    afterMs(kBuilderPollMs, ^{
        waitForBuildInFlight(index, startNs, gap, then, next);
    });
}

// The switch during a build, once a poll has seen a chunk out: it notes what the builder was doing, and looks at chunkOut
// once more just before switch_req, as a 64-track chunk, about 1 ms warm, can end in between. One that has ended goes
// back to waiting for the next, kBuilderSwitchTries times at most, and then it's no_build_in_flight, as with no build.
void switchDuringBuild(std::shared_ptr<TimedTrial> trial, uint64_t waitStartNs, int tries, dispatch_block_t next) {
    const simplaylist::BackgroundBuilderProbeState builder = simplaylist::probeBackgroundBuilderState();
    bool out = builder.reading && builder.chunkOut;
    if (out) {
        note("builder_at_switch", "index=%lu reading=%d chunks=%lu chunk_out=%d tries=%d", (unsigned long)trial->index,
             builder.reading ? 1 : 0, (unsigned long)builder.chunksRead, builder.chunkOut ? 1 : 0, tries);
        // The note's write is a syscall: the chunk can end in it too.
        out = simplaylist::probeBackgroundBuilderState().chunkOut;
    }
    if (out) {
        switchNow(trial, next);
        return;
    }
    if (tries >= kBuilderSwitchTries) {
        note("trial_error", "index=%lu reason=no_build_in_flight tries=%d", (unsigned long)trial->index, tries);
        next();
        return;
    }
    // The build is between chunks now, so the next poll that sees a chunk out goes.
    waitForBuildInFlight(trial->index, waitStartNs, true, ^{
        switchDuringBuild(trial, waitStartNs, tries + 1, next);
    }, next);
}

void runSwitchTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        if ([spec[@"during_build"] isEqual:@YES]) {
            // Everything before switch_req that isn't the switch comes before the wait, so none of it comes between the
            // chunk's start and the switch: the target resolved, its anchor read, the load, the events written out and
            // trial_begin, whose item count is the host's first touch of the list (8 to 41 ms on a first switch in
            // earlier runs, more for 50k than 10k, 0.03 ms later). Nothing is timed until switch_req, and the open with
            // no builder has the same before its own.
            std::shared_ptr<TimedTrial> trial = prepareSwitch(index, spec, next);
            if (!trial) return;
            const uint64_t waitStartNs = nowNs();
            waitForBuildInFlight(index, waitStartNs, false, ^{
                switchDuringBuild(trial, waitStartNs, 1, next);
            }, next);
            return;
        }
        startSwitch(index, spec, next);
    });
}

// --- Trial kind "builder": the background builder's pass, waited out (N1). ---
//
// docs/OPEN_PATH_PROBE.md, "Background builder". The plan turns the builder on, and it starts by its own rules. The
// trial only waits for its pass to end and says what it came to: the builder's own marks are what the report reads.
void waitForBuilderPass(NSUInteger index, uint64_t startNs, dispatch_block_t next) {
    const simplaylist::BackgroundBuilderProbeState builder = simplaylist::probeBackgroundBuilderState();
    const uint64_t now = nowNs();
    const bool timedOut = now - startNs >= kBuilderPassTimeoutNs;
    if (!builder.enabled || builder.passOver || timedOut) {
        flush(nullptr);
        note("trial_end", "index=%lu kind=builder status=%s elapsed_ms=%llu built=%lu skipped=%lu", (unsigned long)index,
             !builder.enabled ? "off" : builder.passOver ? "done" : "timeout", (now - startNs) / NSEC_PER_MSEC,
             (unsigned long)builder.built, (unsigned long)builder.skipped);
        afterMs(kBetweenTrialsMs, next);
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForBuilderPass(index, startNs, next);
    });
}

void runBuilderTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        double load[3] = {};
        getloadavg(load, 3);
        flush(nullptr);
        const uint64_t startNs = nowNs();
        note("trial_begin", "index=%lu kind=builder label=%s anchor=%s visit=%s expect=%s\tloadavg=%.2f %.2f %.2f",
             (unsigned long)index, tokenField(spec, @"label").c_str(), tokenField(spec, @"anchor").c_str(),
             tokenField(spec, @"visit").c_str(), tokenField(spec, @"expect").c_str(), load[0], load[1], load[2]);
        waitForBuilderPass(index, startNs, next);
    });
}

// --- Trial kind "quiet": nothing but a wait for the panel to have settled. ---
//
// For a plan with a switch first. The host's own switch comes about 20 ms after the first draw, and
// the add and the focus change it brings with it reach whatever's on screen by the time they hop to
// main (D46). If that's a playlist the trial has just switched back to, the focus scrolls it off its
// anchor, and that's the position it saves.
void runQuietTrial(dispatch_block_t next) {
    waitForFirstDraw(^{
        waitForPanelQuiet(nowNs(), next);
    });
}

// --- Trial kind "shadow": what detection reads, against what it read before S16. ---
//
// S18 goes by this: docs/OPEN_PATH_PROBE.md, "Shadow check". The trial makes its playlist active, waits for that
// to settle, and reads every track of it, plus some the host has no info for, through detection's own source and
// through format_title, off main in a place in the gate. Only its own lines say anything, as counts and indexes,
// so no string from the library reaches the events file. Its reads are in no timed window: the kind is its own.

// A path that's nowhere has no info, which a list of real tracks may not have any of. Only the handle is made: it's
// in no playlist, and nothing opens the path.
constexpr int kShadowNoInfoTracks = 16;

// Every kind of field a pattern can reach, as a panel's own patterns may not, and the user can change those.
constexpr const char *kShadowWidePattern =
    "%artist%|%album artist%|%album%|%title%|%date%|%genre%|%tracknumber%|%discnumber%|%totaltracks%|%length%|"
    "%length_seconds_fp%|%length_samples%|%bitrate%|%samplerate%|%channels%|%codec%|%filesize%|%last_modified%|"
    "%path%|%filename%|%subsong%|%rating%|%play_count%|$if2(%composer%,%performer%)";

struct ShadowWork {
    metadb_handle_list tracks;
    simplaylist::GroupSpec panel;
    simplaylist::GroupSpec wide;

    ShadowWork(metadb_handle_list &&list, const simplaylist::GroupSpec &panelSpec, const simplaylist::GroupSpec &wideSpec)
        : tracks(std::move(list)), panel(panelSpec), wide(wideSpec) {}
};

void noteShadow(NSUInteger index, NSDictionary *spec, const char *patterns, const simplaylist::DetectionShadow &shadow) {
    std::string first;
    for (size_t at : shadow.firstMismatches) first += (first.empty() ? "" : ",") + std::to_string(at);
    note("shadow",
         "index=%lu label=%s patterns=%s compared=%zu no_info=%zu added_no_info=%d mismatches=%zu header=%zu subgroup=%zu key=%zu length=%zu batch=%zu unanswered=%zu first=%s",
         (unsigned long)index, tokenField(spec, @"label").c_str(), patterns, shadow.compared, shadow.noInfo,
         kShadowNoInfoTracks, shadow.mismatches, shadow.headerMismatches, shadow.subgroupMismatches,
         shadow.keyMismatches, shadow.lengthMismatches, shadow.batchMismatches, shadow.unanswered,
         first.empty() ? "none" : first.c_str());
}

void runShadowOnActive(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto manager = playlist_manager::get();
    metadb_handle_list tracks;
    manager->playlist_get_all_items(manager->get_active_playlist(), tracks);
    auto metadb = metadb::get();
    for (int i = 0; i < kShadowNoInfoTracks; i++) {
        const std::string path = "file://" + g_profilePath + "/simplaylist-shadow-no-info-" + std::to_string(i) + ".flac";
        tracks.add_item(metadb->handle_create(path.c_str(), 0));
    }

    simplaylist::GroupSpec wide;
    wide.headerPattern = kShadowWidePattern;
    auto work = std::make_shared<simplaylist::GateHeld<ShadowWork>>(simplaylist::hostShutdownGate(), std::move(tracks),
                                                                    simplaylist::groupSpec(simplaylist::loadSettings()), wide);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        __block simplaylist::DetectionShadow panelResult;
        __block simplaylist::DetectionShadow wideResult;
        const bool finished = simplaylist::runGuarded("Shadow check", ^{
            if (!*work) return;
            const simplaylist::Cancelled quitting = [] { return simplaylist::hostIsShuttingDown(); };
            panelResult = simplaylist::runDetectionShadow(work->value().tracks, work->value().panel, quitting);
            wideResult = simplaylist::runDetectionShadow(work->value().tracks, work->value().wide, quitting);
        });
        const simplaylist::DetectionShadow panel = panelResult;
        const simplaylist::DetectionShadow widest = wideResult;
        // Captures no part of the work: its place in the gate would then wait for main.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) {
                noteShadow(index, spec, "panel", panel);
                noteShadow(index, spec, "wide", widest);
            } else {
                note("trial_error", "index=%lu reason=shadow_failed", (unsigned long)index);
            }
            next();
        });
    });
}

void runShadowTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        // As in waitUntilSettled: libdispatch isn't exception-transparent.
        try {
            std::string resolvedBy;
            const size_t target = resolvePlaylist(spec, &resolvedBy);
            if (target == SIZE_MAX) {
                note("trial_error", "index=%lu reason=playlist_not_found label=%s", (unsigned long)index,
                     tokenField(spec, @"label").c_str());
                next();
                return;
            }
            auto manager = playlist_manager::get();
            if (target != manager->get_active_playlist()) manager->set_active_playlist(target);
            // The rebuild is a main-queue hop away, and until it begins the last one reads as settled.
            afterMs(kFirstSettledPollMs, ^{
                waitForPanelQuiet(nowNs(), ^{
                    try {
                        runShadowOnActive(index, spec, next);
                    } catch (const std::exception &e) {
                        note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                        next();
                    }
                });
            });
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- Trial kind "flick": art while the list is moving. ---
//
// The active playlist scrolls by a fixed step at a fixed rate, as a held key or a flick of the wheel
// does, with no rebuild. The trial window runs from before the first step until what's in view at the
// end has its answers and has been drawn. The report reads the rest from the events.

constexpr NSInteger kFlickSteps = 40;
constexpr NSInteger kFlickStepMs = 16;
constexpr NSInteger kFlickStepPoints = 400;

// Below, with the bound steps' GUID helpers.
size_t panelPlaylist(SimPlaylistController *panel);

void endFlick(std::shared_ptr<TimedTrial> trial, const char *status, dispatch_block_t next) {
    const uint64_t endNs = nowNs();
    const bool activeOk = trial->panelTarget ? (trial->target != SIZE_MAX && panelPlaylist(g_controller) == trial->target)
                                             : trial->target == playlist_manager::get()->get_active_playlist();
    flush(nullptr);
    noteAt("trial_end", endNs, "index=%lu kind=flick status=%s elapsed_ms=%llu draws=%llu art_pending=%lu active_ok=%d",
           (unsigned long)trial->index, status, (endNs - trial->startNs) / NSEC_PER_MSEC, g_drawCount - trial->drawsAtStart,
           (unsigned long)[[AlbumArtCache sharedCache] probePendingLoadCount], activeOk ? 1 : 0);
    afterMs(kBetweenTrialsMs, next);
}

void waitForFlickToSettle(std::shared_ptr<TimedTrial> trial, dispatch_block_t next) {
    // As in waitUntilSettled: libdispatch isn't exception-transparent.
    try {
        const uint64_t now = nowNs();
        if (isFlickSettled([[AlbumArtCache sharedCache] probePendingLoadCount], artRedrawPending(), now - g_lastDrawNs)) {
            endFlick(trial, "settled", next);
        } else if (now - trial->startNs >= kTrialTimeoutNs) {
            endFlick(trial, "timeout", next);
        } else {
            afterMs(kSettledPollMs, ^{
                waitForFlickToSettle(trial, next);
            });
        }
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->index, e.what());
        next();
    }
}

void flickStep(std::shared_ptr<TimedTrial> trial, NSInteger stepsLeft, NSInteger stepMs, NSInteger points, dispatch_block_t next) {
    SimPlaylistController *controller = g_controller;
    if (stepsLeft == 0 || !controller) {
        SPL_MARK(flick_e);
        waitForFlickToSettle(trial, next);
        return;
    }
    [controller probeScrollBy:(double)points];
    afterMs(stepMs, ^{
        flickStep(trial, stepsLeft - 1, stepMs, points, next);
    });
}

void runFlickTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            auto trial = std::make_shared<TimedTrial>();
            trial->index = index;
            trial->spec = spec;
            NSInteger onPanel = 0;
            trial->panelTarget = integerField(spec, @"browser", &onPanel) && onPanel == 1;
            trial->target = trial->panelTarget ? panelPlaylist(g_controller) : playlist_manager::get()->get_active_playlist();
            if (trial->panelTarget) trial->resolvedBy = "panel";
            if (!g_controller || trial->target == SIZE_MAX) {
                note("trial_error", "index=%lu reason=nothing_to_scroll", (unsigned long)index);
                next();
                return;
            }
            NSInteger steps = kFlickSteps;
            NSInteger stepMs = kFlickStepMs;
            NSInteger points = kFlickStepPoints;
            integerField(spec, @"steps", &steps);
            integerField(spec, @"step_ms", &stepMs);
            integerField(spec, @"step_points", &points);

            double load[3] = {};
            getloadavg(load, 3);
            flush(nullptr);
            trial->startNs = nowNs();
            writeTrialBegin(*trial, trial->startNs, load);
            trial->drawsAtStart = g_drawCount;
            SPL_MARK(flick_b, (int32_t)steps, (int32_t)stepMs, (int32_t)points);
            flickStep(trial, steps, stepMs, points, next);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- Which playlist is which, by class (W2): the panels trial's bound fields and the edits trial's bound variant. ---
//
// GUIDs as text, upper case with no braces (PlaylistRef::toString, pfc::print_guid's form), empty for none. Only the class
// reaches the events file, never a GUID or a name.
struct BoundRefs {
    std::string f10k;     // the plan's f10k, the 10k fixture; the bound edits' target
    std::string f50k;     // and f50k; the bound edits' active playlist
    std::string scratch;  // S, the bound steps' scratch playlist, while it's there
};

// A playlist's GUID as text, upper case with no braces, or empty for none.
std::string playlistGuidText(size_t playlist) {
    playlist_manager_v5::ptr manager;
    if (playlist == SIZE_MAX || !playlist_manager_v5::tryGet(manager) || playlist >= manager->get_playlist_count()) return "";
    return simplaylist::PlaylistRef::fromGuid(manager->playlist_get_guid(playlist)).toString();
}

// Where a playlist is now, by its GUID's text: SIZE_MAX for none or gone.
size_t playlistIndexOfGuidText(const std::string &text) {
    playlist_manager_v5::ptr manager;
    if (!isGuidText(text) || !playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    return manager->find_playlist_by_guid(pfc::GUID_from_text(text.c_str()));
}

bool sameGuidText(const std::string &a, const std::string &b) {
    return !a.empty() && a.size() == b.size() && strcasecmp(a.c_str(), b.c_str()) == 0;
}

// Where the playlist the panel shows is now, by the GUID it reports: SIZE_MAX for no panel, none shown, or one gone.
size_t panelPlaylist(SimPlaylistController *panel) {
    if (!panel) return SIZE_MAX;
    NSString *current = [panel probePanelSummary][@"current"];
    return [current isKindOfClass:[NSString class]] ? playlistIndexOfGuidText(current.UTF8String ?: "") : SIZE_MAX;
}

// What a playlist is to the bound steps: f10k, f50k, S (scratch), another one, or none. From W14 browser and nowplaying,
// the play router's role playlists by its resolved owner (K15): a tagged copy reads other, and in mode 0 every playlist
// does, with nothing read.
const char *boundRefClass(const BoundRefs &refs, const std::string &guidText) {
    if (guidText.empty()) return "none";
    if (sameGuidText(guidText, refs.f10k)) return "f10k";
    if (sameGuidText(guidText, refs.f50k)) return "f50k";
    if (sameGuidText(guidText, refs.scratch)) return "scratch";
    const size_t index = playlistIndexOfGuidText(guidText);
    if (index != SIZE_MAX) {
        switch (simplaylist::roleOfIndex(index)) {
            case jl_router::Role::Browser: return "browser";
            case jl_router::Role::NowPlaying: return "nowplaying";
            case jl_router::Role::None: break;
        }
    }
    return "other";
}

const char *boundRefClassOf(const BoundRefs &refs, size_t playlist) {
    return playlist == SIZE_MAX ? "none" : boundRefClass(refs, playlistGuidText(playlist));
}

// --- Trial kind "edits": what an edit of a large list costs on main, and whether the whole list is read (S20). ---
//
// On the target at its anchor, after the last revisit, in the run copy only. A copy of the last track's handle is
// added after it and removed, then a copy of the middle track's, above the view at a deep anchor, is added before
// it and removed, so the list ends as it started. Then metadb_io::dispatch_refresh on the track at the top of the
// view, a tag update with nothing written: the metadb's callback fires for it, as for a tag edit, with no file
// touched. Each step marks edit_b just before its call and edit_e once it has settled (isEditStepSettled); the
// report reads the rest from the events between. See "Edits on a large list" in docs/OPEN_PATH_PROBE.md.
//
// Then, from X1, a full replace for D11's target: the whole list for the tracks of the playlist the spec's
// replace_with names, the other fixture, and then put back as it was, each as playlist_clear and playlist_add_items in
// one block on main. The host has no one call that swaps a list for other tracks: its own swaps, a Library Viewer
// Selection refill, an undo and playlist_update_content with another set, reach a panel the same way, as a list emptied
// and filled in one turn, so in one flush (D35, D45). Both are timed steps. After the put back the focus goes back, and
// the view to where the replace found it, so what comes after sees what it saw. No media file is touched: only the
// run copy's playlist.

const EditStep kEditSteps[] = {edit_add_end, edit_remove_end, edit_add_middle, edit_remove_middle, edit_refresh,
                               edit_replace_all, edit_put_back};
// W2's bound variant (the spec's "bound": 1, measure_open_path.sh --edits --bound): X1's replace and its put back on a
// playlist a bound panel shows while the spec's "active" is the active one, then the same through playlist_update_content
// and with as many tracks as the list has, each put back. docs/OPEN_PATH_PROBE.md, "Bound panels".
const EditStep kBoundEditSteps[] = {edit_replace_all, edit_put_back, edit_update_content, edit_put_back, edit_same_count,
                                    edit_put_back};
// W18's browser variant (the spec's "browser": 1, measure_open_path.sh --browser): each step a Show through the play router
// into the Browser, which the layout's one role:browser panel shows, with the spec's fixtures for the tracks. The playlist
// active when it starts stays active and the Browser never is (K12). No put back: the next Show is the next step, and the
// browser trial after the flick removes what the run made. docs/OPEN_PATH_PROBE.md, "Browser replace and the 200k Browser".
const EditStep kBrowserEditSteps[] = {edit_show_cold, edit_show_10k, edit_show_same_count, edit_show_50k, edit_show_200k};

struct EditsTrial {
    TimedTrial timed;
    // The bound variant: the target and the playlist that stays active, by GUID, as indices can move.
    bool bound = false;
    GUID targetGuid = {};
    GUID activeGuid = {};  // the bound variant's playlist that stays active; the browser variant's too
    BoundRefs refs;  // f10k the target, f50k the active one, for "# edits_bound"; the browser variant's fixtures
    // The browser variant (W18): the Browser, as the panel showed it at the start, and the fixtures the Shows take from.
    bool browser = false;
    GUID browserGuid = {};
    GUID f10kGuid = {};
    GUID f50kGuid = {};
    metadb_handle_list shown;  // the step's list, as Show was given it
    int showResult = -1;       // its jl_router::Result
    uint64_t showNs = 0;       // the Show on main: its undo point, clear, add and origin, the host's callbacks in it
    size_t step = 0;
    size_t added = SIZE_MAX;  // where the last copy went, and only that is removed
    uint64_t stepNs = 0;
    uint64_t flushesAtStep = 0;
    uint64_t drawsAtStep = 0;
    unsigned timeouts = 0;
    unsigned skipped = 0;
    // The full replace (X1): the list, its selection and focus, and the view as the replace found them.
    metadb_handle_list before;
    metadb_handle_list replacement;
    pfc::bit_array_bittable selection;
    size_t focus = SIZE_MAX;
    NSInteger top = -1;
    double offset = 0;
    bool replaced = false;  // the list is the replacement's, until the put back
    bool putBack = false;
    uint64_t scrollNs = 0;
    uint64_t drawsAtScroll = 0;
    bool drawWanted = false;
};

void runEditStep(std::shared_ptr<EditsTrial> trial, dispatch_block_t next);
// The browser variant's parts that use the router trial's helpers, after them in this file (W18).
void startBrowserEdits(std::shared_ptr<EditsTrial> trial, dispatch_block_t next);
void browserShowItems(const EditsTrial &trial, EditStep step, size_t count, metadb_handle_list &out);
void browserShow(EditsTrial &trial);
void noteBrowserShow(const EditsTrial &trial, int step);

size_t editStepCount(const EditsTrial &trial) {
    if (trial.browser) return sizeof(kBrowserEditSteps) / sizeof(kBrowserEditSteps[0]);
    return trial.bound ? sizeof(kBoundEditSteps) / sizeof(kBoundEditSteps[0]) : sizeof(kEditSteps) / sizeof(kEditSteps[0]);
}

EditStep editStepAt(const EditsTrial &trial, size_t step) {
    if (trial.browser) return kBrowserEditSteps[step];
    return trial.bound ? kBoundEditSteps[step] : kEditSteps[step];
}

bool isBrowserShow(EditStep step) {
    return step == edit_show_cold || step == edit_show_10k || step == edit_show_same_count || step == edit_show_50k ||
           step == edit_show_200k;
}

size_t playlistByGuid(const GUID &guid) {
    playlist_manager_v5::ptr manager;
    return playlist_manager_v5::tryGet(manager) ? manager->find_playlist_by_guid(guid) : SIZE_MAX;
}

// The bound and browser variants' playlist that stays active, or for the rest the target.
size_t editsActiveWanted(const EditsTrial &trial) {
    return (trial.bound || trial.browser) ? playlistByGuid(trial.activeGuid) : trial.timed.target;
}

// "# edits_bound", the bound variant's: what the panel showed after each step (step 0 before the first), and what was
// active, by class (f10k the target, f50k the active one).
void noteEditsBound(const EditsTrial &trial, int step) {
    SimPlaylistController *controller = g_controller;
    NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
    const std::string current = [summary[@"current"] UTF8String] ?: "";
    auto manager = playlist_manager::get();
    const size_t target = playlistByGuid(trial.targetGuid);
    note("edits_bound", "index=%lu step=%d panel_ref=%s panel_count=%ld panel_opens=%ld active=%s target_count=%ld",
         (unsigned long)trial.timed.index, step, controller ? boundRefClass(trial.refs, current) : "none",
         controller ? (long)controller.playlistView.itemCount : -1L, (long)[summary[@"opens"] integerValue],
         boundRefClassOf(trial.refs, manager->get_active_playlist()),
         target == SIZE_MAX ? -1L : (long)manager->playlist_get_item_count(target));
}

void endEdits(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    const uint64_t endNs = nowNs();
    const bool activeOk = editsActiveWanted(*trial) == playlist_manager::get()->get_active_playlist();
    flush(nullptr);
    noteAt("trial_end", endNs, "index=%lu kind=edits status=%s elapsed_ms=%llu steps=%lu timeouts=%u skipped=%u active_ok=%d",
           (unsigned long)trial->timed.index, trial->timeouts == 0 ? "settled" : "timeout",
           (endNs - trial->timed.startNs) / NSEC_PER_MSEC, (unsigned long)trial->step, trial->timeouts, trial->skipped,
           activeOk ? 1 : 0);
    afterMs(kBetweenTrialsMs, next);
}

// Whether the target holds what it held before the replace, track for track.
bool editsListIsBack(const EditsTrial &trial) {
    auto manager = playlist_manager::get();
    const size_t playlist = trial.timed.target;
    if (playlist >= manager->get_playlist_count()) return false;
    metadb_handle_list now;
    manager->playlist_get_all_items(playlist, now);
    if (now.get_count() != trial.before.get_count()) return false;
    for (size_t i = 0; i < now.get_count(); i++) {
        if (now[i] != trial.before[i]) return false;
    }
    return true;
}

// The put back's note: whether the list is back track for track, and the view where the replace found it.
void notePutBack(const EditsTrial &trial, bool timed) {
    NSInteger top = -2;
    double offset = 0;
    [g_controller probeAnchorIndex:&top offset:&offset];
    auto manager = playlist_manager::get();
    const size_t playlist = trial.timed.target;
    const bool exists = playlist < manager->get_playlist_count();
    const size_t focus = exists ? manager->playlist_get_focus_item(playlist) : SIZE_MAX;
    // With no place to go back to, as the panel had no anchor when the replace came, there's nothing to miss.
    const bool atStart = trial.top < 0 || (top == trial.top && fabs(offset - trial.offset) <= 1.0);
    note("edits_put_back", "index=%lu same=%d count=%lu focus_same=%d top=%ld offset=%.2f top_before=%ld offset_before=%.2f at_start=%d timed=%d",
         (unsigned long)trial.timed.index, editsListIsBack(trial) ? 1 : 0,
         exists ? (unsigned long)manager->playlist_get_item_count(playlist) : 0UL, focus == trial.focus ? 1 : 0, (long)top,
         offset, (long)trial.top, trial.offset, atStart ? 1 : 0, timed ? 1 : 0);
}

// The list as it was, the same way it went: emptied and filled in one block. Its selection comes with the add.
void putListBack(EditsTrial &trial) {
    auto manager = playlist_manager::get();
    const size_t playlist = trial.timed.target;
    manager->playlist_clear(playlist);
    manager->playlist_add_items(playlist, trial.before, trial.selection);
    trial.replaced = false;
    trial.putBack = true;
}

// On a way out that skips the put back step: an error, the target no longer active. Untimed, and noted as such, so the
// run copy's playlist is what it was whatever happened. Nothing to do if the replace never went in.
void putBackIfReplaced(std::shared_ptr<EditsTrial> trial) {
    if (!trial->replaced) return;
    try {
        putListBack(*trial);
        if (trial->focus != SIZE_MAX) playlist_manager::get()->playlist_set_focus_item(trial->timed.target, trial->focus);
        notePutBack(*trial, false);
    } catch (const std::exception &e) {
        note("edits_put_back", "index=%lu same=0 error=%s", (unsigned long)trial->timed.index, e.what());
    }
}

void waitForPutBack(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    try {
        const uint64_t now = nowNs();
        PutBackProgress progress;
        progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
        progress.panelWorkOut = [g_controller probeEditWorkPending];
        progress.drawWanted = trial->drawWanted;
        progress.draws = g_drawCount - trial->drawsAtScroll;
        progress.sinceLastDrawNs = now - g_lastDrawNs;
        if (!progress.detectionOpen && !progress.panelWorkOut && progress.sinceLastDrawNs >= kSettledQuietNs) {
            progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];
            progress.artRedrawPending = artRedrawPending();
        }
        const bool settled = isPutBackSettled(progress);
        if (settled || now - trial->scrollNs >= kTrialTimeoutNs) {
            if (!settled) trial->timeouts++;
            notePutBack(*trial, true);
            // The bound variant puts back after each of its replaces, and goes on from there.
            if (trial->step < editStepCount(*trial)) {
                afterMs(kBetweenTrialsMs, ^{
                    runEditStep(trial, next);
                });
                return;
            }
            endEdits(trial, next);
            return;
        }
        afterMs(kSettledPollMs, ^{
            waitForPutBack(trial, next);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        next();
    }
}

// After the put back has settled: its focus, then, a hop later so the focus's own handler has run, the view back where
// the replace found it. A list emptied and filled lands at its top (PlaylistDelta::translateIndex).
void finishPutBack(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    try {
        if (trial->focus != SIZE_MAX) playlist_manager::get()->playlist_set_focus_item(trial->timed.target, trial->focus);
        afterMs(kBetweenTrialsMs, ^{
            try {
                SimPlaylistController *controller = g_controller;
                NSInteger top = -2;
                double offset = 0;
                [controller probeAnchorIndex:&top offset:&offset];
                trial->drawWanted = trial->top >= 0 && (top != trial->top || fabs(offset - trial->offset) > 1.0);
                trial->scrollNs = nowNs();
                trial->drawsAtScroll = g_drawCount;
                if (trial->drawWanted) [controller probeScrollToPlaylistIndex:trial->top offset:trial->offset];
                waitForPutBack(trial, next);
            } catch (const std::exception &e) {
                note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
                next();
            }
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        next();
    }
}

void waitForEditStep(std::shared_ptr<EditsTrial> trial, EditStep step, dispatch_block_t next) {
    // As in waitUntilSettled: libdispatch isn't exception-transparent.
    try {
        const uint64_t now = nowNs();
        EditStepProgress progress;
        progress.flushes = g_flushMarks.load(std::memory_order_relaxed) - trial->flushesAtStep;
        progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
        progress.panelWorkOut = [g_controller probeEditWorkPending];
        progress.draws = g_drawCount - trial->drawsAtStep;
        progress.sinceLastDrawNs = progress.draws > 0 ? now - g_lastDrawNs : 0;
        if (progress.flushes > 0 && !progress.panelWorkOut && progress.draws > 0 && progress.sinceLastDrawNs >= kSettledQuietNs) {
            progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];
            progress.artRedrawPending = artRedrawPending();
        }
        const bool settled = isEditStepSettled(progress);
        if (settled || now - trial->stepNs >= kTrialTimeoutNs) {
            if (!settled) trial->timeouts++;
            const auto count = (int32_t)playlist_manager::get()->playlist_get_item_count(trial->timed.target);
            SPL_MARK(edit_e, (int32_t)step, settled ? 1 : 0, count);
            if (trial->bound) noteEditsBound(*trial, (int)step);
            if (trial->browser) noteBrowserShow(*trial, (int)step);
            trial->step++;
            afterMs(kBetweenTrialsMs, ^{
                if (step == edit_put_back) {
                    finishPutBack(trial, next);
                } else {
                    runEditStep(trial, next);
                }
            });
            return;
        }
        afterMs(kSettledPollMs, ^{
            waitForEditStep(trial, step, next);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        putBackIfReplaced(trial);
        next();
    }
}

void runEditStep(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    try {
        if (trial->step >= editStepCount(*trial)) {
            endEdits(trial, next);
            return;
        }
        auto manager = playlist_manager::get();
        if (trial->bound) trial->timed.target = playlistByGuid(trial->targetGuid);
        if (trial->browser) trial->timed.target = playlistByGuid(trial->browserGuid);
        const size_t playlist = trial->timed.target;
        // The bound variant's target is never the active one: the panel bound to it shows it whatever is. Nor is the
        // browser variant's Browser (K12).
        const size_t wanted = editsActiveWanted(*trial);
        if (manager->get_active_playlist() != wanted || playlist == SIZE_MAX || wanted == SIZE_MAX ||
            ((trial->bound || trial->browser) && wanted == playlist)) {
            note("trial_error", "index=%lu reason=%s step=%lu", (unsigned long)trial->timed.index,
                 trial->browser ? "browser_active_moved" : trial->bound ? "bound_active_moved" : "target_not_active",
                 (unsigned long)trial->step);
            putBackIfReplaced(trial);
            endEdits(trial, next);
            return;
        }
        const EditStep step = editStepAt(*trial, trial->step);
        const size_t count = manager->playlist_get_item_count(playlist);
        size_t index = SIZE_MAX;
        metadb_handle_ptr handle;
        switch (step) {
            case edit_add_end:
                if (count > 0 && manager->playlist_get_item_handle(handle, playlist, count - 1)) index = count;
                break;
            case edit_add_middle:
                if (count > 0 && manager->playlist_get_item_handle(handle, playlist, count / 2)) index = count / 2;
                break;
            case edit_remove_end:
            case edit_remove_middle:
                // Only the copy this trial added, and only if it's where it went.
                if (trial->added < count) index = trial->added;
                trial->added = SIZE_MAX;
                break;
            case edit_refresh: {
                NSInteger top = -1;
                double offset = 0;
                const size_t at = [g_controller probeAnchorIndex:&top offset:&offset] && top >= 0 ? (size_t)top : count / 2;
                if (at < count && manager->playlist_get_item_handle(handle, playlist, at)) index = at;
                break;
            }
            case edit_replace_all:
            case edit_update_content:
            case edit_same_count: {
                // Another playlist's tracks, by the spec, and never the target's own: that would be no replace. The
                // same count takes as many of them as the target has, and none if there aren't that many.
                id with = trial->timed.spec[@"replace_with"];
                std::string resolvedBy;
                const size_t source = [with isKindOfClass:[NSDictionary class]] ? resolvePlaylist(with, &resolvedBy) : SIZE_MAX;
                trial->replacement.remove_all();
                if (count > 0 && source != SIZE_MAX && source != playlist) {
                    manager->playlist_get_all_items(source, trial->replacement);
                    if (step == edit_same_count) {
                        if (trial->replacement.get_count() >= count) {
                            trial->replacement.remove_from_idx(count, trial->replacement.get_count() - count);
                        } else {
                            trial->replacement.remove_all();
                        }
                    }
                }
                if (trial->replacement.get_count() > 0) {
                    manager->playlist_get_all_items(playlist, trial->before);
                    trial->selection.resize(count);
                    manager->playlist_get_selection_mask(playlist, trial->selection);
                    trial->focus = manager->playlist_get_focus_item(playlist);
                    if (![g_controller probeAnchorIndex:&trial->top offset:&trial->offset]) trial->top = -1;
                    index = trial->replacement.get_count();
                }
                break;
            }
            case edit_put_back:
                if (trial->replaced && trial->before.get_count() > 0) index = trial->before.get_count();
                break;
            case edit_show_cold:
            case edit_show_10k:
            case edit_show_same_count:
            case edit_show_50k:
            case edit_show_200k:
                // The step's tracks from the fixtures, and none if a fixture is gone or the same count can't be had.
                browserShowItems(*trial, step, count, trial->shown);
                if (trial->shown.get_count() > 0) index = trial->shown.get_count();
                break;
        }
        if (index == SIZE_MAX) {
            trial->skipped++;
            note("edits_skipped", "index=%lu step=%d count=%lu", (unsigned long)trial->timed.index, (int)step,
                 (unsigned long)count);
            trial->step++;
            runEditStep(trial, next);
            return;
        }

        trial->stepNs = nowNs();
        trial->flushesAtStep = g_flushMarks.load(std::memory_order_relaxed);
        trial->drawsAtStep = g_drawCount;
        SPL_MARK(edit_b, (int32_t)step, (int32_t)index, (int32_t)count);
        switch (step) {
            case edit_add_end:
            case edit_add_middle:
                trial->added = manager->playlist_insert_items(playlist, index, pfc::list_single_ref_t<metadb_handle_ptr>(handle),
                                                              pfc::bit_array_false());
                break;
            case edit_remove_end:
            case edit_remove_middle:
                manager->playlist_remove_items(playlist, pfc::bit_array_one(index));
                break;
            case edit_refresh:
                // Callbacks only: the SDK's word for asking for a retitle. No file is opened or written.
                metadb_io::get()->dispatch_refresh(handle);
                break;
            case edit_replace_all:
            case edit_same_count:
                // Emptied and filled in this one block, so one flush: a replaceAll, which planRefresh can't build on.
                trial->replaced = true;
                manager->playlist_clear(playlist);
                manager->playlist_add_items(playlist, trial->replacement, pfc::bit_array_false());
                break;
            case edit_update_content:
                // The host's own diff of the two lists, with no undo point (W2: reported, not judged).
                trial->replaced = true;
                manager->playlist_update_content(playlist, trial->replacement, false);
                break;
            case edit_put_back:
                putListBack(*trial);
                break;
            case edit_show_cold:
            case edit_show_10k:
            case edit_show_same_count:
            case edit_show_50k:
            case edit_show_200k:
                // The router's Show: an undo point, the clear and the add, and the origin, in this one block (K18).
                browserShow(*trial);
                break;
        }
        // A Show the router refused changed nothing, so no flush would come: the step ends now, not at the timeout.
        if (isBrowserShow(step) && trial->showResult != (int)jl_router::Result::Done) {
            trial->timeouts++;
            SPL_MARK(edit_e, (int32_t)step, 0, (int32_t)manager->playlist_get_item_count(playlist));
            noteBrowserShow(*trial, (int)step);
            trial->step++;
            afterMs(kBetweenTrialsMs, ^{
                runEditStep(trial, next);
            });
            return;
        }
        waitForEditStep(trial, step, next);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        putBackIfReplaced(trial);
        next();
    }
}

void beginEdits(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    try {
        double load[3] = {};
        getloadavg(load, 3);
        flush(nullptr);
        trial->timed.startNs = nowNs();
        writeTrialBegin(trial->timed, trial->timed.startNs, load);
        if (trial->bound) noteEditsBound(*trial, 0);
        if (trial->browser) noteBrowserShow(*trial, 0);
        runEditStep(trial, next);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        next();
    }
}

void runEditsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            auto trial = std::make_shared<EditsTrial>();
            trial->timed.index = index;
            trial->timed.spec = spec;
            NSInteger bound = 0;
            trial->bound = integerField(spec, @"bound", &bound) && bound == 1;
            NSInteger browser = 0;
            trial->browser = !trial->bound && integerField(spec, @"browser", &browser) && browser == 1;
            if (trial->browser) {
                startBrowserEdits(trial, next);
                return;
            }
            if (!trial->bound) {
                trial->timed.target = playlist_manager::get()->get_active_playlist();
                if (!g_controller || trial->timed.target == SIZE_MAX) {
                    note("trial_error", "index=%lu reason=nothing_to_edit", (unsigned long)index);
                    next();
                    return;
                }
                beginEdits(trial, next);
                return;
            }
            // The bound variant: the spec's playlist is the target, by GUID from here, and its "active" made active if
            // it isn't, with the panel let go quiet after that before the first step.
            playlist_manager_v5::ptr manager5;
            std::string resolvedBy;
            const size_t target = resolvePlaylist(spec, &trial->timed.resolvedBy);
            id activeSpec = spec[@"active"];
            const size_t active = [activeSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(activeSpec, &resolvedBy) : SIZE_MAX;
            if (!g_controller || target == SIZE_MAX || active == SIZE_MAX || target == active ||
                !playlist_manager_v5::tryGet(manager5)) {
                note("trial_error", "index=%lu reason=bound_nothing_to_edit", (unsigned long)index);
                next();
                return;
            }
            trial->timed.target = target;
            trial->targetGuid = manager5->playlist_get_guid(target);
            trial->activeGuid = manager5->playlist_get_guid(active);
            trial->refs.f10k = playlistGuidText(target);
            trial->refs.f50k = playlistGuidText(active);
            auto manager = playlist_manager::get();
            if (manager->get_active_playlist() == active) {
                beginEdits(trial, next);
                return;
            }
            manager->set_active_playlist(active);
            waitForPanelQuiet(nowNs(), ^{
                beginEdits(trial, next);
            });
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- Trial kind "return": what's on the layer when the list comes back to rows it left. ---
//
// A layer keeps what it drew, so a scroll away and back can bring no draw at all, and a plan is only made in a
// draw. So the list goes to R, whose covers nothing has asked for, and one draw puts their placeholders on the
// layer. It leaves for S before they can come, waits for all that's out, and scrolls back to R exactly. What
// it asks then is what's on the layer, from what the draws painted, as there may be no draw to ask. The report
// reads it from the end line. The label has to start each sample with no art store and slow its fetches, which
// measure_open_path.sh sees to: see "Art after a return" in docs/OPEN_PATH_PROBE.md.

// Against a fetch that the label's delay makes much longer than this: the store's reads have come back and
// the first loads have started, and none has answered. So what started lands while it's away, and what hadn't
// is withdrawn. With the slots free that's up to kArtLoadSlots.total loads, 8 (4 under a plan's art_slots of 4,4), in
// view first, then overscan while fewer than 4 are background: with 5 in view, up to 3 of R's overscan keys start and
// land (BC-F). What's withdrawn is the rest of R's overscan, and a cover in view only past the 8th. The report reads
// the plan after the return for what's asked for again.
constexpr NSInteger kReturnHoldMs = 30;
constexpr int64_t kReturnDrawPollMs = 1;

struct ReturnRun {
    TimedTrial trial;
    ReturnPlaces places;
    NSInteger holdMs = kReturnHoldMs;
    std::vector<NSInteger> groupsAtR;
    int32_t rectsAtR = 0;
    int32_t heldAtR = 0;
    int32_t landedCover = 0;
    int32_t landedNoArt = 0;
    int32_t noAnswer = 0;
    uint64_t drawsAtStep = 0;  // since the last scroll
    uint64_t stepNs = 0;
    const char *awayStatus = "settled";
    bool backOk = false;
    dispatch_block_t next = nil;
};
using ReturnRunPtr = std::shared_ptr<ReturnRun>;

void returnStep(const ReturnRunPtr &run, NS_NOESCAPE dispatch_block_t step) {
    // As in waitUntilSettled: libdispatch isn't exception-transparent.
    try {
        step();
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->trial.index, e.what());
        run->next();
    }
}

ReturnArt returnArtOfGroup(SimPlaylistController *controller, NSInteger group) {
    BOOL held = NO;
    BOOL noArt = NO;
    [controller probeArtForGroup:group held:&held noArt:&noArt];
    return held ? ReturnArt::Cover : noArt ? ReturnArt::NoArt : ReturnArt::Nothing;
}

struct ReturnTally {
    int32_t rects = 0;
    int32_t covers = 0;
    int32_t noArt = 0;
    int32_t stale = 0;
    int32_t unanswered = 0;
};

// Each art rect in view, by what the draws so far have painted there, against what memory has for its cover.
ReturnTally tallyReturnRects(SimPlaylistController *controller) {
    SimPlaylistView *view = controller.playlistView;
    const NSRect visible = view.visibleRect;
    __block ReturnTally tally;
    [view probeEachArtRectInView:^(NSInteger group, NSRect rect) {
        const NSRect inView = NSIntersectionRect(rect, visible);
        if (NSIsEmptyRect(inView)) return;
        tally.rects++;
        const auto found = g_artShown.find(group);
        const bool painted = found != g_artShown.end() && artRectIsShown(found->second, NSMinY(inView), NSMaxY(inView));
        switch (returnRectVerdict(painted, painted && found->second.image, returnArtOfGroup(controller, group))) {
            case ReturnRect::Cover: tally.covers++; break;
            case ReturnRect::NoArt: tally.noArt++; break;
            case ReturnRect::Stale: tally.stale++; break;
            case ReturnRect::Unanswered: tally.unanswered++; break;
        }
    }];
    return tally;
}

// What's really on the layer, which cacheDisplayInRect: can't show as it draws again. The function is gone from
// the SDK headers, so by name. It needs no permission for this process's own window. Next to the plan, as
// it shows the library, and outside any timing: the trial has ended, or isn't timed.
// The window's image, or null with why under tag. The caller releases it.
CGImageRef captureWindowImage(NSWindow *window, const char *tag) {
    typedef CGImageRef (*WindowListCreateImage)(CGRect, uint32_t, uint32_t, uint32_t);
    constexpr uint32_t kListIncludingWindow = 8;
    constexpr uint32_t kImageBoundsIgnoreFraming = 1;
    const auto capture = (WindowListCreateImage)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    if (!capture || !window) {
        note(tag, "status=failed reason=%s", capture ? "no_window" : "no_function");
        return nullptr;
    }
    CGImageRef image = capture(CGRectNull, kListIncludingWindow, (uint32_t)window.windowNumber, kImageBoundsIgnoreFraming);
    if (!image) note(tag, "status=failed reason=no_image");
    return image;
}

// The image as a PNG next to the plan, and its line under tag, tail (" key=value ...") at the end of a written one's.
void writeImagePng(CGImageRef image, const char *name, const char *tag, const std::string &tail = std::string()) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    const size_t width = CGImageGetWidth(image);
    const size_t height = CGImageGetHeight(image);
    const std::string path = directoryOf(g_planPath) + "/" + name;
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (!data || ![data writeToFile:@(path.c_str()) atomically:YES]) {
        note(tag, "status=failed reason=no_file");
        return;
    }
    note(tag, "status=ok file=%s w=%zu h=%zu%s", name, width, height, tail.c_str());
}

void writeWindowPng(SimPlaylistController *controller, const char *name, const char *tag) {
    CGImageRef image = captureWindowImage(controller.playlistView.window, tag);
    if (!image) return;
    writeImagePng(image, name, tag);
    CGImageRelease(image);
}

void writeReturnWindowPng(SimPlaylistController *controller, NSUInteger index) {
    char name[64];
    snprintf(name, sizeof(name), "return-%lu.png", (unsigned long)index);
    writeWindowPng(controller, name, "return_png");
}

void endReturn(const ReturnRunPtr &run, const char *status) {
    SimPlaylistController *controller = g_controller;
    const ReturnTally tally = controller ? tallyReturnRects(controller) : ReturnTally();
    SPL_MARK(ret_e, tally.rects, tally.covers, tally.stale + tally.unanswered);
    const uint64_t endNs = nowNs();
    const bool activeOk = run->trial.target == playlist_manager::get()->get_active_playlist();
    flush(nullptr);
    noteAt("trial_end", endNs,
           "index=%lu kind=return status=%s away_status=%s elapsed_ms=%llu draws=%llu draws_back=%llu rects=%d covers=%d no_art=%d stale=%d unanswered=%d rects_at_r=%d held_at_r=%d landed=%d landed_no_art=%d no_answer=%d back_ok=%d art_pending=%lu active_ok=%d",
           (unsigned long)run->trial.index, status, run->awayStatus, (endNs - run->trial.startNs) / NSEC_PER_MSEC,
           g_drawCount - run->trial.drawsAtStart, g_drawCount - run->drawsAtStep, tally.rects, tally.covers, tally.noArt,
           tally.stale, tally.unanswered, run->rectsAtR, run->heldAtR, run->landedCover, run->landedNoArt, run->noAnswer,
           run->backOk ? 1 : 0, (unsigned long)[[AlbumArtCache sharedCache] probePendingLoadCount], activeOk ? 1 : 0);
    if (controller) writeReturnWindowPng(controller, run->trial.index);
    afterMs(kBetweenTrialsMs, run->next);
}

// From here to returnWaitAtR the run goes by value. A block captures a reference as a reference, with no share of
// the run, so one that outlives the call would read a shared_ptr that's gone.
void returnWaitAtBack(ReturnRunPtr run) {
    returnStep(run, ^{
        const uint64_t now = nowNs();
        // A key a draw has found neither held nor wanted is on its way into a plan, so that counts as waiting.
        const uint64_t pending = [[AlbumArtCache sharedCache] probePendingLoadCount] + ([g_controller probeArtPlanStale] ? 1 : 0);
        if (isReturnSettled(now - run->stepNs, pending, artRedrawPending(), now - g_lastDrawNs)) {
            endReturn(run, "settled");
        } else if (now - run->stepNs >= kTrialTimeoutNs) {
            endReturn(run, "timeout");
        } else {
            afterMs(kSettledPollMs, ^{
                returnWaitAtBack(run);
            });
        }
    });
}

void returnGoBack(ReturnRunPtr run) {
    SimPlaylistController *controller = g_controller;
    if (!controller) {
        endReturn(run, "timeout");
        return;
    }
    for (const NSInteger group : run->groupsAtR) {
        switch (returnArtOfGroup(controller, group)) {
            case ReturnArt::Cover: run->landedCover++; break;
            case ReturnArt::NoArt: run->landedNoArt++; break;
            case ReturnArt::Nothing: run->noAnswer++; break;
        }
    }
    SPL_MARK(ret_back, run->landedCover, run->landedNoArt, run->noAnswer);
    run->drawsAtStep = g_drawCount;
    run->stepNs = nowNs();
    [controller probeScrollBy:run->places.r - [controller probeScrollY]];
    run->backOk = [controller probeScrollY] == run->places.r;
    afterMs(kSettledPollMs, ^{
        returnWaitAtBack(run);
    });
}

void returnWaitAway(ReturnRunPtr run) {
    returnStep(run, ^{
        const uint64_t now = nowNs();
        AlbumArtCache *cache = [AlbumArtCache sharedCache];
        const bool done = isReturnAwayDone(g_drawCount - run->drawsAtStep, [cache probeLoadsOutCount], [cache probePendingLoadCount],
                                           artRedrawPending(), now - g_lastDrawNs);
        if (done || now - run->stepNs >= kTrialTimeoutNs) {
            if (!done) run->awayStatus = "timeout";
            returnGoBack(run);
        } else {
            afterMs(kSettledPollMs, ^{
                returnWaitAway(run);
            });
        }
    });
}

void returnLeaveR(ReturnRunPtr run) {
    returnStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endReturn(run, "timeout");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        const NSRect visible = view.visibleRect;
        [view probeEachArtRectInView:^(NSInteger group, NSRect rect) {
            if (NSIsEmptyRect(NSIntersectionRect(rect, visible))) return;
            run->groupsAtR.push_back(group);
            run->rectsAtR++;
            if (returnArtOfGroup(controller, group) != ReturnArt::Nothing) run->heldAtR++;
        }];
        SPL_MARK(ret_left, run->rectsAtR, run->heldAtR, (int32_t)run->holdMs);
        run->drawsAtStep = g_drawCount;
        run->stepNs = nowNs();
        [controller probeScrollBy:run->places.s - [controller probeScrollY]];
        afterMs(kSettledPollMs, ^{
            returnWaitAway(run);
        });
    });
}

void returnWaitAtR(ReturnRunPtr run) {
    returnStep(run, ^{
        if (g_drawCount != run->drawsAtStep) {
            afterMs(run->holdMs, ^{
                returnLeaveR(run);
            });
        } else if (nowNs() - run->stepNs >= kTrialTimeoutNs) {
            endReturn(run, "timeout");
        } else {
            afterMs(kReturnDrawPollMs, ^{
                returnWaitAtR(run);
            });
        }
    });
}

void runReturnTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        auto run = std::make_shared<ReturnRun>();
        run->trial.index = index;
        run->trial.spec = spec;
        run->next = next;
        returnStep(run, ^{
            SimPlaylistController *controller = g_controller;
            run->trial.target = playlist_manager::get()->get_active_playlist();
            if (!controller || run->trial.target == SIZE_MAX) {
                note("trial_error", "index=%lu reason=nothing_to_scroll", (unsigned long)index);
                next();
                return;
            }
            SimPlaylistView *view = controller.playlistView;
            const double startY = [controller probeScrollY];
            const double screen = NSHeight(view.visibleRect);
            run->places = returnPlaces(startY, screen, NSHeight(view.bounds));
            if (!run->places.fits) {
                note("trial_error", "index=%lu reason=list_too_short", (unsigned long)index);
                next();
                return;
            }
            integerField(spec, @"hold_ms", &run->holdMs);

            double load[3] = {};
            getloadavg(load, 3);
            flush(nullptr);
            run->trial.startNs = nowNs();
            writeTrialBegin(run->trial, run->trial.startNs, load);
            run->trial.drawsAtStart = g_drawCount;
            SPL_MARK(ret_b, (int32_t)run->places.r, (int32_t)run->places.s, (int32_t)screen);
            run->drawsAtStep = g_drawCount;
            run->stepNs = nowNs();
            [controller probeScrollBy:run->places.r - startY];
            returnWaitAtR(run);
        });
    });
}

// --- Trial kind "fixtures": the large grouped playlists, in this sandbox only. ---
//
// Each fixture is a new playlist holding the sources' tracks, in order, cut at its size. The
// sources are only read, and the fixture is never made active here. Nothing is removed, and
// the run copy goes with the rest: Scripts/measure_open_path.sh --fixtures moves the fixtures
// into base with probe_sandbox.sh promote-fixtures.

// True if the fixture is there at the size asked for.
bool createFixture(NSDictionary *fixture) {
    auto manager = playlist_manager::get();
    const std::string label = tokenField(fixture, @"label");
    NSString *name = stringField(fixture, @"name");
    NSInteger size = 0;
    id sources = fixture[@"sources"];
    if (name.length == 0 || !integerField(fixture, @"items", &size) || size <= 0 ||
        ![sources isKindOfClass:[NSArray class]]) {
        note("fixture", "label=%s status=bad_spec", label.c_str());
        return false;
    }
    const size_t existing = manager->find_playlist(name.UTF8String);
    if (existing != SIZE_MAX) {
        const size_t items = manager->playlist_get_item_count(existing);
        note("fixture", "label=%s status=exists items=%zu", label.c_str(), items);
        return items == (size_t)size;
    }

    metadb_handle_list content;
    NSUInteger used = 0;
    for (id source in (NSArray *)sources) {
        if (content.get_count() >= (size_t)size) break;
        if (![source isKindOfClass:[NSDictionary class]]) {
            note("fixture", "label=%s status=bad_spec", label.c_str());
            return false;
        }
        std::string resolvedBy;
        const size_t playlist = resolvePlaylist(source, &resolvedBy);
        if (playlist == SIZE_MAX) {
            note("fixture", "label=%s status=source_missing source=%lu", label.c_str(), (unsigned long)used);
            return false;
        }
        metadb_handle_list items;
        manager->playlist_get_all_items(playlist, items);
        const size_t wanted = (size_t)size - content.get_count();
        const size_t taken = MIN(wanted, items.get_count());
        for (size_t i = 0; i < taken; i++) content.add_item(items[i]);
        note("fixture", "label=%s source=%lu resolved_by=%s items=%zu taken=%zu", label.c_str(), (unsigned long)used,
             resolvedBy.c_str(), items.get_count(), taken);
        used++;
    }
    if (content.get_count() != (size_t)size) {
        note("fixture", "label=%s status=short items=%zu wanted=%ld", label.c_str(), content.get_count(), (long)size);
        return false;
    }
    const size_t created = manager->create_playlist(name.UTF8String, pfc_infinite, pfc_infinite);
    manager->playlist_add_items(created, content, pfc::bit_array_false());
    note("fixture", "label=%s status=created items=%zu sources=%lu playlist=%zu", label.c_str(),
         manager->playlist_get_item_count(created), (unsigned long)used, created);
    return true;
}

void runFixturesTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        bool ok = true;
        id fixtures = spec[@"fixtures"];
        try {
            if (![fixtures isKindOfClass:[NSArray class]] || ((NSArray *)fixtures).count == 0) {
                note("fixture", "status=bad_spec");
                ok = false;
            } else {
                for (id fixture in (NSArray *)fixtures) {
                    if (![fixture isKindOfClass:[NSDictionary class]] || !createFixture(fixture)) ok = false;
                }
            }
        } catch (const std::exception &e) {
            note("fixture", "status=error error=%s", e.what());
            ok = false;
        }
        note("trial_end", "index=%lu status=%s", (unsigned long)index, ok ? "ok" : "error");
        next();
    });
}

// --- Trial kind "shots": the reference set, drawn offscreen. ---
//
// One shot panel, a real SimPlaylistController in a private window that is never shown, at a fixed
// size and rendered at 2x with cacheDisplayInRect:, whatever the display. See
// docs/OPEN_PATH_PROBE.md, "Reference shots".
//
// Each shot says what it wants, in full: a playlist, settings, an appearance, a position, and
// perhaps a selection, a playing row or a queue entry, and from W17 a band or an echo row. So any subset of a set can
// run alone. Its steps, each only once the one before has settled:
//   1. Switch to the playlist, if it isn't active. Wait for the layout. A shot panel bound by jl_bind (the roles set's,
//      W17) shows its own playlist whichever is active: the shot's has to be that one, and nothing is switched.
//   2. Apply settings and appearance, if they differ from the last shot's. Wait for the layout: a
//      change with no detection in it ends with the panel's settings_applied, one with detection
//      with its groups_complete.
//   3. Scroll to the position, and set the selection, playing row or queue entry, the band's state and text
//      (-probeSetBandText:state:) and the echo row (-probeSetEchoIndex:).
//   4. Render until the art is in: a render asks for art, and a render with no group still loading
//      and no load pending says it has arrived (isShotArtSettled).
//   5. Render, and again 500 ms later. They must match byte for byte, or the shot is "unstable".
//      Write the second one, with its art rects.
//   6. Undo the selection, playing row, queue entry, band and echo, and log the "# shot" line.
//
// The real panels are detached first (probeDetachFromHost), so the shot panel is the only one that
// rebuilds: the settled tests read process-wide counts, the real panels would pay for every step,
// and their art would share the shot panel's cache. They stay on screen as they were.
//
// Settings go through the config overlay (ConfigHelper.h), which stays on until the process ends,
// so no write of the shot panel's reaches config.sqlite either. A timeout never settles a shot: it
// says so in its status, and the capture script refuses to trust it.
//
// A block holds a reference variable as an address: it copies nothing and keeps nothing alive. So a
// function that makes a block takes run and shot by value. Elsewhere a reference only has to last
// the call.

constexpr CGFloat kShotWidthPt = 1280;
constexpr CGFloat kShotHeightPt = 800;
constexpr NSInteger kShotScale = 2;
constexpr int64_t kShotSecondRenderMs = 500;
constexpr int64_t kShotPollMs = 100;
constexpr int64_t kShotHopMs = 50;
// Shows the subgroup row with the group's header above it.
constexpr double kShotSubgroupLeadPt = 120;

// What the latest render of the shot panel drew in the art column. Main thread.
struct ShotDrawNote {
    unsigned noImage = 0;
    unsigned loading = 0;
    unsigned art = 0;
    long artPixels = 0;  // The widest or tallest cover drawn, which says what it was decoded to
    std::vector<PixelRect> rects;
};
ShotDrawNote g_shotDraw;
__unsafe_unretained SimPlaylistView *g_shotView = nil;  // cleared before the panel goes
unsigned g_perturbations = 0;  // h_metadb, the item marks and b_edits (W4): one a flush for each kind it carries

// Never freed: a background save can still write while static destructors run at exit.
ConfigOverlay &configOverlay() {
    static ConfigOverlay *overlay = new ConfigOverlay();
    return *overlay;
}

struct ShotsRun {
    NSUInteger trialIndex = 0;
    NSArray<NSDictionary *> *shots = nil;
    NSUInteger nextShot = 0;
    NSString *directory = nil;
    NSWindow *window = nil;
    SimPlaylistController *controller = nil;
    NSDictionary *baseSettings = nil;
    NSDictionary *settings = nil;  // what's in the overlay now
    NSString *appearance = nil;
    NSMutableDictionary<NSNumber *, NSArray<NSNumber *> *> *savedAnchors = nil;  // playlist -> index, offset
    dispatch_block_t done = nil;
    unsigned written = 0;
    unsigned failed = 0;
};
using ShotsRunPtr = std::shared_ptr<ShotsRun>;

struct Shot {
    NSDictionary *spec = nil;
    std::string name;
    size_t playlist = SIZE_MAX;
    uint64_t startNs = 0;
    bool finished = false;
    NSInteger topIndex = -1;
    double topOffset = 0;
    unsigned perturbationsAtStart = 0;
    ShotArtProgress art;
    uint64_t artStartNs = 0;
    NSBitmapImageRep *firstRender = nil;
    std::shared_ptr<pfc::bit_array_bittable> savedSelection;
    bool playingSet = false;
    bool queued = false;
    size_t queueIndex = 0;
    // grid_open (Y11): the shot opened a Grid group, which its end closes again.
    bool gridOpened = false;
    // band and echo (W17): the shot set the band or the echo row, which its end reads again or clears.
    bool bandSet = false;
    bool echoSet = false;
    // From its settings step on, for classes= and rebuilds=: a playlist switch before it isn't counted.
    bool settingsStepReached = false;
    uint64_t rebuildsAtSettings = 0;
    uint64_t jobsAtSettings = 0;
};
using ShotPtr = std::shared_ptr<Shot>;

void runNextShot(const ShotsRunPtr &run);
void shotStepSettings(const ShotsRunPtr &run, const ShotPtr &shot);
void shotStepPosition(ShotsRunPtr run, ShotPtr shot);
void shotWaitForArt(ShotsRunPtr run, ShotPtr shot);

NSBitmapImageRep *renderShotPanel(const ShotsRunPtr &run) {
    g_shotDraw = ShotDrawNote();
    NSView *root = run->controller.view;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)kShotWidthPt * kShotScale
                                                                    pixelsHigh:(NSInteger)kShotHeightPt * kShotScale
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:32];
    // Forces 2x whatever the display. Cleared, because what the panel leaves undrawn, as under the
    // glass shot, would otherwise be whatever the allocation held.
    rep.size = NSMakeSize(kShotWidthPt, kShotHeightPt);
    memset(rep.bitmapData, 0, (size_t)rep.bytesPerRow * (size_t)rep.pixelsHigh);
    [run->window layoutIfNeeded];
    [root.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
    }];
    return rep;
}

bool rendersMatch(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    if (a.bytesPerRow != b.bytesPerRow || a.pixelsHigh != b.pixelsHigh) return false;
    return memcmp(a.bitmapData, b.bitmapData, (size_t)a.bytesPerRow * (size_t)a.pixelsHigh) == 0;
}

// One colour from corner to corner means the hierarchy didn't render offscreen (D22).
bool renderIsBlank(NSBitmapImageRep *rep) {
    const size_t rowBytes = (size_t)rep.bytesPerRow;
    const size_t width = (size_t)rep.pixelsWide;
    const unsigned char *data = rep.bitmapData;
    for (size_t y = 0; y < (size_t)rep.pixelsHigh; y++) {
        const unsigned char *row = data + y * rowBytes;
        for (size_t x = 0; x < width; x++) {
            if (memcmp(row + x * 4, data, 4) != 0) return false;
        }
    }
    return true;
}

// The PNG and its art rects. Only the out folder: the driver moves them once its checks have passed.
bool writeShotFiles(const ShotsRunPtr &run, const ShotPtr &shot, NSBitmapImageRep *rep) {
    NSString *name = @(shot->name.c_str());
    NSString *png = [run->directory stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (!data || ![data writeToFile:png atomically:YES]) return false;
    NSString *rects = [run->directory stringByAppendingPathComponent:[name stringByAppendingString:@".art.tsv"]];
    FILE *file = fopen(rects.fileSystemRepresentation, "w");
    if (!file) return false;
    fprintf(file, "# x\ty\tw\th: art rects in image pixels, origin at the top left\n");
    for (const PixelRect &rect : g_shotDraw.rects) {
        fprintf(file, "%d\t%d\t%d\t%d\n", rect.x, rect.y, rect.w, rect.h);
    }
    return fclose(file) == 0;
}

// Ends a shot. status is "ok" or says what went wrong; a shot whose files were written says so
// separately, by written=. Undoes what the shot set, then a hop so its callbacks land before the
// next shot.
void finishShot(ShotsRunPtr run, ShotPtr shot, const char *status, bool written = false) {
    if (shot->finished) return;
    shot->finished = true;
    if (strcmp(status, "ok") != 0) run->failed++;
    if (written) run->written++;

    SimPlaylistView *view = run->controller.playlistView;
    auto manager = playlist_manager::get();
    const NSInteger groups = [view probeGroupCount];
    const NSInteger subgroups = [view probeSubgroupCount];
    const unsigned long selected = (unsigned long)[view probeSelectedCount];
    const NSInteger playing = [view probePlayingIndex];
    const size_t queue = manager->queue_get_count();
    // What the shot's settings step and everything after it set off: the classes its settings_applied said (0 for a shot
    // that changed no setting), and its opens of the list and detection jobs started, rebuild_b and job_compile_b. 0 for
    // both if it ended before that step.
    const unsigned classes = shot->settingsStepReached ? g_settingsClassesSeen.load(std::memory_order_relaxed) : 0;
    const unsigned long long rebuilds =
        shot->settingsStepReached ? (g_rebuildsBegun.load(std::memory_order_relaxed) - shot->rebuildsAtSettings) +
                                        (g_jobsBegun.load(std::memory_order_relaxed) - shot->jobsAtSettings)
                                  : 0;
    // The settings' display style as the shot panel's view took it (DisplayStyle.h), -1 with no view.
    const long long style = view ? (long long)[view probeDisplayStyle] : -1;
    // Grid's open group (Y11), by its first track: -1 for none, and with no view.
    const long gridOpen = view ? (long)[view probeGridOpenStart] : -1;
    note("shot",
         "name=%s status=%s written=%d no_image=%u loading=%u art=%u art_rects=%zu art_bucket=%d art_px=%ld top_index=%ld top_offset=%.2f groups=%ld subgroups=%ld selected=%lu playing=%ld queue=%zu perturbed=%u pending=%lu elapsed_ms=%llu classes=%u rebuilds=%llu style=%lld grid_open=%ld",
         shot->name.c_str(), status, written ? 1 : 0, g_shotDraw.noImage, g_shotDraw.loading, g_shotDraw.art,
         g_shotDraw.rects.size(), view.artPixels, g_shotDraw.artPixels, (long)shot->topIndex, shot->topOffset, (long)groups, (long)subgroups, selected,
         (long)playing, queue, g_perturbations - shot->perturbationsAtStart,
         (unsigned long)[[AlbumArtCache sharedCache] probePendingLoadCount],
         (nowNs() - shot->startNs) / NSEC_PER_MSEC, classes, rebuilds, style, gridOpen);

    try {
        if (shot->savedSelection) {
            manager->playlist_set_selection(shot->playlist, pfc::bit_array_true(), *shot->savedSelection);
        }
        if (shot->playingSet) [view probeSetPlayingIndex:-1];
        if (shot->queued) manager->queue_remove_mask(pfc::bit_array_one(shot->queueIndex));
        // A tile's click again on the group that's open closes it, so the next shot starts with none.
        if (shot->gridOpened && [view probeGridOpenStart] >= 0) [view probeGridToggleGroupAt:[view probeGridOpenStart]];
        if (shot->echoSet) [view probeSetEchoIndex:-1];
        if (shot->bandSet) [run->controller probeSetBandText:nil state:nil];
    } catch (const std::exception &e) {
        note("shot_error", "name=%s undo_error=%s", shot->name.c_str(), e.what());
    }
    flush(nullptr);
    afterMs(kShotHopMs, ^{
        runNextShot(run);
    });
}

// A step's own turn on the main queue. An SDK exception ends the shot, not the host: this runs under
// libdispatch, which isn't exception-transparent.
void shotStep(const ShotsRunPtr &run, const ShotPtr &shot, const std::function<void()> &step) {
    if (shot->finished) return;
    try {
        step();
    } catch (const std::exception &e) {
        note("shot_error", "name=%s error=%s", shot->name.c_str(), e.what());
        finishShot(run, shot, "error");
    }
}

struct LayoutMark {
    uint64_t rebuilds = 0;
    uint64_t completions = 0;
    uint64_t settingsApplied = 0;
    uint64_t startNs = 0;
};

LayoutMark markLayoutStart() {
    LayoutMark mark;
    mark.rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed);
    mark.completions = g_completions.load(std::memory_order_relaxed);
    mark.settingsApplied = g_settingsApplied.load(std::memory_order_relaxed);
    mark.startNs = nowNs();
    return mark;
}

// Calls done(true) once what began at the mark has settled, or done(false) after the trial timeout.
// A hop after it settles: a deferred scroll restore was queued before the completion signal, and it
// has to run before a shot scrolls for itself.
void waitForShotLayout(LayoutMark mark, std::function<void(bool)> done) {
    ShotLayoutProgress progress;
    progress.rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed) - mark.rebuilds;
    progress.completions = g_completions.load(std::memory_order_relaxed) - mark.completions;
    progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
    progress.settingsApplied = g_settingsApplied.load(std::memory_order_relaxed) - mark.settingsApplied;
    if (isShotLayoutSettled(progress)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            done(true);
        });
        return;
    }
    if (nowNs() - mark.startNs >= kTrialTimeoutNs) {
        done(false);
        return;
    }
    afterMs(kShotPollMs, ^{
        waitForShotLayout(mark, done);
    });
}

void shotFinalRenders(ShotsRunPtr run, ShotPtr shot, const char *statusSoFar) {
    shot->firstRender = renderShotPanel(run);
    const std::string status = statusSoFar;
    afterMs(kShotSecondRenderMs, ^{
        shotStep(run, shot, [&] {
            NSBitmapImageRep *second = renderShotPanel(run);
            const bool stable = rendersMatch(shot->firstRender, second);
            const bool blank = renderIsBlank(second);
            shot->firstRender = nil;
            const bool written = writeShotFiles(run, shot, second);
            const char *finalStatus = status.c_str();
            if (!written) {
                finalStatus = "write_failed";
            } else if (status == "ok") {
                if (blank) {
                    finalStatus = "blank";
                } else if (!stable) {
                    finalStatus = "unstable";
                }
            }
            finishShot(run, shot, finalStatus, written);
        });
    });
}

void shotWaitForArt(ShotsRunPtr run, ShotPtr shot) {
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    // A render with a load pending would only show the placeholder again.
    if ([cache probePendingLoadCount] == 0) {
        renderShotPanel(run);
        shot->art.renders++;
        shot->art.loading = g_shotDraw.loading;
        // After the render, which is what asks for art. A stale plan is a key owed a load, and it may
        // be drawing the cover at another size until then, which isn't a placeholder. A size still
        // holding is the same: it hasn't asked, and it draws what it has.
        shot->art.pending = [cache probePendingLoadCount] + ([run->controller probeArtPlanStale] ? 1 : 0) +
                            ([run->controller probeArtSizeHolding] ? 1 : 0);
        if (isShotArtSettled(shot->art)) {
            shotFinalRenders(run, shot, "ok");
            return;
        }
    }
    if (nowNs() - shot->artStartNs >= kTrialTimeoutNs) {
        shotFinalRenders(run, shot, "art_timeout");
        return;
    }
    afterMs(kShotPollMs, ^{
        shotStep(run, shot, [&] { shotWaitForArt(run, shot); });
    });
}

// The first track in view, by the position the panel reports, plus a plan's offset. So a shot's
// state lands in the rows it shows, whatever the position is.
size_t shotItem(const Shot &shot, NSDictionary *fields, size_t items, bool *ok) {
    NSInteger offset = 0;
    *ok = [fields isKindOfClass:[NSDictionary class]] && integerField(fields, @"offset", &offset) && shot.topIndex >= 0 &&
          offset >= 0 && (size_t)(shot.topIndex + offset) < items;
    return *ok ? (size_t)(shot.topIndex + offset) : 0;
}

// False if the shot has ended.
bool applyShotState(const ShotsRunPtr &run, const ShotPtr &shot) {
    auto manager = playlist_manager::get();
    const size_t items = manager->playlist_get_item_count(shot->playlist);
    bool ok = true;

    id select = shot->spec[@"select"];
    if (select) {
        const size_t first = shotItem(*shot, select, items, &ok);
        NSInteger count = 0;
        if (!ok || !integerField(select, @"count", &count) || count <= 0 || first + (size_t)count > items) {
            finishShot(run, shot, "bad_select");
            return false;
        }
        shot->savedSelection = std::make_shared<pfc::bit_array_bittable>(items);
        manager->playlist_get_selection_mask(shot->playlist, *shot->savedSelection);
        manager->playlist_set_selection(shot->playlist, pfc::bit_array_true(), pfc::bit_array_range(first, (size_t)count));
    }

    id playing = shot->spec[@"playing"];
    if (playing) {
        const size_t item = shotItem(*shot, playing, items, &ok);
        if (!ok) {
            finishShot(run, shot, "bad_playing");
            return false;
        }
        shot->playingSet = true;
        [run->controller.playlistView probeSetPlayingIndex:(NSInteger)item];
    }

    id queue = shot->spec[@"queue"];
    if (queue) {
        const size_t item = shotItem(*shot, queue, items, &ok);
        if (!ok) {
            finishShot(run, shot, "bad_queue");
            return false;
        }
        shot->queueIndex = manager->queue_get_count();
        manager->queue_add_item_playlist(shot->playlist, item);
        shot->queued = true;
    }

    // Y11: Grid's open group, as a plain click on that track's tile opens it, its tile row kept where the position put it.
    // Only in Grid, and only a detected group's: anything else ends the shot.
    id gridOpen = shot->spec[@"grid_open"];
    if (gridOpen) {
        const size_t item = shotItem(*shot, gridOpen, items, &ok);
        SimPlaylistView *view = run->controller.playlistView;
        if (!ok || [view probeGridOpenStart] >= 0 || ![view probeGridToggleGroupAt:(NSInteger)item]) {
            finishShot(run, shot, "bad_grid_open");
            return false;
        }
        shot->gridOpened = true;
    }

    // W17's roles set: the band as it says a state (its probe name) with a text, as the panel would set it, which needs a
    // panel with a band (a jl_bind panel's); and the echo row, as the playing row is set, since nothing plays here.
    id band = shot->spec[@"band"];
    if (band) {
        NSString *state = [band isKindOfClass:[NSDictionary class]] ? stringField(band, @"state") : nil;
        NSString *text = [band isKindOfClass:[NSDictionary class]] ? stringField(band, @"text") : nil;
        if (!state || !text || ![run->controller probeSetBandText:text state:state]) {
            finishShot(run, shot, "bad_band");
            return false;
        }
        shot->bandSet = true;
    }
    id echo = shot->spec[@"echo"];
    if (echo) {
        const size_t item = shotItem(*shot, echo, items, &ok);
        if (!ok) {
            finishShot(run, shot, "bad_echo");
            return false;
        }
        shot->echoSet = true;
        [run->controller.playlistView probeSetEchoIndex:(NSInteger)item];
    }
    return true;
}

void shotStepPosition(ShotsRunPtr run, ShotPtr shot) {
    SimPlaylistController *controller = run->controller;
    NSString *position = stringField(shot->spec, @"position");
    if ([position isEqualToString:@"top"]) {
        [controller probeScrollToTop];
    } else if ([position isEqualToString:@"saved"]) {
        NSArray<NSNumber *> *anchor = run->savedAnchors[@(shot->playlist)];
        if (!anchor) {
            finishShot(run, shot, "no_saved_anchor");
            return;
        }
        [controller probeScrollToPlaylistIndex:anchor[0].integerValue offset:anchor[1].doubleValue];
    } else if ([position isEqualToString:@"subgroup"]) {
        const NSInteger first = [controller.playlistView probeFirstSubgroupPlaylistIndex];
        if (first < 0) {
            finishShot(run, shot, "no_subgroup");
            return;
        }
        [controller probeScrollToPlaylistIndex:first offset:-kShotSubgroupLeadPt];
    } else {
        finishShot(run, shot, "bad_position");
        return;
    }
    [controller probeAnchorIndex:&shot->topIndex offset:&shot->topOffset];

    if (!applyShotState(run, shot)) return;

    // The host's selection and queue callbacks fan out a main-queue hop later.
    shot->artStartNs = nowNs();
    afterMs(kShotHopMs, ^{
        shotStep(run, shot, [&] { shotWaitForArt(run, shot); });
    });
}

NSAppearance *shotAppearance(NSString *name) {
    return [NSAppearance appearanceNamed:[name isEqualToString:@"aqua"] ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
}

// Numbers are ints and strings are strings in the store, so here too. A key it doesn't know how to
// hold is logged: the shot would show the wrong thing otherwise.
void writeShotSettings(NSDictionary *from, NSDictionary *to) {
    for (NSString *key in from) {
        if (!to[key]) configOverlay().remove(key.UTF8String);
    }
    for (NSString *key in to) {
        id value = to[key];
        if ([value isKindOfClass:[NSNumber class]]) {
            configOverlay().writeInt(key.UTF8String, [(NSNumber *)value longLongValue]);
        } else if ([value isKindOfClass:[NSString class]]) {
            configOverlay().writeString(key.UTF8String, [(NSString *)value UTF8String]);
        } else {
            note("shot_error", "bad_setting key=%s", key.UTF8String);
        }
    }
}

void shotStepSettings(const ShotsRunPtr &run, const ShotPtr &shot) {
    // classes= and rebuilds= count from here, whether or not this shot changes a setting.
    shot->settingsStepReached = true;
    shot->rebuildsAtSettings = g_rebuildsBegun.load(std::memory_order_relaxed);
    shot->jobsAtSettings = g_jobsBegun.load(std::memory_order_relaxed);
    g_settingsClassesSeen.store(0, std::memory_order_relaxed);
    NSMutableDictionary *wanted = [run->baseSettings mutableCopy];
    id own = shot->spec[@"settings"];
    if ([own isKindOfClass:[NSDictionary class]]) [wanted addEntriesFromDictionary:own];
    NSString *appearance = stringField(shot->spec, @"appearance") ?: @"dark";

    if ([wanted isEqualToDictionary:run->settings] && [appearance isEqualToString:run->appearance]) {
        shotStepPosition(run, shot);
        return;
    }
    id oldColumns = run->settings[@"columns"];
    id newColumns = wanted[@"columns"];
    const bool columnsChanged = (oldColumns || newColumns) && ![oldColumns isEqual:newColumns];
    writeShotSettings(run->settings, wanted);
    run->settings = wanted;
    run->appearance = appearance;
    run->window.appearance = shotAppearance(appearance);

    const LayoutMark mark = markLayoutStart();
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    if (columnsChanged) [center postNotificationName:SimPlaylistColumnsChangedNotification object:nil];
    [center postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    waitForShotLayout(mark, [run, shot](bool settled) {
        shotStep(run, shot, [&] {
            if (settled) {
                shotStepPosition(run, shot);
            } else {
                finishShot(run, shot, "layout_timeout");
            }
        });
    });
}

void shotStepPlaylist(const ShotsRunPtr &run, const ShotPtr &shot) {
    std::string resolvedBy;
    shot->playlist = resolvePlaylist(shot->spec, &resolvedBy);
    if (shot->playlist == SIZE_MAX) {
        finishShot(run, shot, "no_playlist");
        return;
    }
    // A bound shot panel (the roles set's jl_bind=guid, W17) shows its own playlist whichever is active, and a switch
    // would rebuild nothing: the shot's playlist has to be the one it shows.
    if (![run->controller probeFollowsActive]) {
        if ([run->controller probeShownPlaylistIndex] != (NSInteger)shot->playlist) {
            finishShot(run, shot, "bound_elsewhere");
            return;
        }
        shotStepSettings(run, shot);
        return;
    }
    if (shot->playlist == playlist_manager::get()->get_active_playlist()) {
        shotStepSettings(run, shot);
        return;
    }
    const LayoutMark mark = markLayoutStart();
    playlist_manager::get()->set_active_playlist(shot->playlist);
    waitForShotLayout(mark, [run, shot](bool settled) {
        shotStep(run, shot, [&] {
            if (settled) {
                shotStepSettings(run, shot);
            } else {
                finishShot(run, shot, "layout_timeout");
            }
        });
    });
}

void finishShots(const ShotsRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=shots status=%s shots=%lu written=%u failed=%u", (unsigned long)run->trialIndex,
         status, (unsigned long)run->shots.count, run->written, run->failed);
    flush(nullptr);
    g_shotView = nil;
    run->controller = nil;
    [run->window close];
    run->window = nil;
    run->done();
}

void runNextShot(const ShotsRunPtr &run) {
    if (run->nextShot >= run->shots.count) {
        finishShots(run, run->failed == 0 ? "ok" : "failed");
        return;
    }
    auto shot = std::make_shared<Shot>();
    shot->spec = run->shots[run->nextShot++];
    shot->name = tokenField(shot->spec, @"name");
    shot->startNs = nowNs();
    g_shotDraw = ShotDrawNote();  // so a shot that ends before it renders doesn't report the last one's
    shot->perturbationsAtStart = g_perturbations;
    if (shot->name == "-") {
        finishShot(run, shot, "bad_name");
        return;
    }
    shotStep(run, shot, [&] { shotStepPlaylist(run, shot); });
}

// Before anything has switched or saved, so these are what the run copy opened with.
void readShotAnchors(const ShotsRunPtr &run) {
    run->savedAnchors = [NSMutableDictionary dictionary];
    for (NSDictionary *spec in run->shots) {
        std::string resolvedBy;
        const size_t playlist = resolvePlaylist(spec, &resolvedBy);
        if (playlist == SIZE_MAX || run->savedAnchors[@(playlist)]) continue;
        NSInteger index = -1;
        double offset = 0;
        if ([run->controller probeSavedAnchorForPlaylist:playlist index:&index offset:&offset]) {
            run->savedAnchors[@(playlist)] = @[ @(index), @(offset) ];
        }
    }
}

void createShotPanel(const ShotsRunPtr &run) {
    run->window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kShotWidthPt, kShotHeightPt)
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    run->window.releasedWhenClosed = NO;
    run->window.appearance = shotAppearance(run->appearance);
    NSView *root = run->controller.view;  // loadView, and its first rebuild
    [run->controller probeRemoveScrollers];
    run->window.contentView = root;
    [run->window layoutIfNeeded];
    g_shotView = run->controller.playlistView;
    [g_shotView probeSetArtScale:kShotScale];
}

void startShots(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<ShotsRun>();
    run->trialIndex = index;
    run->done = next;
    NSMutableArray<NSDictionary *> *shots = [NSMutableArray array];
    id listed = spec[@"shots"];
    if ([listed isKindOfClass:[NSArray class]]) {
        for (id shot in (NSArray *)listed) {
            if ([shot isKindOfClass:[NSDictionary class]]) [shots addObject:shot];
        }
    }
    run->shots = shots;
    if (shots.count == 0) {
        note("trial_error", "index=%lu reason=no_shots", (unsigned long)index);
        next();
        return;
    }
    run->directory = [@(directoryOf(g_planPath).c_str()) stringByAppendingPathComponent:@"shots"];
    if (![NSFileManager.defaultManager createDirectoryAtPath:run->directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:nil]) {
        note("trial_error", "index=%lu reason=no_shots_folder", (unsigned long)index);
        next();
        return;
    }

    NSArray<SimPlaylistController *> *realPanels = SimPlaylistCallbackManager_probeControllers();
    for (SimPlaylistController *panel in realPanels) [panel probeDetachFromHost];
    note("shots", "detached_panels=%lu", (unsigned long)realPanels.count);

    id base = spec[@"base_settings"];
    run->baseSettings = [base isKindOfClass:[NSDictionary class]] ? base : @{};
    run->settings = run->baseSettings;
    run->appearance = @"dark";
    configOverlay().setOn(true);
    writeShotSettings(@{}, run->settings);

    // A shell set's layout parameters, as instantiate would hand them over (capture_refshots.sh --params). The
    // controller parses them; what it made of them is noted, so a set shows which panel took its shots.
    id panelParams = spec[@"panel_params"];
    NSDictionary *params = [panelParams isKindOfClass:[NSDictionary class]] ? (NSDictionary *)panelParams : nil;

    const LayoutMark mark = markLayoutStart();
    run->controller = [[SimPlaylistController alloc] initWithParameters:params];
    note("shots", "host_params=%s", [run->controller probeHostParams].UTF8String);
    readShotAnchors(run);
    createShotPanel(run);
    waitForShotLayout(mark, [run](bool settled) {
        try {
            if (settled) {
                runNextShot(run);
            } else {
                note("trial_error", "index=%lu reason=panel_layout_timeout", (unsigned long)run->trialIndex);
                finishShots(run, "failed");
            }
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)run->trialIndex, e.what());
            finishShots(run, "failed");
        }
    });
}

void runShotsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        // Whatever the real panels' first rebuild set off ends first, so detaching doesn't leave it
        // in the counts.
        waitForPanelQuiet(nowNs(), ^{
            try {
                startShots(index, spec, next);
            } catch (const std::exception &e) {
                note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                next();
            }
        });
    });
}

// --- Trial kind "panels": per-panel facts, art and the real window. ---
//
// Every panel the host made, where the layout put it, through four steps in turn. glass0, glass1 and header set settings
// through the config overlay, as the shots do, and the overlay stays on to the end, so no write of any panel's reaches
// config.sqlite from then on. resize drags a column of one panel through its header's delegate. With the plan's global_rows
// (W8, styles-pinned.txt) a fifth, global_rows, writes display_style 1 the same way: a panel with jl_style keeps its own
// style, every other panel takes Rows. Once a step has settled
// (isPanelsStepSettled), or after kPanelsStepCapNs, a "# panel" line per panel, then the window as the window server has
// it, panels-<step>.png, which shows the library and stays in the launch's folder. See docs/OPEN_PATH_PROBE.md, "Panels".
// Not a timing trial: its notes, renders and captures come between its steps.
//
// What each panel's covers show is folded from that panel's own draws (PanelViewState), from its first: a plan with this
// trial says so at on_init, which comes before any panel (D19). The trial's render of a panel offscreen, for what it
// leaves clear, folds nothing and counts as no draw: it draws what memory has, which isn't what's on the layer.
//
// As in the shots, a function that makes a block takes the run by value.

struct PanelViewState {
    uint64_t draws = 0;       // its draws, the trial's own renders left out
    uint64_t generation = 0;  // the layout its art is for
    std::unordered_map<NSInteger, ArtRectShown> art;  // by group
};
// By the view's address, which nothing follows. A panel keeps its view, and these launches keep their panels.
std::unordered_map<const void *, PanelViewState> g_panelViews;  // main thread
bool g_panelsWatch = false;      // the plan has a panels trial
bool g_panelsOffscreen = false;  // the trial's own render is under way

// The four steps every panels trial runs, then global_rows where the plan asks for it (panelsStepCount).
constexpr const char *kPanelsSteps[] = {"glass0", "glass1", "header", "resize", "global_rows"};
constexpr size_t kPanelsStepCount = 4;
constexpr size_t kPanelsResizeStep = 3;
constexpr size_t kPanelsGlobalRowsStep = 4;
static_assert(sizeof(kPanelsSteps) / sizeof(kPanelsSteps[0]) == kPanelsGlobalRowsStep + 1, "global_rows is the last step");
constexpr int64_t kPanelsPollMs = 100;
constexpr double kPanelsResizePoints = 40;
constexpr NSInteger kPanelsResizeTicks = 4;
constexpr NSInteger kPanelsHoldMaxS = 600;

// What a draw looked up (g_drawnArt) into what each cover's rect shows, by the rects the draw really painted: the dirty
// rect passed in is a union. Clears nothing. Each cover drawn counts for the part of the view the view says it stands for
// (-probeShownRectOfDrawnArt:): its rect in List; in Rows, where each of a group's track rows draws the cover, its cell
// across the row's full height, so the group's rows join into one run of y as List's one rect is.
void foldDrawnArt(SimPlaylistView *view, NSRect dirtyRect, std::unordered_map<NSInteger, ArtRectShown> &shownByGroup) {
    const NSRect visible = view.visibleRect;
    const NSRect *painted = nullptr;
    NSInteger paintedCount = 0;
    [view getRectsBeingDrawn:&painted count:&paintedCount];
    if (paintedCount == 0) {
        painted = &dirtyRect;
        paintedCount = 1;
    }
    for (const DrawnArt &drawn : g_drawnArt) {
        DrawnArt art = drawn;
        art.rect = [view probeShownRectOfDrawnArt:drawn.rect];
        ArtRectShown &shown = shownByGroup[art.group];
        const NSRect inView = NSIntersectionRect(art.rect, visible);
        for (NSInteger i = 0; i < paintedCount; i++) {
            const NSRect part = NSIntersectionRect(art.rect, painted[i]);
            if (NSIsEmptyRect(part)) continue;
            if (art.loading) {
                artRectLoading(shown, NSMinY(part), NSMaxY(part));
            } else if (NSMinX(part) <= NSMinX(inView) + kArtShownSlop && NSMaxX(part) >= NSMaxX(inView) - kArtShownSlop) {
                artRectAnswered(shown, NSMinY(part), NSMaxY(part), art.image);
            }
        }
    }
}

// From onDraw, before the draw's art is cleared.
void notePanelDraw(SimPlaylistView *view, NSRect dirtyRect) {
    if (!g_panelsWatch || g_panelsOffscreen) return;
    PanelViewState &state = g_panelViews[(__bridge const void *)view];
    state.draws++;
    const uint64_t generation = [view probeLayoutGeneration];
    if (generation != state.generation) {
        state.art.clear();
        state.generation = generation;
    }
    foldDrawnArt(view, dirtyRect, state.art);
}

uint64_t panelDraws(SimPlaylistView *view) {
    const auto found = g_panelViews.find((__bridge const void *)view);
    return found == g_panelViews.end() ? 0 : found->second.draws;
}

// Hidden, under a hidden view, or in no window: a tab not chosen may be any of these.
bool panelHidden(SimPlaylistController *controller) {
    NSView *root = controller.view;  // a panel on the list has had its loadView
    return root.isHiddenOrHasHiddenAncestor || root.window == nil;
}

struct PanelArt {
    int inView = 0;
    int held = 0;
    int noArt = 0;
    int unanswered = 0;
    int heldPlaceholder = 0;  // held, drawn in this layout, and not shown as that cover all the way down its rect in view
};

// Each cover in view, by what memory has for it, and for one that's held, whether the panel's draws left it on screen.
PanelArt panelArtOf(SimPlaylistController *controller) {
    SimPlaylistView *view = controller.playlistView;
    const NSRect visible = view.visibleRect;
    const auto found = g_panelViews.find((__bridge const void *)view);
    const PanelViewState *state =
        found != g_panelViews.end() && found->second.generation == [view probeLayoutGeneration] ? &found->second : nullptr;
    __block PanelArt art;
    [view probeEachArtRectInView:^(NSInteger group, NSRect rect) {
        const NSRect inView = NSIntersectionRect(rect, visible);
        if (NSIsEmptyRect(inView)) return;
        art.inView++;
        BOOL held = NO;
        BOOL noArt = NO;
        [controller probeArtForGroup:group held:&held noArt:&noArt];
        if (!held) {
            if (noArt) {
                art.noArt++;
            } else {
                art.unanswered++;
            }
            return;
        }
        art.held++;
        if (!state) return;
        const auto drawn = state->art.find(group);
        if (drawn == state->art.end()) return;  // not drawn in this layout, so nothing to say of it
        if (!artRectIsShown(drawn->second, NSMinY(inView), NSMaxY(inView)) || !drawn->second.image) art.heldPlaceholder++;
    }];
    return art;
}

// An image as 8-bit RGBA in sRGB, first row at the top, for what its pixels are.
struct RgbaImage {
    std::vector<unsigned char> data;
    int width = 0;
    int height = 0;
    size_t rowBytes = 0;
};

RgbaImage rgbaOf(CGImageRef image) {
    RgbaImage out;
    const int width = (int)CGImageGetWidth(image);
    const int height = (int)CGImageGetHeight(image);
    if (width <= 0 || height <= 0) return out;
    out.data.assign((size_t)width * 4 * (size_t)height, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(out.data.data(), (size_t)width, (size_t)height, 8, (size_t)width * 4, space,
                                                 (uint32_t)kCGImageAlphaPremultipliedLast | (uint32_t)kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) {
        out.data.clear();
        return out;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    CGContextRelease(context);
    out.width = width;
    out.height = height;
    out.rowBytes = (size_t)width * 4;
    return out;
}

// The panel's root drawn offscreen at scale into a cleared bitmap, as a shot is, so what it leaves clear is alpha 0.
NSBitmapImageRep *renderPanelOffscreen(NSView *root, CGFloat scale) {
    const NSSize size = root.bounds.size;
    const NSInteger wide = (NSInteger)llround(size.width * scale);
    const NSInteger high = (NSInteger)llround(size.height * scale);
    if (wide <= 0 || high <= 0) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:wide
                                                                    pixelsHigh:high
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:32];
    if (!rep) return nil;
    rep.size = size;
    memset(rep.bitmapData, 0, (size_t)rep.bytesPerRow * (size_t)rep.pixelsHigh);
    g_panelsOffscreen = true;
    [root.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
    }];
    g_panelsOffscreen = false;
    return rep;
}

// What the bound steps took and left (W2, "Bound panels" in docs/OPEN_PATH_PROBE.md).
struct BoundFixture {
    bool taken = false;
    size_t count = 0;
    uint64_t order = 0;
    std::vector<bool> selected;
    size_t focus = SIZE_MAX;
};

struct BoundRun {
    bool on = false;      // the plan's bound_steps
    size_t step = 0;
    std::string why;      // the step's: empty once it has done what it does
    long via = -1;        // the panel it went through, -1 for none
    bool hasStart = false;
    GUID start = {};      // the playlist active at bound_start
    BoundFixture f10k, f50k;
    NSResponder *responderBefore = nil;
    bool responderTaken = false;
    NSInteger eventNumber = 0;
    bool restored10k = false;  // put_back took the edit_bound track out itself: no undo had
    // focus_bound where B is A: the panel to make first responder once a poll has passed since the selection, nil for none;
    // and what it held then, before the focus change, for the step's line: its selected count (whether the host's
    // selection had reached it) and Properties' count. At select_bound the same two once B is first responder, before
    // its click; at edit_bound once A is, before its edit (W6f). "-" at every other step.
    SimPlaylistController *focusAfterTurn = nil;
    std::string preSel = "-";
    std::string preSelection = "-";
    // drag_bound and drag_bound_active (W5, K6): what the drag's archived payload, the internal data a reader in another
    // process gets, read back as, "-" at every other step: its indices' count ("none" with no array), the playlists its
    // sourcePlaylist and sourceRef name by class ("none" with neither), its paths' count, and the active playlist's class
    // when the drag was taken.
    std::string dragIndices = "-";
    std::string dragSource = "-";
    std::string dragRef = "-";
    std::string dragPaths = "-";
    std::string dragActive = "-";
};

// W14's role steps (K4, "Role panels"): the mode pinned in turn to 1, 0 and 1, each with browsingChanged.
constexpr const char *kRoleSteps[] = {"role_on", "role_off", "role_on_again"};
constexpr int kRoleStepModes[] = {1, 0, 1};
constexpr size_t kRoleStepCount = sizeof(kRoleSteps) / sizeof(kRoleSteps[0]);

struct RoleStepsRun {
    bool on = false;             // the plan's role_steps
    size_t step = 0;
    unsigned eventsAtStep = 0;   // the router's events when the step pinned its mode
    size_t playlistsAtTrial = 0; // the playlist count at trial_begin
    unsigned propsAtTrial = 0;   // router_prop marks at trial_begin
};

struct PanelsRun {
    NSUInteger index = 0;
    NSInteger holdS = 0;
    size_t step = 0;
    uint64_t startNs = 0;
    uint64_t stepStartNs = 0;
    uint64_t settingsAppliedAtStart = 0;
    uint64_t readySinceNs = 0;  // 0 while the step isn't ready
    std::unordered_map<const void *, uint64_t> drawsAtStart;  // by view
    unsigned timeouts = 0;
    NSUInteger panels = 0;    // the most seen at a step
    NSInteger windowNumber = 0;  // the window last captured
    bool menuPreview = false;    // the plan's menu_preview: the live style preview in a real menu, after the steps (Y14)
    bool globalRows = false;     // the plan's global_rows: the fifth step (W8)
    BoundRefs refs;              // from the plan's f10k and f50k, and S once the bound steps make it
    BoundRun bound;
    RoleStepsRun roles;
    dispatch_block_t next = nil;
};
using PanelsRunPtr = std::shared_ptr<PanelsRun>;

// The four steps, and global_rows where the plan asks for it.
size_t panelsStepCount(const PanelsRun &run) {
    return run.globalRows ? kPanelsGlobalRowsStep + 1 : kPanelsStepCount;
}

void panelsStartStep(PanelsRunPtr run);
void panelsMenuPreview(PanelsRunPtr run);
void panelsFinish(PanelsRunPtr run);
void boundStartStep(PanelsRunPtr run);
void roleStepsStart(PanelsRunPtr run);

// A role bind's role (W14): role:browser and role:nowplaying in any ASCII case, as PanelHostParams.h's parse takes them.
jl_router::Role bindRole(const std::string &bindText) {
    std::string lower = bindText;
    for (char &c : lower) c = (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
    if (lower == "role:browser") return jl_router::Role::Browser;
    if (lower == "role:nowplaying") return jl_router::Role::NowPlaying;
    return jl_router::Role::None;
}

// The playlist a panel's jl_bind names, by class: f10k, f50k, other, browser or nowplaying for a role bind (W14), or "-"
// with neither a GUID nor a role in it.
std::string panelBindRef(NSDictionary<NSString *, id> *summary, const BoundRefs &refs) {
    const std::string bindText = [summary[@"bind_text"] UTF8String] ?: "";
    switch (bindRole(bindText)) {
        case jl_router::Role::Browser: return "browser";
        case jl_router::Role::NowPlaying: return "nowplaying";
        case jl_router::Role::None: break;
    }
    const std::string guid = bindGuidText(bindText);
    if (guid.empty()) return "-";
    if (sameGuidText(guid, refs.f10k)) return "f10k";
    if (sameGuidText(guid, refs.f50k)) return "f50k";
    return "other";
}

// The playlist a panel should show: the one its jl_bind names, a role panel's the one on screen (the router's, W14, which
// the line's ref= names by class), or the active one.
size_t panelOwnPlaylist(NSDictionary<NSString *, id> *summary) {
    const std::string bindText = [summary[@"bind_text"] UTF8String] ?: "";
    if (bindRole(bindText) != jl_router::Role::None) {
        return playlistIndexOfGuidText([summary[@"current"] UTF8String] ?: "");
    }
    const std::string guid = bindGuidText(bindText);
    if (!guid.empty()) return playlistIndexOfGuidText(guid);
    return playlist_manager::get()->get_active_playlist();
}

// The playlist indices of the rows in view, in order: List's and Rows' track rows, Grid's tiles and open tracks.
std::vector<size_t> panelIndicesInView(SimPlaylistView *view) {
    std::vector<size_t> indices;
    if (!view) return indices;
    NSInteger first = 0;
    NSInteger last = -1;
    [view probeRowsInRect:view.visibleRect first:&first last:&last];
    const bool grid = [view probeDisplayStyle] == simplaylist::kDisplayStyleGrid;
    for (NSInteger row = first; row <= last; row++) {
        const NSInteger index = grid ? row : [view playlistIndexForRow:row];
        if (index >= 0 && index < view.itemCount) indices.push_back((size_t)index);
    }
    return indices;
}

// A playlist's location hash at an index, or none past its end.
std::optional<uint64_t> locationHashAt(size_t playlist, size_t index) {
    metadb_handle_ptr handle;
    if (playlist == SIZE_MAX || !playlist_manager::get()->playlist_get_item_handle(handle, playlist, index)) return std::nullopt;
    const playable_location &location = handle->get_location();
    return locationHash(location.get_path(), location.get_subsong());
}

// rows_hash: FNV over the location hashes of the rows in view, from the playlist on screen. "-" with none.
std::string panelRowsHash(const std::vector<size_t> &indices, size_t current) {
    if (indices.empty() || current == SIZE_MAX) return "-";
    std::vector<uint64_t> locations;
    locations.reserve(indices.size());
    for (size_t index : indices) locations.push_back(locationHashAt(current, index).value_or(0));
    return formatted("%016llx", (unsigned long long)orderHash(locations));
}

// text_ok: for each row in view, the data source's text in every column textOkColumns names (each title format with
// something in its pattern: not the queue column, nor Playing, whose empty pattern gives "" for every track) against the
// column's pattern on the panel's own playlist at that index, as playlist_item_format_title formats it. textOkOf: "0" on any
// cell not the same, "-" with no row in view, no such column, or no compared cell with any text, otherwise "1".
std::string panelTextOk(SimPlaylistView *view, const std::vector<size_t> &indices, size_t own) {
    if (!view || indices.empty() || !view.dataSource) return "-";
    NSArray<ColumnDefinition *> *columns = view.columns;
    std::vector<std::pair<bool, std::string>> described;
    described.reserve(columns.count);
    for (ColumnDefinition *column in columns) {
        described.emplace_back(column.kind == ColumnKindQueuePosition, column.pattern.UTF8String ?: "");
    }
    const std::vector<size_t> compared = textOkColumns(described);
    if (compared.empty()) return "-";
    std::vector<titleformat_object::ptr> scripts;
    scripts.reserve(compared.size());
    for (size_t column : compared) scripts.push_back(simplaylist::TitleFormatHelper::compile(described[column].second.c_str()));
    auto manager = playlist_manager::get();
    const size_t ownCount = own == SIZE_MAX ? 0 : manager->playlist_get_item_count(own);
    std::vector<TextOkCell> cells;
    cells.reserve(indices.size() * compared.size());
    for (size_t index : indices) {
        NSArray<NSString *> *values = index < ownCount ? [view.dataSource playlistView:view columnValuesForIndex:(NSInteger)index]
                                                       : nil;
        for (size_t k = 0; k < compared.size(); k++) {
            TextOkCell cell;
            if (index >= ownCount || values.count <= compared[k]) {
                cell.missing = true;
            } else {
                cell.shown = values[compared[k]].UTF8String ?: "";
                // Through NSString as the data source does, which gives "" for text that isn't UTF-8.
                const std::string wanted = simplaylist::TitleFormatHelper::formatWithPlaylistContext(own, index, scripts[k]);
                cell.wanted = ([NSString stringWithUTF8String:wanted.c_str()] ?: @"").UTF8String ?: "";
            }
            cells.push_back(std::move(cell));
        }
    }
    return textOkOf(cells);
}

// s_differs (K7): whether S has another track than the panel's own playlist at one of the indices in view that both have,
// so text_ok can fail when a panel shows S in place of its own. scratchDiffersOf compares only those: S has 20 tracks, and an
// index past its end isn't a difference. "-" with no S, no row in view, or no index both have.
std::string panelScratchDiffers(const BoundRefs &refs, const std::vector<size_t> &indices, size_t own) {
    const size_t scratch = playlistIndexOfGuidText(refs.scratch);
    if (scratch == SIZE_MAX || indices.empty()) return "-";
    std::vector<std::pair<std::optional<uint64_t>, std::optional<uint64_t>>> atIndices;
    atIndices.reserve(indices.size());
    for (size_t index : indices) atIndices.emplace_back(locationHashAt(scratch, index), locationHashAt(own, index));
    return scratchDiffersOf(atIndices);
}

// A width that may be -1 for none, which stays -1.
std::string widthText(double width) {
    return width < 0 ? std::string("-1") : formatted("%.2f", width);
}

// One panel's line, once its step has settled. window and capture are what was captured, empty if nothing was.
void notePanel(const PanelsRun &run, const char *step, NSUInteger i, SimPlaylistController *controller, NSWindow *window,
               const RgbaImage &capture) {
    NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
    // Before the render below, which draws the same covers from memory.
    const PanelArt art = panelArtOf(controller);
    NSView *root = controller.view;
    const bool hidden = panelHidden(controller);
    const double clipWidth = [summary[@"clip_w"] doubleValue];
    const double contentWidth = [summary[@"content_w"] doubleValue];
    const bool scrollFill = [summary[@"scroll_draws_background"] boolValue];
    const bool headerFill = ![summary[@"header_glass"] boolValue];
    const bool viewFill = ![summary[@"view_glass"] boolValue];
    const char *fill = scrollFill == headerFill && scrollFill == viewFill ? (scrollFill ? "1" : "0") : "mixed";

    // In the window's pixels from its top left, as in the capture.
    std::string framePx = "-";
    long frameX = 0;
    long frameY = 0;
    NSWindow *own = root.window;
    const CGFloat scale = own.backingScaleFactor > 0 ? own.backingScaleFactor : 2;
    if (own) {
        const NSRect inWindow = [root convertRect:root.bounds toView:nil];
        frameX = lround(NSMinX(inWindow) * scale);
        frameY = lround((NSHeight(own.frame) - NSMaxY(inWindow)) * scale);
        framePx = formatted("%ld,%ld,%ld,%ld", frameX, frameY, lround(NSWidth(inWindow) * scale),
                            lround(NSHeight(inWindow) * scale));
    }

    std::string alpha0 = "-";
    std::string background = "-";
    NSBitmapImageRep *render = hidden ? nil : renderPanelOffscreen(root, scale);
    if (render) {
        const PixelRect scroll = viewPixelsInside([summary[@"scroll_x"] doubleValue], [summary[@"scroll_top"] doubleValue],
                                                  [summary[@"scroll_w"] doubleValue], [summary[@"scroll_h"] doubleValue], 0,
                                                  0, scale, (int)render.pixelsWide, (int)render.pixelsHigh);
        alpha0 = formatted("%.1f", alphaZeroPercent(render.bitmapData, (size_t)render.bytesPerRow, scroll));
        // The capture's pixels under where the render has its most common one: what's under the list, as shown.
        const bool sameScale = window && capture.width > 0 &&
                               fabs((double)capture.width / NSWidth(window.frame) - (double)scale) < 0.01;
        uint32_t common = 0;
        Rgb rgb;
        if (own == window && sameScale &&
            mostCommonPixel(render.bitmapData, (size_t)render.bytesPerRow, scroll, &common) &&
            medianRgbWhere(render.bitmapData, (size_t)render.bytesPerRow, scroll, common, capture.data.data(),
                           capture.rowBytes, capture.width, capture.height, (int)frameX, (int)frameY, &rgb)) {
            background = formatted("%d,%d,%d", rgb.r, rgb.g, rgb.b);
        }
    }

    SimPlaylistView *view = controller.playlistView;
    const auto atStart = run.drawsAtStart.find((__bridge const void *)view);
    const uint64_t draws = panelDraws(view) - (atStart == run.drawsAtStart.end() ? 0 : atStart->second);
    // The display style the panel's view took (DisplayStyle.h), -1 with no view. header_hidden above follows it: Rows and
    // Grid hide the column header as jl_chrome=none does.
    const long long style = view ? (long long)[view probeDisplayStyle] : -1;
    // W2's fields: which playlist the panel shows and what of it, and what its jl_bind names. W7's: the band's state by
    // name ("-" with none), its height and the shown column header's, so scroll_top reads as band_h plus header_h.
    const std::string current = [summary[@"current"] UTF8String] ?: "";
    const size_t currentIndex = playlistIndexOfGuidText(current);
    const size_t active = playlist_manager::get()->get_active_playlist();
    const size_t ownPlaylist = panelOwnPlaylist(summary);
    NSInteger top = -1;
    double topOffset = 0;
    if (![controller probeAnchorIndex:&top offset:&topOffset]) top = -1;
    const std::vector<size_t> inView = panelIndicesInView(view);
    const std::string bindText = [summary[@"bind_text"] UTF8String] ?: "";
    // W8's: the style the panel's jl_style fixes, by its layout word, "-" with none.
    note("panel",
         "step=%s i=%lu %s hidden=%d frame_px=%s fill=%s blur=%d header_hidden=%d header_accent=%ld scroll_top=%.2f scroll_h=%.2f clip_w=%.2f content_w=%.2f band_pt=%.2f fill_index=%ld stored_fill_w=%s alpha0_pct=%s bg_rgb=%s art_in_view=%d art_held=%d art_noart=%d art_unanswered=%d art_held_placeholder=%d draws=%llu style=%lld ref=%s count=%ld top_index=%ld active=%d sel=%lu focus=%ld opens=%ld rows_hash=%s text_ok=%s band=%s band_h=%.2f header_h=%.2f bind_form=%s bind_ref=%s s_differs=%s style_pin=%s",
         step, (unsigned long)i, [summary[@"params"] UTF8String] ?: "-", hidden ? 1 : 0, framePx.c_str(),
         fill, [summary[@"blur"] boolValue] ? 1 : 0, [summary[@"header_hidden"] boolValue] ? 1 : 0,
         (long)[summary[@"header_accent"] integerValue], [summary[@"scroll_top"] doubleValue],
         [summary[@"scroll_h"] doubleValue], clipWidth, contentWidth, clipWidth - contentWidth,
         (long)[summary[@"fill_index"] integerValue], widthText([summary[@"stored_fill_w"] doubleValue]).c_str(),
         alpha0.c_str(), background.c_str(), art.inView, art.held, art.noArt, art.unanswered, art.heldPlaceholder,
         (unsigned long long)draws, style, boundRefClass(run.refs, current), view ? (long)view.itemCount : -1L, (long)top,
         currentIndex != SIZE_MAX && currentIndex == active ? 1 : 0, view ? (unsigned long)view.selectedIndices.count : 0UL,
         view ? (long)view.focusIndex : -1L, (long)[summary[@"opens"] integerValue],
         panelRowsHash(inView, currentIndex).c_str(), panelTextOk(view, inView, ownPlaylist).c_str(),
         [summary[@"band"] UTF8String] ?: "-", [summary[@"band_h"] doubleValue], [summary[@"header_h"] doubleValue],
         bindForm(bindText),
         panelBindRef(summary, run.refs).c_str(), panelScratchDiffers(run.refs, inView, ownPlaylist).c_str(),
         [summary[@"style_pin"] UTF8String] ?: "-");
}

void panelsEnd(const PanelsRunPtr &run) {
    note("trial_end",
         "index=%lu kind=panels status=%s elapsed_ms=%llu steps=%zu timeouts=%u panels=%lu bound_steps=%zu role_steps=%zu",
         (unsigned long)run->index, run->timeouts == 0 ? "ok" : "timeout", (nowNs() - run->startNs) / NSEC_PER_MSEC,
         run->step, run->timeouts, (unsigned long)run->panels, run->bound.step, run->roles.step);
    flush(nullptr);
    afterMs(kBetweenTrialsMs, run->next);
}

// What follows a step, after its "# panels_step" (and a bound step's "# bound_step"): the window's image, a "# panel" line
// per panel, then the image as panels-<step>.png.
void panelsRecordLines(PanelsRun &run, const char *step) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    // The first visible panel's window, or failing that the first panel's that has one.
    NSWindow *window = nil;
    for (SimPlaylistController *controller in panels) {
        if (!panelHidden(controller)) {
            window = controller.view.window;
            break;
        }
    }
    for (SimPlaylistController *controller in panels) {
        if (window) break;
        window = controller.view.window;
    }
    CGImageRef image = captureWindowImage(window, "panels_png");
    const RgbaImage capture = image ? rgbaOf(image) : RgbaImage();
    if (window) run.windowNumber = window.windowNumber;
    for (NSUInteger i = 0; i < panels.count; i++) notePanel(run, step, i, panels[i], image ? window : nil, capture);
    if (image) {
        const std::string name = std::string("panels-") + step + ".png";
        writeImagePng(image, name.c_str(), "panels_png");
        CGImageRelease(image);
    }
}

// After the four steps, and the bound steps if the plan has them: the role steps if it has those (W14), then the menu
// trial if it has that, else the hold and the end.
void panelsAfterSteps(PanelsRunPtr run) {
    if (run->roles.on && run->roles.step < kRoleStepCount) {
        dispatch_async(dispatch_get_main_queue(), ^{
            roleStepsStart(run);
        });
        return;
    }
    if (run->menuPreview) {
        dispatch_async(dispatch_get_main_queue(), ^{
            panelsMenuPreview(run);
        });
        return;
    }
    panelsFinish(run);
}

// The records of a step, once it has settled or run out of time, and the next step, or the end.
void panelsRecordStep(PanelsRunPtr run, const char *settle) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    run->panels = MAX(run->panels, panels.count);
    const char *step = kPanelsSteps[run->step];
    note("panels_step", "step=%s settle=%s waited_ms=%llu panels=%lu", step, settle,
         (nowNs() - run->stepStartNs) / NSEC_PER_MSEC, (unsigned long)panels.count);
    panelsRecordLines(*run, step);
    flush(nullptr);
    run->step++;
    if (run->step < panelsStepCount(*run)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            panelsStartStep(run);
        });
        return;
    }
    if (run->bound.on) {
        dispatch_async(dispatch_get_main_queue(), ^{
            boundStartStep(run);
        });
        return;
    }
    panelsAfterSteps(run);
}

// After the last step, and the menu trial if the plan has it: the hold, then the end.
void panelsFinish(PanelsRunPtr run) {
    if (run->holdS > 0) {
        // For a capture from outside, with the window as the last step left it.
        note("panels_hold", "window=%ld s=%ld", (long)run->windowNumber, (long)run->holdS);
        afterMs(run->holdS * 1000, ^{
            panelsEnd(run);
        });
        return;
    }
    panelsEnd(run);
}

void panelsWaitForStep(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        PanelsStepProgress progress;
        progress.settingsStep = run->step != kPanelsResizeStep;
        progress.settingsApplied = g_settingsApplied.load(std::memory_order_relaxed) - run->settingsAppliedAtStart;
        progress.panels = panels.count;
        progress.artRedrawPending = g_artRedrawAwaitingDraw;
        for (SimPlaylistController *controller in panels) {
            if (panelHidden(controller)) continue;
            if ([controller probeArtRedrawScheduled]) progress.artRedrawPending = true;
            progress.unanswered += (uint64_t)panelArtOf(controller).unanswered;
        }
        const uint64_t now = nowNs();
        const bool ready = isPanelsStepReady(progress);
        if (!ready) {
            run->readySinceNs = 0;
        } else if (run->readySinceNs == 0) {
            run->readySinceNs = now;
        }
        if (isPanelsStepSettled(ready, ready ? now - run->readySinceNs : 0, now - g_lastDrawNs)) {
            panelsRecordStep(run, "ok");
            return;
        }
        if (now - run->stepStartNs >= kPanelsStepCapNs) {
            run->timeouts++;
            panelsRecordStep(run, "timeout");
            return;
        }
        afterMs(kPanelsPollMs, ^{
            panelsWaitForStep(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        run->next();
    }
}

// The resize step's panel: the first visible one the shell's parameters reached, else the first visible one, else the
// first.
NSUInteger panelsResizeTarget(NSArray<SimPlaylistController *> *panels) {
    for (NSUInteger i = 0; i < panels.count; i++) {
        if (!panelHidden(panels[i]) && [[panels[i] probeHostParams] hasPrefix:@"shell=1 "]) return i;
    }
    for (NSUInteger i = 0; i < panels.count; i++) {
        if (!panelHidden(panels[i])) return i;
    }
    return 0;
}

void panelsStartStep(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        run->stepStartNs = nowNs();
        run->settingsAppliedAtStart = g_settingsApplied.load(std::memory_order_relaxed);
        run->readySinceNs = 0;
        run->drawsAtStart.clear();
        for (SimPlaylistController *controller in panels) {
            run->drawsAtStart[(__bridge const void *)controller.playlistView] = panelDraws(controller.playlistView);
        }
        if (run->step == kPanelsResizeStep) {
            if (panels.count > 0) {
                const NSUInteger target = panelsResizeTarget(panels);
                NSDictionary<NSString *, NSNumber *> *drag = [panels[target] probeResizeColumnBy:kPanelsResizePoints
                                                                                           steps:kPanelsResizeTicks];
                note("panels_resize",
                     "step=%s i=%lu column=%ld width_before=%s width_after=%s stored_before=%s stored_after=%s ticks=%ld points=%.0f",
                     kPanelsSteps[run->step], (unsigned long)target, (long)[drag[@"column"] integerValue],
                     widthText(drag[@"width_before"] ? [drag[@"width_before"] doubleValue] : -1).c_str(),
                     widthText(drag[@"width_after"] ? [drag[@"width_after"] doubleValue] : -1).c_str(),
                     widthText(drag[@"stored_before"] ? [drag[@"stored_before"] doubleValue] : -1).c_str(),
                     widthText(drag[@"stored_after"] ? [drag[@"stored_after"] doubleValue] : -1).c_str(),
                     (long)kPanelsResizeTicks, kPanelsResizePoints);
            }
        } else {
            // Ints in the store, so here too. Each panel hears it and marks settings_applied, whatever differs.
            NSDictionary<NSString *, NSNumber *> *settings;
            if (run->step == 0) {
                settings = @{@(simplaylist_config::kGlassBackground): @0};
            } else if (run->step == 1) {
                settings = @{@(simplaylist_config::kGlassBackground): @1};
            } else if (run->step == kPanelsGlobalRowsStep) {
                // Over the run-wide pin's List (D183), as the styles trial's steps are: the stored style every panel
                // without jl_style goes by.
                settings = @{@(simplaylist_config::kDisplayStyle): @((long long)simplaylist::kDisplayStyleRows)};
            } else {
                settings = @{
                    @(simplaylist_config::kGlassBackground): @0,
                    @(simplaylist_config::kColumnHeaderSize): @2,
                    @(simplaylist_config::kHeaderAccentColor): @1,
                };
            }
            for (NSString *key in settings) configOverlay().writeInt(key.UTF8String, settings[key].longLongValue);
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        }
        afterMs(kPanelsPollMs, ^{
            panelsWaitForStep(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        run->next();
    }
}

void startPanels(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    if (panels.count == 0) {
        note("trial_error", "index=%lu reason=no_panels", (unsigned long)index);
        next();
        return;
    }
    auto run = std::make_shared<PanelsRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    NSInteger hold = 0;
    if (integerField(spec, @"hold_s", &hold)) run->holdS = MAX((NSInteger)0, MIN(hold, kPanelsHoldMaxS));
    NSInteger menuPreview = 0;
    run->menuPreview = integerField(spec, @"menu_preview", &menuPreview) && menuPreview == 1;
    NSInteger globalRows = 0;
    run->globalRows = integerField(spec, @"global_rows", &globalRows) && globalRows == 1;
    // W2: the fixtures by the plan's names, for every panel line's ref, and the bound steps if it asks for them.
    std::string resolvedBy;
    id f10k = spec[@"f10k"];
    id f50k = spec[@"f50k"];
    if ([f10k isKindOfClass:[NSDictionary class]]) run->refs.f10k = playlistGuidText(resolvePlaylist(f10k, &resolvedBy));
    if ([f50k isKindOfClass:[NSDictionary class]]) run->refs.f50k = playlistGuidText(resolvePlaylist(f50k, &resolvedBy));
    NSInteger boundSteps = 0;
    run->bound.on = integerField(spec, @"bound_steps", &boundSteps) && boundSteps == 1;
    // W14: the role steps, and what they're held against.
    NSInteger roleSteps = 0;
    run->roles.on = integerField(spec, @"role_steps", &roleSteps) && roleSteps == 1;
    run->roles.playlistsAtTrial = playlist_manager::get()->get_playlist_count();
    run->roles.propsAtTrial = simplaylist::routerProbeCounts().propertyWrites;
    note("trial_begin",
         "index=%lu kind=panels label=- hold_s=%ld panels=%lu menu_preview=%d bound=%d f10k=%d f50k=%d role=%d playlists=%zu mode=%lld global_rows=%d",
         (unsigned long)index, (long)run->holdS, (unsigned long)panels.count, run->menuPreview ? 1 : 0,
         run->bound.on ? 1 : 0, run->refs.f10k.empty() ? 0 : 1, run->refs.f50k.empty() ? 0 : 1, run->roles.on ? 1 : 0,
         run->roles.playlistsAtTrial, (long long)simplaylist::browsingModeRead(),
         run->globalRows ? 1 : 0);
    // On before the first step's settings, and on to the end of the process.
    configOverlay().setOn(true);
    panelsStartStep(run);
}

void runPanelsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        // What the panels' first rebuilds set off ends first, and the host's own switch (D46).
        waitForPanelQuiet(nowNs(), ^{
            try {
                startPanels(index, spec, next);
            } catch (const std::exception &e) {
                note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                next();
            }
        });
    });
}

// --- The panels trial's bound steps (W2): bound panels against the active playlist. ---
//
// docs/OPEN_PATH_PROBE.md, "Bound panels". With the plan's bound_steps, after the four steps and before the menu preview,
// on the run copy's fixtures and a scratch playlist S, and never starting playback. A panel's part goes by what its
// jl_bind names, which the probe reads from the text the host passed, so it holds on a build that doesn't act on jl_bind
// yet (W2's negative control): A is the panel bound to the 10k fixture, B the one bound to the 50k fixture or, in a
// layout with none, A; the Active panel is the first visible one with no GUID in its jl_bind.
//
//   bound_start    nothing: what each panel shows before, the fixtures' selection and focus kept for put_back
//   switch         S made from the 50k fixture's last 20 tracks, reversed (K7), and made active
//   edit_active    S's last track added at its top
//   edit_bound     A first responder (pre_sel, pre_selection), playlist_undo_backup on the 10k fixture, then its first
//                  track added at its top, selected: D209's set after an edit of A's own playlist (W6f)
//   select_active  rows 0-2 of S selected, through the host
//   select_bound   B to its top and first responder, as -[NSWindow sendEvent:] makes a clicked view before its mouseDown:
//                  (pre_sel, pre_selection), then a click on row 0 and a shift-click on row 4
//   undo_bound     Cmd+Z through A's performKeyEquivalent:, A first responder
//   queue_bound    Q through B's keyDown:, with B's rows 0-4 selected (where B is A, with what undo_bound restored)
//   focus_bound    B first responder; where B is A (bound-mixed), the Active panel first responder and the 10k
//                  fixture's rows 0-4 selected through the host first (boundSelectBeforeFocus), and A first responder
//                  a poll later, once the selection has reached it (boundFocusAfterTurn: pre_sel, pre_selection)
//   focus_active   the Active panel first responder; none in a layout with no Active panel
//   drag_bound     a drag of B's rows 0-4 begun and ended with no session, its archived payload read back (K6: D220's
//                  empty indices, S active), then A's playlist, the 10k fixture, made active
//   drag_bound_active  a drag of A's rows 0-4 the same way, its playlist active now: its indices
//   put_back       the queue flushed, S removed, the 10k fixture's track taken out if it's still in, both fixtures'
//                  selection and focus as at bound_start, the playlist active then active again, the first responder back
//
// Each step settles as a panels step does (isPanelsStepReady, with nothing it set off still out), or after
// kPanelsStepCapNs, then "# panels_step", "# bound_step" and the panel lines, as the four steps write them.

constexpr const char *kBoundSteps[] = {"bound_start",  "switch",       "edit_active", "edit_bound",
                                       "select_active", "select_bound", "undo_bound",  "queue_bound",
                                       "focus_bound",  "focus_active", "drag_bound",  "drag_bound_active",
                                       "put_back"};
constexpr size_t kBoundStepCount = sizeof(kBoundSteps) / sizeof(kBoundSteps[0]);
constexpr size_t kBoundScratchTracks = 20;
constexpr size_t kBoundSelectActive = 3;   // S's rows 0-2: another count than B's 5, so focus_* can tell them apart
constexpr NSInteger kBoundSelectLast = 4;  // B's rows 0-4
const char *const kBoundScratchName = "spl bound S";

// Defined with the list-operations trial below.
NSEvent *listopsKeyEvent(SimPlaylistView *view, NSString *characters, unsigned short keyCode, NSEventModifierFlags flags);
std::string listopsTrackPoint(SimPlaylistView *view, NSInteger playlistIndex, bool top, NSPoint *outInWindow);
NSData *listopsInternalData(SimPlaylistDragStart *start);

void boundWaitForStep(PanelsRunPtr run);

// The panels by the part they play, by place in the probe's list, -1 for none.
struct BoundPanels {
    long a = -1;       // bound to the 10k fixture
    long b = -1;       // bound to the 50k fixture, else A
    long active = -1;  // the first visible panel with no GUID in its jl_bind
};

BoundPanels boundPanels(const PanelsRun &run, NSArray<SimPlaylistController *> *panels) {
    BoundPanels out;
    long fifty = -1;
    for (NSUInteger i = 0; i < panels.count; i++) {
        if (panelHidden(panels[i])) continue;
        NSDictionary<NSString *, id> *summary = [panels[i] probePanelSummary];
        const std::string ref = panelBindRef(summary, run.refs);
        if (ref == "f10k" && out.a < 0) out.a = (long)i;
        if (ref == "f50k" && fifty < 0) fifty = (long)i;
        if (ref == "-" && out.active < 0) out.active = (long)i;
    }
    out.b = fifty >= 0 ? fifty : out.a;
    return out;
}

BoundFixture boundFixtureNow(size_t playlist) {
    BoundFixture fixture;
    if (playlist == SIZE_MAX) return fixture;
    auto manager = playlist_manager::get();
    fixture.taken = true;
    fixture.count = manager->playlist_get_item_count(playlist);
    metadb_handle_list items;
    manager->playlist_get_all_items(playlist, items);
    std::vector<uint64_t> locations;
    locations.reserve(items.get_count());
    for (size_t i = 0; i < items.get_count(); i++) {
        const playable_location &location = items[i]->get_location();
        locations.push_back(locationHash(location.get_path(), location.get_subsong()));
    }
    fixture.order = orderHash(locations);
    pfc::bit_array_bittable mask(fixture.count);
    manager->playlist_get_selection_mask(playlist, mask);
    fixture.selected.resize(fixture.count);
    for (size_t i = 0; i < fixture.count; i++) fixture.selected[i] = mask.get(i);
    fixture.focus = manager->playlist_get_focus_item(playlist);
    return fixture;
}

// A list's order hash after its first item, for put_back: whether the 10k fixture is what it was plus edit_bound's track.
uint64_t orderHashFrom(size_t playlist, size_t first) {
    metadb_handle_list items;
    playlist_manager::get()->playlist_get_all_items(playlist, items);
    std::vector<uint64_t> locations;
    for (size_t i = first; i < items.get_count(); i++) {
        const playable_location &location = items[i]->get_location();
        locations.push_back(locationHash(location.get_path(), location.get_subsong()));
    }
    return orderHash(locations);
}

NSEvent *boundMouseEvent(BoundRun &bound, SimPlaylistView *view, NSEventType type, NSPoint inWindow, NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type
                              location:inWindow
                         modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:view.window.windowNumber
                               context:nil
                           eventNumber:++bound.eventNumber
                            clickCount:1
                              pressure:1.0];
}

// A click on a track's row through the view's own mouseDown: and mouseUp:, as the list-operations trial clicks.
std::string boundClick(BoundRun &bound, SimPlaylistView *view, NSInteger playlistIndex, NSEventModifierFlags flags) {
    NSPoint inWindow = NSZeroPoint;
    const std::string why = listopsTrackPoint(view, playlistIndex, false, &inWindow);
    if (!why.empty()) return why;
    [view mouseDown:boundMouseEvent(bound, view, NSEventTypeLeftMouseDown, inWindow, flags)];
    [view mouseUp:boundMouseEvent(bound, view, NSEventTypeLeftMouseUp, inWindow, flags)];
    return "";
}

// The view first responder, what held that first kept for put_back.
std::string boundFirstResponder(BoundRun &bound, SimPlaylistView *view) {
    NSWindow *window = view.window;
    if (!window) return "no_window";
    if (!bound.responderTaken) {
        bound.responderBefore = window.firstResponder;
        bound.responderTaken = true;
    }
    if (window.firstResponder != view) [window makeFirstResponder:view];
    return window.firstResponder == view ? "" : "not_first_responder";
}

SimPlaylistController *boundPanelAt(NSArray<SimPlaylistController *> *panels, long place) {
    return place >= 0 && (NSUInteger)place < panels.count ? panels[(NSUInteger)place] : nil;
}

// focus_bound's first part where B is A (no panel bound to the 50k fixture: bound-mixed). undo_bound restored the undo
// point's selection, so select_bound's 5 are gone, and it left A first responder, so focus_bound alone would neither change
// the first responder nor give B a known selection: the mixed verdict's Properties check would compare what the run
// copy's fixture happened to hold with itself. So the Active panel first responder, then the 10k fixture's rows 0-4
// selected through the host while A isn't first responder. That selection reaches a panel through a main-queue hop
// (dispatchToControllers in PlaylistCallbacks.mm, and W4's bound callback the same way), so A becomes first responder
// only a poll later (boundFocusAfterTurn): by then A has heard the 5 while not first responder, and the step's line says so
// (pre_sel, A's selected count before the focus change, and pre_selection, Properties' then). The 5 reach Properties
// through D209's set_selection on becoming first responder, as K10 has a bound panel set none while it isn't, which
// pre_selection shows. Its checks come before it does anything.
std::string boundSelectBeforeFocus(BoundRun &bound, NSArray<SimPlaylistController *> *panels, const BoundPanels &parts,
                                   size_t f10k) {
    auto manager = playlist_manager::get();
    if (f10k == SIZE_MAX) return "no_fixture";
    if (manager->playlist_get_item_count(f10k) <= (size_t)kBoundSelectLast) return "too_short";
    SimPlaylistController *active = boundPanelAt(panels, parts.active);
    if (active) {
        const std::string why = boundFirstResponder(bound, active.playlistView);
        if (!why.empty()) return why;
    }
    manager->playlist_set_selection(f10k, pfc::bit_array_true(), pfc::bit_array_range(0, (size_t)kBoundSelectLast + 1));
    return "";
}

// put_back's part, and every way out's: nothing of the steps left in the run copy that can be taken out.
void boundPutBack(PanelsRun &run) {
    auto manager = playlist_manager::get();
    BoundRun &bound = run.bound;
    manager->queue_flush();
    const size_t scratch = playlistIndexOfGuidText(run.refs.scratch);
    if (scratch != SIZE_MAX) manager->remove_playlist(scratch);
    run.refs.scratch.clear();
    const size_t f10k = playlistIndexOfGuidText(run.refs.f10k);
    if (f10k != SIZE_MAX && bound.f10k.taken && manager->playlist_get_item_count(f10k) == bound.f10k.count + 1 &&
        orderHashFrom(f10k, 1) == bound.f10k.order) {
        manager->playlist_remove_items(f10k, pfc::bit_array_one(0));
        bound.restored10k = true;
    }
    const std::pair<size_t, const BoundFixture *> fixtures[] = {{f10k, &bound.f10k},
                                                               {playlistIndexOfGuidText(run.refs.f50k), &bound.f50k}};
    for (const auto &[playlist, fixture] : fixtures) {
        if (playlist == SIZE_MAX || !fixture->taken || manager->playlist_get_item_count(playlist) != fixture->count) continue;
        pfc::bit_array_bittable mask(fixture->count);
        for (size_t i = 0; i < fixture->count; i++) mask.set(i, fixture->selected[i]);
        manager->playlist_set_selection(playlist, pfc::bit_array_true(), mask);
        if (fixture->focus != SIZE_MAX) manager->playlist_set_focus_item(playlist, fixture->focus);
    }
    playlist_manager_v5::ptr manager5;
    if (bound.hasStart && playlist_manager_v5::tryGet(manager5)) {
        const size_t start = manager5->find_playlist_by_guid(bound.start);
        if (start != SIZE_MAX) manager->set_active_playlist(start);
    }
    if (bound.responderTaken) {
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
            NSWindow *window = controller.view.window;
            if (window && window.firstResponder == controller.playlistView) {
                [window makeFirstResponder:bound.responderBefore];
                break;
            }
        }
        bound.responderTaken = false;
        bound.responderBefore = nil;
    }
}

// drag_bound's and drag_bound_active's drag (W5, K6): the panel's rows 0-4, begun as -mouseDragged: begins one, with no
// session (-probeBeginDrag:, as the list-operations trial's), and ended at once. Its archived payload, the internal data
// a reader in another process gets, unarchived and checked as a drop does, into the step's drag_* fields: D220 has a
// bound panel whose playlist isn't active archive its indices as an empty array, the other keys as they are.
std::string boundReadDrag(PanelsRun &run, SimPlaylistView *view) {
    BoundRun &bound = run.bound;
    bound.dragActive = boundRefClassOf(run.refs, playlist_manager::get()->get_active_playlist());
    if (!view.window) return "no_window";
    if (view.itemCount <= kBoundSelectLast) return "too_short";
    SimPlaylistDragStart *start = [view probeBeginDrag:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, kBoundSelectLast + 1)]];
    if (!start) return "no_drag_start";
    NSData *internal = listopsInternalData(start);
    [view probeEndDrag];
    if (!internal) return "no_internal_data";
    id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class],
                                                                                        [NSNumber class], [NSString class], nil]
                                                        fromData:internal
                                                           error:nil];
    NSDictionary *payload = [SimPlaylistDropPayload validatedInternalData:unarchived];
    if (!payload) return "payload_unread";
    id indices = payload[@"indices"];
    id source = payload[@"sourcePlaylist"];
    id ref = payload[@"sourceRef"];
    id paths = payload[@"paths"];
    bound.dragIndices = [indices isKindOfClass:[NSArray class]] ? formatted("%lu", (unsigned long)[(NSArray *)indices count]) : "none";
    bound.dragSource = [source isKindOfClass:[NSNumber class]] ? boundRefClassOf(run.refs, (size_t)[source integerValue]) : "none";
    bound.dragRef = [ref isKindOfClass:[NSString class]] ? boundRefClass(run.refs, [(NSString *)ref UTF8String] ?: "") : "none";
    bound.dragPaths = formatted("%lu", [paths isKindOfClass:[NSArray class]] ? (unsigned long)[(NSArray *)paths count] : 0UL);
    return "";
}

// ui_selection_manager's selection, what Properties shows, as a count: "-" if it can't be read.
std::string boundSelectionCount() {
    try {
        metadb_handle_list selection;
        ui_selection_manager::get()->get_selection(selection);
        return formatted("%lu", (unsigned long)selection.get_count());
    } catch (const std::exception &) {
        return "-";
    }
}

// What the step does: empty once it has done it, or why it couldn't, and then it has done nothing.
std::string boundRunStep(PanelsRun &run, NSArray<SimPlaylistController *> *panels) {
    auto manager = playlist_manager::get();
    BoundRun &bound = run.bound;
    const BoundPanels parts = boundPanels(run, panels);
    const std::string name = kBoundSteps[bound.step];
    const size_t f10k = playlistIndexOfGuidText(run.refs.f10k);
    const size_t f50k = playlistIndexOfGuidText(run.refs.f50k);
    const size_t scratch = playlistIndexOfGuidText(run.refs.scratch);
    bound.via = -1;
    bound.dragIndices = bound.dragSource = bound.dragRef = bound.dragPaths = bound.dragActive = "-";
    if (name == "bound_start") {
        if (f10k == SIZE_MAX || f50k == SIZE_MAX) return "no_fixture";
        playlist_manager_v5::ptr manager5;
        const size_t active = manager->get_active_playlist();
        if (active != SIZE_MAX && playlist_manager_v5::tryGet(manager5)) {
            bound.start = manager5->playlist_get_guid(active);
            bound.hasStart = true;
        }
        bound.f10k = boundFixtureNow(f10k);
        bound.f50k = boundFixtureNow(f50k);
        return "";
    }
    if (name == "switch") {
        if (f50k == SIZE_MAX) return "no_fixture";
        const size_t count = manager->playlist_get_item_count(f50k);
        if (count < kBoundScratchTracks) return "fixture_too_short";
        metadb_handle_list part;
        for (size_t k = 0; k < kBoundScratchTracks; k++) {
            metadb_handle_ptr handle;
            if (!manager->playlist_get_item_handle(handle, f50k, count - 1 - k)) return "no_track";
            part.add_item(handle);
        }
        const size_t made = manager->create_playlist(kBoundScratchName, pfc_infinite, pfc_infinite);
        if (made == SIZE_MAX) return "create_failed";
        run.refs.scratch = playlistGuidText(made);
        manager->playlist_add_items(made, part, pfc::bit_array_false());
        manager->set_active_playlist(made);
        return "";
    }
    if (name == "edit_active") {
        if (scratch == SIZE_MAX) return "no_scratch";
        const size_t count = manager->playlist_get_item_count(scratch);
        metadb_handle_ptr handle;
        if (count == 0 || !manager->playlist_get_item_handle(handle, scratch, count - 1)) return "no_track";
        manager->playlist_insert_items(scratch, 0, pfc::list_single_ref_t<metadb_handle_ptr>(handle), pfc::bit_array_false());
        return "";
    }
    if (name == "edit_bound") {
        // W6f: A first responder first, which sets its selection (D209), then the track added selected, so A's selection
        // grows by one through an edit the session builds on: what reaches Properties then is editFinished's set, with
        // Properties before it in pre_selection. Its checks come before it does anything.
        if (f10k == SIZE_MAX) return "no_fixture";
        SimPlaylistController *controller = boundPanelAt(panels, parts.a);
        if (!controller) return "no_panel";
        metadb_handle_ptr handle;
        if (!manager->playlist_get_item_handle(handle, f10k, 0)) return "no_track";
        bound.via = parts.a;
        SimPlaylistView *view = controller.playlistView;
        const std::string why = boundFirstResponder(bound, view);
        if (!why.empty()) return why;
        bound.preSel = formatted("%lu", (unsigned long)view.selectedIndices.count);
        bound.preSelection = boundSelectionCount();
        manager->playlist_undo_backup(f10k);
        manager->playlist_insert_items(f10k, 0, pfc::list_single_ref_t<metadb_handle_ptr>(handle), pfc::bit_array_true());
        return "";
    }
    if (name == "select_active") {
        if (scratch == SIZE_MAX) return "no_scratch";
        if (manager->playlist_get_item_count(scratch) < kBoundSelectActive) return "too_short";
        manager->playlist_set_selection(scratch, pfc::bit_array_true(), pfc::bit_array_range(0, kBoundSelectActive));
        return "";
    }
    if (name == "select_bound") {
        SimPlaylistController *controller = boundPanelAt(panels, parts.b);
        if (!controller) return "no_panel";
        bound.via = parts.b;
        [controller probeScrollToTop];
        SimPlaylistView *view = controller.playlistView;
        NSPoint unused = NSZeroPoint;
        std::string why = listopsTrackPoint(view, 0, false, &unused);
        if (why.empty()) why = listopsTrackPoint(view, kBoundSelectLast, false, &unused);
        if (!why.empty()) return why;
        // The order a click has in the app: -[NSWindow sendEvent:] makes the view first responder before its mouseDown:,
        // so D209's set at becoming first responder has what B held before the click (pre_sel, and Properties then,
        // pre_selection), and the clicked rows reach Properties only through the selection change that follows (the
        // mixed verdict's click check). Where B is A (bound-mixed) it already is, since edit_bound (W6f).
        why = boundFirstResponder(bound, view);
        if (!why.empty()) return why;
        bound.preSel = formatted("%lu", (unsigned long)view.selectedIndices.count);
        bound.preSelection = boundSelectionCount();
        boundClick(bound, view, 0, 0);
        return boundClick(bound, view, kBoundSelectLast, NSEventModifierFlagShift);
    }
    if (name == "undo_bound") {
        SimPlaylistController *controller = boundPanelAt(panels, parts.a);
        if (!controller) return "no_panel";
        bound.via = parts.a;
        SimPlaylistView *view = controller.playlistView;
        const std::string why = boundFirstResponder(bound, view);
        if (!why.empty()) return why;
        NSEvent *event = listopsKeyEvent(view, @"z", 6, NSEventModifierFlagCommand);
        return [view performKeyEquivalent:event] ? "" : "key_not_taken";
    }
    if (name == "queue_bound") {
        SimPlaylistController *controller = boundPanelAt(panels, parts.b);
        if (!controller) return "no_panel";
        bound.via = parts.b;
        SimPlaylistView *view = controller.playlistView;
        if (!view.window) return "no_window";
        [view keyDown:listopsKeyEvent(view, @"q", 12, 0)];
        return "";
    }
    if (name == "focus_bound" || name == "focus_active") {
        const long place = name == "focus_bound" ? parts.b : parts.active;
        SimPlaylistController *controller = boundPanelAt(panels, place);
        if (!controller) return "no_panel";
        bound.via = place;
        if (name == "focus_bound" && parts.b == parts.a) {
            const std::string why = boundSelectBeforeFocus(bound, panels, parts, f10k);
            if (!why.empty()) return why;
            // The focus change itself a poll later: boundFocusAfterTurn.
            bound.focusAfterTurn = controller;
            return "";
        }
        return boundFirstResponder(bound, controller.playlistView);
    }
    if (name == "drag_bound" || name == "drag_bound_active") {
        // B's drag with S active, then A's once its playlist is: panel 2's and panel 1's in bound-pair (K6). Where B is A
        // (bound-mixed), A's both times.
        const bool first = name == "drag_bound";
        const long place = first ? parts.b : parts.a;
        SimPlaylistController *controller = boundPanelAt(panels, place);
        if (!controller) return "no_panel";
        bound.via = place;
        const std::string why = boundReadDrag(run, controller.playlistView);
        if (!why.empty()) return why;
        // A's playlist made active for drag_bound_active, whose drag waits for this step to settle.
        if (first) {
            if (f10k == SIZE_MAX) return "no_fixture";
            manager->set_active_playlist(f10k);
        }
        return "";
    }
    if (name == "put_back") {
        boundPutBack(run);
        return "";
    }
    return "unknown_step";
}

std::string boundFixtureFields(const char *prefix, size_t playlist) {
    if (playlist == SIZE_MAX) return formatted("%s_count=gone %s_order=- %s_undo=-", prefix, prefix, prefix);
    const BoundFixture now = boundFixtureNow(playlist);
    return formatted("%s_count=%lu %s_order=%016llx %s_undo=%d", prefix, (unsigned long)now.count, prefix,
                     (unsigned long long)now.order, prefix, playlist_manager::get()->playlist_is_undo_available(playlist) ? 1 : 0);
}

// "# bound_step": what the step did and what the host holds once it has settled. queue_* count the queue's entries by
// the playlist each names (m_playlist).
void boundNoteStep(const PanelsRun &run, const char *settle) {
    auto manager = playlist_manager::get();
    const BoundRun &bound = run.bound;
    const size_t f10k = playlistIndexOfGuidText(run.refs.f10k);
    const size_t f50k = playlistIndexOfGuidText(run.refs.f50k);
    const size_t scratch = playlistIndexOfGuidText(run.refs.scratch);
    pfc::list_t<t_playback_queue_item> queue;
    manager->queue_get_contents(queue);
    unsigned long in10k = 0, in50k = 0, inScratch = 0;
    for (size_t i = 0; i < queue.get_count(); i++) {
        const size_t playlist = queue[i].m_playlist;
        if (playlist == SIZE_MAX) continue;
        if (playlist == f10k) in10k++;
        if (playlist == f50k) in50k++;
        if (playlist == scratch) inScratch++;
    }
    note("bound_step",
         "step=%s settle=%s driven=%d why=%s via=%ld active=%s s_count=%s %s %s queue=%lu queue_f10k=%lu queue_f50k=%lu queue_s=%lu selection=%s restored=%d pre_sel=%s pre_selection=%s drag_indices=%s drag_source=%s drag_ref=%s drag_paths=%s drag_active=%s",
         kBoundSteps[bound.step], settle, bound.why.empty() ? 1 : 0, bound.why.empty() ? "-" : bound.why.c_str(), bound.via,
         boundRefClassOf(run.refs, manager->get_active_playlist()),
         scratch == SIZE_MAX ? "gone" : formatted("%lu", (unsigned long)manager->playlist_get_item_count(scratch)).c_str(),
         boundFixtureFields("f10k", f10k).c_str(), boundFixtureFields("f50k", f50k).c_str(),
         (unsigned long)queue.get_count(), in10k, in50k, inScratch, boundSelectionCount().c_str(), bound.restored10k ? 1 : 0,
         bound.preSel.c_str(), bound.preSelection.c_str(), bound.dragIndices.c_str(), bound.dragSource.c_str(),
         bound.dragRef.c_str(), bound.dragPaths.c_str(), bound.dragActive.c_str());
}

void boundRecordStep(PanelsRunPtr run, const char *settle) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    run->panels = MAX(run->panels, panels.count);
    const char *step = kBoundSteps[run->bound.step];
    note("panels_step", "step=%s settle=%s waited_ms=%llu panels=%lu", step, settle,
         (nowNs() - run->stepStartNs) / NSEC_PER_MSEC, (unsigned long)panels.count);
    boundNoteStep(*run, settle);
    panelsRecordLines(*run, step);
    flush(nullptr);
    run->bound.step++;
    if (run->bound.step < kBoundStepCount) {
        dispatch_async(dispatch_get_main_queue(), ^{
            boundStartStep(run);
        });
        return;
    }
    panelsAfterSteps(run);
}

// A trial error on the way: what the steps left taken out at once, then on to what comes after them.
void boundAbort(PanelsRunPtr run, const char *reason) {
    note("trial_error", "index=%lu reason=%s step=%s", (unsigned long)run->index, reason,
         run->bound.step < kBoundStepCount ? kBoundSteps[run->bound.step] : "-");
    try {
        boundPutBack(*run);
    } catch (const std::exception &) {
        note("trial_error", "index=%lu reason=bound_put_back_failed", (unsigned long)run->index);
    }
    run->next();
}

void boundWaitForStep(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        PanelsStepProgress progress;
        progress.panels = panels.count;
        progress.artRedrawPending = g_artRedrawAwaitingDraw;
        progress.changesPending = SimPlaylistCallbackManager::instance().changesPending();
        for (SimPlaylistController *controller in panels) {
            if ([controller probeEditWorkPending]) progress.workPending = true;
            if (panelHidden(controller)) continue;
            if ([controller probeArtRedrawScheduled]) progress.artRedrawPending = true;
            progress.unanswered += (uint64_t)panelArtOf(controller).unanswered;
        }
        const uint64_t now = nowNs();
        const bool ready = isPanelsStepReady(progress);
        if (!ready) {
            run->readySinceNs = 0;
        } else if (run->readySinceNs == 0) {
            run->readySinceNs = now;
        }
        if (isPanelsStepSettled(ready, ready ? now - run->readySinceNs : 0, now - g_lastDrawNs)) {
            boundRecordStep(run, "ok");
            return;
        }
        if (now - run->stepStartNs >= kPanelsStepCapNs) {
            run->timeouts++;
            boundRecordStep(run, "timeout");
            return;
        }
        afterMs(kPanelsPollMs, ^{
            boundWaitForStep(run);
        });
    } catch (const std::exception &e) {
        boundAbort(run, e.what());
    }
}

// focus_bound's second part where B is A, a poll after boundSelectBeforeFocus: at least one main-queue turn, so the
// host's selection has reached the panel (a dispatch_async hop) while it isn't first responder. What it holds then goes
// into the step's line, then the focus change, then the step settles as any does.
void boundFocusAfterTurn(PanelsRunPtr run) {
    try {
        BoundRun &bound = run->bound;
        SimPlaylistController *controller = bound.focusAfterTurn;
        bound.focusAfterTurn = nil;
        SimPlaylistView *view = controller.playlistView;
        if (!view) {
            bound.why = "no_panel";
        } else {
            bound.preSel = formatted("%lu", (unsigned long)view.selectedIndices.count);
            bound.preSelection = boundSelectionCount();
            bound.why = boundFirstResponder(bound, view);
        }
        afterMs(kPanelsPollMs, ^{
            boundWaitForStep(run);
        });
    } catch (const std::exception &e) {
        boundAbort(run, e.what());
    }
}

void boundStartStep(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        run->stepStartNs = nowNs();
        run->readySinceNs = 0;
        run->drawsAtStart.clear();
        for (SimPlaylistController *controller in panels) {
            run->drawsAtStart[(__bridge const void *)controller.playlistView] = panelDraws(controller.playlistView);
        }
        run->bound.preSel = "-";
        run->bound.preSelection = "-";
        run->bound.why = boundRunStep(*run, panels);
        if (run->bound.focusAfterTurn) {
            afterMs(kPanelsPollMs, ^{
                boundFocusAfterTurn(run);
            });
            return;
        }
        afterMs(kPanelsPollMs, ^{
            boundWaitForStep(run);
        });
    } catch (const std::exception &e) {
        boundAbort(run, e.what());
    }
}

// --- Trial kind "styles": settings steps that change the layout and nothing else, and what each one cost. ---
//
// Phase 6's exit, styles switch without re-detection: a change of a kLayout setting derives the rows again from the groups
// already in memory, and reads nothing. See docs/OPEN_PATH_PROBE.md, "Trial kind styles". The trial switches to its
// playlist as a switch trial does and waits for that to settle (isSettled); with no layout file that open is a first
// visit, and its continuation is the one detection job the whole trial should have. Then each of the plan's steps in
// turn: the config overlay on (on to the end of the process, so no write of the panel's reaches config.sqlite from then
// on), the step's settings written to it, SimPlaylistSettingsChangedNotification posted as Preferences does, and a wait
// for isStylesStepSettled. Once it has settled, or after kTrialTimeoutNs, the step's line, then the panel rendered at 2x
// as a shot is (renderPanelOffscreen), written as styles-<step>-<name>.png next to the plan: it shows the library and
// stays in the launch's folder. At the end, round_trip_equal (the first step's render and the last step's, byte for
// byte outside the scroll view's scrollers, diffRendersOutside: an overlay knob's fade is AppKit's, D187) and anchor_back
// (stylesAnchorBack). With the scrollers' pixels left out, nothing in the renders shows the document's height or scroll
// extent any more, so each step's line has the view's document height and the clip's (doc_h, clip_h), and probe_report.py
// holds the first and last steps' doc_h to each other.
//
// A step is a settings step, as above, or from Y10 a width step: {"name": ..., "width": <points>}, no settings. It changes
// the width of the panel's scroll view by that many points, in its own superview (stylesSetScrollWidth): the clip's width
// changes by the step, and reaches the view through the clip's frame change, as a live resize's does, while the window and
// the host's frame for the panel stay as they were (a window's change would split among the layout's panels). It posts
// nothing, so it waits for no settings_applied (StylesStepProgress::widthStep), and for a draw only if the clip's width
// changed. Its line has what the view had before it: the clip's width, Grid's column count, the anchor's track and the top
// of the item it draws in, from the viewport's top, then that item's top after it (stylesItemY). A settings step lays the
// header and the scroll view out again where the header shows or hides (layoutHeaderAndScrollView), which also puts a
// width step's change back; a trial that ends with the scroll view's width not its superview's, as that layout gives it,
// after a width step, puts it back itself (stylesEnd). Every step's line also has its apply spans (applies), the display
// style the plan's settings so far asked for (asked_style, -1 before one did), Grid's column count and, in Grid, the art
// window the plan is given (-probeGridArtWanted:, the tiles wanted and in view and their bytes, against D175's 48 MiB).
//
// From Y11 a step may be an open step, {"name": ..., "grid_open": 1}, no settings: a tile's click on a Grid group beside
// the anchor's in its tile row (-probeGridGroupStartBeside:, then -probeGridToggleGroupAt:), so the group opens under that
// row and neither the viewport's top nor the anchor's item moves (the view keeps its hint, section 2.4). 1 is the only
// value it takes. It posts nothing and waits for no settings_applied (StylesStepProgress::openStep), and for a draw only if
// the view took the click. Its line has what the view had before it: the open group, the document's height, the anchor's
// track and the top of its item from the viewport's top, then that top after it. Every step's line has Grid's open group
// (grid_open, by its first track, -1 for none), which the view keeps in any style, so a step to List and back to Grid
// shows it still open.
//
// What a step's line counts comes from mark() while g_stylesCounting is on, from the trial's start to its end, and only
// this trial turns it on. Its "rebuilds" is rebuild_b, which PlaylistViewportSession::open marks at every open of the list
// (a switch, a kGrouping change's redetect, an edit planned Redetect, a refresh that opens the list again), plus
// job_compile_b, which GroupDetectionService::detectAsync marks at every detection job's start. Since S20 an edit's refresh
// that doesn't open the list (PlaylistViewportSession::applyEdits: a window moved, a span, flat rows) changes the groups
// through commitEditedLayout and applyRawLayout with no rebuild_b, and a span read on main (detectSpanNow) has no
// job_compile_b either: those mark delta_b and span_sync_b, which probe_report.py's styles verdict reads from the events. A
// derive is never one: that is the apply span (SimPlaylistPanelSide::push), which a step times. Its renders come after its
// line and outside its time, as do its file writes. As in the shots, a function that makes a block takes the run by value.

std::atomic<bool> g_stylesCounting{false};
std::atomic<uint32_t> g_stylesEventCounts[event_count];  // by event, while counting
std::atomic<uint32_t> g_stylesClasses{0};                // settings_applied's classes since the step's post, ORed
std::atomic<uint32_t> g_stylesPreviewClasses{0};         // style_preview's classes since a preview part began, ORed (Y14)
// The component's own config writes, through the overlay's hooks (configOverlayWriteInt, configOverlayWriteString), and
// while g_recordConfigWrites is on the keys, in order: what a preview step or the menu trial holds to none, or to its
// choice's two keys once (Y14). The probe's own writes go to the overlay directly and aren't counted.
std::atomic<uint64_t> g_componentConfigWrites{0};
std::atomic<bool> g_recordConfigWrites{false};
std::mutex g_configWriteKeysMutex;
std::vector<std::string> g_configWriteKeys;  // under the mutex
// The menu trial's record of what the Display Style menu, its host and the preview did, in order (style_menu and
// style_preview marks), while on. Main thread.
bool g_recordStyleMenu = false;
std::string g_styleMenuOrder;

// Z6 (p8-design L5): from a "# welcome_shown" to the next "# welcome_end", every write that reaches the hooks, by name or
// family (welcomeWriteName), so the welcome trial's verdict can hold the writes the sheet made to the ones its welcome_end
// names: a write of the value already stored changes no file, so the census can't see it.
std::atomic<bool> g_welcomeRecording{false};
std::vector<std::string> g_welcomeWrites;  // under g_configWriteKeysMutex
// Z6's negative control (L5): the plan's "welcome_fault": "extra_write" (startPlan). Main thread.
bool g_welcomeFaultExtraWrite = false;
// N11 (p9-design P9-1): the plan's "browsing_offered": true (startPlan), the --browsing-hidden negative control, which
// PlayRouterService.mm's browsingModeRead asks for on any thread.
std::atomic<bool> g_browsingOfferedByPlan{false};
// P9-8 (N15): the plan's "own_window" (startPlan), true without it.
std::atomic<bool> g_ownWindowByPlan{true};
// K2's default-action recorder lines so far (noteRecorded), which the browsing_hidden trial counts around its Option+Return.
// Main thread.
unsigned g_defaultActionsRecorded = 0;

void noteConfigWrite(const char *key) {
    g_componentConfigWrites.fetch_add(1, std::memory_order_relaxed);
    if (g_welcomeRecording.load(std::memory_order_relaxed)) {
        std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
        g_welcomeWrites.push_back(welcomeWriteName(key ? key : ""));
    }
    if (!g_recordConfigWrites.load(std::memory_order_relaxed)) return;
    std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
    g_configWriteKeys.push_back(key ? key : "");
}

// The keys recorded since the last clear, as the component names them (without foo_simplaylist_mac.), joined by commas,
// "-" for none.
std::string configWriteKeysText() {
    std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
    std::string text;
    for (const std::string &key : g_configWriteKeys) text += (text.empty() ? "" : ",") + key;
    return text.empty() ? std::string("-") : text;
}

void clearConfigWriteKeys() {
    std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
    g_configWriteKeys.clear();
}

// The writes the hooks have kept since the last "# welcome_shown", by name or family as "# welcome_writes" names them,
// joined by commas, "-" for none: what the welcome trial's preview check finds (D310), before the answer.
std::string welcomeWritesSoFar() {
    std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
    std::string keys;
    for (const std::string &key : g_welcomeWrites) keys += (keys.empty() ? "" : ",") + key;
    return keys.empty() ? std::string("-") : keys;
}

// A style_menu or style_preview mark, into the menu trial's record while it's on.
void noteStyleMenuMark(uint16_t ev, int32_t a, int32_t b, int32_t c) {
    if (!g_recordStyleMenu) return;
    static const char *const kMenuNames[] = {"-", "open", "highlight", "close", "action", "return", "end", "revert"};
    std::string word;
    if (ev == style_menu) {
        word = a >= 0 && a < (int32_t)(sizeof(kMenuNames) / sizeof(kMenuNames[0])) ? kMenuNames[a] : "menu?";
        if (a == style_menu_highlight || a == style_menu_action) word += formatted(":%d", b);
        if (a == style_menu_end) word += formatted(":%d", b);
    } else {
        word = c == 2 ? "apply_revert" : c == 3 ? "apply_commit" : c == 4 ? "apply_look" : "apply";
        word += formatted(":%d:%d", b, a);
    }
    g_styleMenuOrder += (g_styleMenuOrder.empty() ? "" : ",") + word;
}
std::atomic<uint64_t> g_stylesApplyBeganNs{0};           // the apply span under way, 0 for none
std::atomic<uint64_t> g_stylesApplyNs{0};                // every apply span's time so far
// The step's post, 0 between steps, and its first draw of the panel since, 0 for none yet. Main thread.
uint64_t g_stylesPostNs = 0;
uint64_t g_stylesFirstDrawNs = 0;

// From mark(), on any thread, while g_stylesCounting is on. The apply span and settings_applied are main's.
void countForStyles(uint16_t ev, int32_t a, uint64_t t) {
    if (ev >= event_count) return;
    g_stylesEventCounts[ev].fetch_add(1, std::memory_order_relaxed);
    if (ev == apply_b) {
        g_stylesApplyBeganNs.store(t, std::memory_order_relaxed);
    } else if (ev == apply_e) {
        const uint64_t began = g_stylesApplyBeganNs.exchange(0, std::memory_order_relaxed);
        if (began != 0 && t >= began) g_stylesApplyNs.fetch_add(t - began, std::memory_order_relaxed);
    } else if (ev == settings_applied) {
        g_stylesClasses.fetch_or((uint32_t)a, std::memory_order_relaxed);
    } else if (ev == style_preview) {
        g_stylesPreviewClasses.fetch_or((uint32_t)a, std::memory_order_relaxed);
    }
}

// From onDraw, at the draw's end: the step's first draw of the panel since its post.
void noteStylesDraw(SimPlaylistView *view, uint64_t t) {
    if (g_stylesPostNs == 0 || g_stylesFirstDrawNs != 0) return;
    SimPlaylistController *controller = g_controller;
    if (controller && controller.playlistView == view) g_stylesFirstDrawNs = t;
}

// The counts a step's line has, as they stand. Each is cumulative while counting; a step takes the difference.
struct StylesCounts {
    uint64_t rebuilds = 0;  // rebuild_b and job_compile_b
    uint64_t jobs = 0;      // job_compile_b
    uint64_t queries = 0;   // query_called
    uint64_t syncs = 0;     // every sync*_b: sync_b, sync_handles_b, sync_compile_b, sync_build_b and the rest
    uint64_t durWalks = 0;  // dur_walk_b
    uint64_t applies = 0;   // apply_b: the apply spans begun, each a derive (SimPlaylistPanelSide::push)
    uint64_t applyNs = 0;   // the apply spans' time
    uint64_t previews = 0;  // style_preview: the live preview's steps on the panel (Y14)
};

bool isSyncBegin(size_t ev) {
    const char *name = kEventNames[ev];
    const size_t length = strlen(name);
    return strncmp(name, "sync", 4) == 0 && length > 2 && strcmp(name + length - 2, "_b") == 0;
}

StylesCounts stylesCountsNow() {
    auto count = [](uint16_t ev) { return (uint64_t)g_stylesEventCounts[ev].load(std::memory_order_relaxed); };
    StylesCounts counts;
    counts.jobs = count(job_compile_b);
    counts.rebuilds = count(rebuild_b) + counts.jobs;
    counts.queries = count(query_called);
    counts.durWalks = count(dur_walk_b);
    counts.applies = count(apply_b);
    counts.previews = count(style_preview);
    for (size_t ev = 0; ev < event_count; ev++) {
        if (isSyncBegin(ev)) counts.syncs += count((uint16_t)ev);
    }
    counts.applyNs = g_stylesApplyNs.load(std::memory_order_relaxed);
    return counts;
}

StylesCounts operator-(const StylesCounts &now, const StylesCounts &before) {
    StylesCounts out;
    out.rebuilds = now.rebuilds - before.rebuilds;
    out.jobs = now.jobs - before.jobs;
    out.queries = now.queries - before.queries;
    out.syncs = now.syncs - before.syncs;
    out.durWalks = now.durWalks - before.durWalks;
    out.applies = now.applies - before.applies;
    out.applyNs = now.applyNs - before.applyNs;
    out.previews = now.previews - before.previews;
    return out;
}

struct StylesRun {
    NSUInteger index = 0;
    NSDictionary *spec = nil;
    NSArray<NSDictionary *> *steps = nil;
    size_t step = 0;               // the step under way, or how many ran
    std::shared_ptr<TimedTrial> open;  // the switch, as a switch trial's
    StylesCounts atStart;          // from before the switch
    StylesCounts atPost;           // the step's, from just before its post
    uint64_t settingsAppliedAtPost = 0;
    uint64_t drawsAtPost = 0;
    unsigned timeouts = 0;
    NSBitmapImageRep *firstRender = nil;
    NSBitmapImageRep *lastRender = nil;
    std::vector<PixelRect> firstScrollers;  // the scrollers' rects in the first step's render, then the last's
    std::vector<PixelRect> lastScrollers;
    long firstTop = -1;
    double firstOffset = 0;
    long lastTop = -1;
    double lastOffset = 0;
    // The display style the steps so far asked for, by their settings' display_style; -1 before one did.
    long askedStyle = -1;
    // The width step under way (Y10), and what the view had before it.
    struct WidthStep {
        bool active = false;
        double points = 0;         // the step's change of the scroll view's width
        double clipBefore = -1;    // the clip's width, -1 with no scroll view
        long columnsBefore = 0;    // Grid's column count, 0 outside Grid or with no groups
        long anchorIndex = -1;     // the anchor's track, -1 with none
        double anchorYBefore = 0;  // the top of the item it draws in, from the viewport's top
        bool changed = false;      // the clip's width changed
    } width;
    // A width step has changed the scroll view's width: the end puts back the layout's width if it's still another.
    bool widthStepped = false;
    // The open step under way (Y11), and what the view had before it.
    struct OpenStep {
        bool active = false;
        long target = -1;          // the first track of the group it clicked, -1 for none beside the anchor's
        bool toggled = false;      // the view took the click
        long openBefore = -1;      // Grid's open group, by its first track, -1 for none
        double docBefore = -1;     // the document's height, -1 with no view
        long anchorIndex = -1;     // the anchor's track, -1 with none
        double anchorYBefore = 0;  // the top of the item it draws in, from the viewport's top
    } openStep;
    // The preview step under way (Y14): the live preview driven as the Display Style menu drives it, with no menu and no
    // delay, in parts: each choice, then the end, a revert or a commit.
    struct PreviewStep {
        bool active = false;
        std::vector<long> choices;    // kDisplayStyleChoices' indices, in order
        long commit = -1;             // the choice the end commits, -1 for a revert
        size_t part = 0;              // the choice under way; past the last, the end
        bool ending = false;
        long pinIndex = -1;           // the track it pins, as a right-click on it would
        uint64_t partPostNs = 0;      // the part's start
        uint64_t drawsAtPart = 0;
        unsigned partsSettled = 0;
        unsigned partTimeouts = 0;
        uint32_t classes = 0;         // style_preview's classes over the step, ORed
        uint64_t configWritesAtBegin = 0;
        NSBitmapImageRep *firstRender = nil;  // the panel before the session began, for the step's own round trip
        std::vector<PixelRect> firstScrollers;
    } preview;
    dispatch_block_t next = nil;
};
using StylesRunPtr = std::shared_ptr<StylesRun>;

// The clip's width in points, -1 with no view or no scroll view.
double stylesClipWidth(SimPlaylistView *view) {
    NSScrollView *scrollView = view.enclosingScrollView;
    return scrollView ? (double)NSWidth(scrollView.contentView.bounds) : -1;
}

// The top of the item a track draws in, from the viewport's top: its own row in List and Rows, in Grid its tile row, or its
// own row in the open group. NAN with no such track or no scroll view.
double stylesItemY(SimPlaylistView *view, NSInteger index) {
    NSScrollView *scrollView = view.enclosingScrollView;
    if (!scrollView || index < 0) return NAN;
    const NSInteger row = [view rowForPlaylistIndex:index];
    if (row < 0) return NAN;
    return (double)(NSMinY([view rectForRow:row]) - NSMinY(scrollView.contentView.bounds));
}

// Changes the width of the panel's scroll view by points, in its own superview, and nothing else. False with no scroll
// view, or none to take from.
bool stylesSetScrollWidth(SimPlaylistView *view, double points) {
    NSScrollView *scrollView = view.enclosingScrollView;
    if (!scrollView) return false;
    NSRect frame = scrollView.frame;
    const CGFloat width = NSWidth(frame) + (CGFloat)points;
    if (!(width > 0)) return false;
    frame.size.width = width;
    scrollView.frame = frame;
    return true;
}

// The scroll view's width put back to its superview's, which is what the controller's layout gives it
// (layoutHeaderAndScrollView: the root's width), if it's another. The points it moved, 0 for none or no scroll view.
double stylesRestoreScrollWidth(SimPlaylistView *view) {
    NSScrollView *scrollView = view.enclosingScrollView;
    NSView *superview = scrollView.superview;
    if (!scrollView || !superview) return 0;
    const CGFloat moved = NSWidth(superview.bounds) - NSWidth(scrollView.frame);
    if (moved == 0) return 0;
    stylesSetScrollWidth(view, (double)moved);
    return (double)moved;
}

// A number as the line has it, with "-" for NAN.
std::string stylesPoints(double value) {
    return std::isnan(value) ? std::string("-") : formatted("%.2f", value);
}

void stylesStartStep(StylesRunPtr run);

// The panel's scroll view's vertical and horizontal scrollers, where renderPanelOffscreen's render of the root at scale
// has them: in pixels from its top left, grown to whole pixels, or empty for a scroller that's hidden or not there, and
// both empty for a panel with no render.
std::pair<PixelRect, PixelRect> stylesScrollerRects(SimPlaylistController *controller, CGFloat scale) {
    if (!controller || panelHidden(controller)) return {};
    NSView *root = controller.view;
    const NSSize size = root.bounds.size;
    const int wide = (int)llround(size.width * scale);
    const int high = (int)llround(size.height * scale);
    NSScrollView *scrollView = controller.playlistView.enclosingScrollView;
    auto rectOf = [&](NSScroller *scroller) {
        if (!scroller || scroller.isHiddenOrHasHiddenAncestor || ![scroller isDescendantOf:root]) return PixelRect();
        const NSRect inRoot = [scroller convertRect:scroller.bounds toView:root];
        return shotPixelRect(NSMinX(inRoot), NSMinY(inRoot), NSWidth(inRoot), NSHeight(inRoot), size.height, scale, wide,
                             high);
    };
    return {rectOf(scrollView.verticalScroller), rectOf(scrollView.horizontalScroller)};
}

// round_trip_equal's comparison: both renders' scrollers left out (diffRendersOutside). Nothing compared, sameSize false,
// unless both renders are there, the same size and 8-bit RGBA.
RenderDiff stylesRoundTripDiff(const StylesRun &run) {
    NSBitmapImageRep *a = run.firstRender;
    NSBitmapImageRep *b = run.lastRender;
    if (!a || !b || a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh || a.bitsPerPixel != 32 ||
        b.bitsPerPixel != 32 || a.isPlanar || b.isPlanar) {
        return RenderDiff();
    }
    std::vector<PixelRect> leftOut = run.firstScrollers;
    leftOut.insert(leftOut.end(), run.lastScrollers.begin(), run.lastScrollers.end());
    return diffRendersOutside(a.bitmapData, (size_t)a.bytesPerRow, b.bitmapData, (size_t)b.bytesPerRow, (int)a.pixelsWide,
                              (int)a.pixelsHigh, leftOut);
}

void stylesEnd(const StylesRunPtr &run, const char *status) {
    g_stylesPostNs = 0;
    if (run->widthStepped) {
        run->widthStepped = false;
        SimPlaylistView *view = g_controller.playlistView;
        const double moved = view ? stylesRestoreScrollWidth(view) : 0;
        if (moved != 0) note("styles_width", "restored=1 points=%.2f", moved);
    }
    const StylesCounts total = stylesCountsNow() - run->atStart;
    g_stylesCounting.store(false, std::memory_order_relaxed);
    const bool allRan = run->step == run->steps.count && run->steps.count > 1;
    const RenderDiff diff = stylesRoundTripDiff(*run);
    const bool roundTrip = allRan && rendersMatchOutside(diff);
    const std::string diffOutside = diff.sameSize ? formatted("%llu", (unsigned long long)diff.outside) : "-";
    const std::string diffInside = diff.sameSize ? formatted("%llu", (unsigned long long)diff.inside) : "-";
    const bool anchorBack = allRan && stylesAnchorBack(run->firstTop, run->firstOffset, run->lastTop, run->lastOffset);
    const std::shared_ptr<TimedTrial> &open = run->open;
    const bool activeOk = open && open->target != SIZE_MAX && open->target == playlist_manager::get()->get_active_playlist();
    NSInteger seed = 0;
    const bool anchorOk = !open || !integerField(run->spec, @"anchor_seed", &seed) || seed == open->anchorIndex;
    flush(nullptr);
    note("trial_end",
         "index=%lu kind=styles status=%s elapsed_ms=%llu steps=%zu planned=%lu timeouts=%u rebuilds=%llu jobs=%llu query_called=%llu round_trip_equal=%d anchor_back=%d first_top=%ld first_offset=%.2f last_top=%ld last_offset=%.2f active_ok=%d anchor_ok=%d anchor_index=%ld anchor_offset=%.2f round_trip_diff_px=%s round_trip_scroller_diff_px=%s",
         (unsigned long)run->index, status, open ? (nowNs() - open->startNs) / NSEC_PER_MSEC : 0ULL, run->step,
         (unsigned long)run->steps.count, run->timeouts, total.rebuilds, total.jobs, total.queries, roundTrip ? 1 : 0,
         anchorBack ? 1 : 0, run->firstTop, run->firstOffset, run->lastTop, run->lastOffset, activeOk ? 1 : 0,
         anchorOk ? 1 : 0, open ? (long)open->anchorIndex : -2L, open ? open->anchorOffset : 0.0, diffOutside.c_str(),
         diffInside.c_str());
    run->firstRender = nil;
    run->lastRender = nil;
    afterMs(kBetweenTrialsMs, run->next);
}

// A step's line once it has settled or run out of time, its render, then the next step or the end.
void stylesRecordStep(StylesRunPtr run, const char *settle) {
    const uint64_t now = nowNs();
    const uint64_t postNs = g_stylesPostNs;
    const uint64_t firstDrawNs = g_stylesFirstDrawNs;
    const uint64_t lastDrawNs = g_lastDrawNs;  // the draw the step settled on
    g_stylesPostNs = 0;                        // what follows draws for the record, not for the step
    const StylesCounts counts = stylesCountsNow() - run->atPost;
    const unsigned classes = g_stylesClasses.load(std::memory_order_relaxed);
    const unsigned long long applied = g_settingsApplied.load(std::memory_order_relaxed) - run->settingsAppliedAtPost;
    const unsigned long long draws = g_drawCount - run->drawsAtPost;
    SimPlaylistController *controller = g_controller;
    NSInteger top = -1;
    double offset = 0;
    if (![controller probeAnchorIndex:&top offset:&offset]) top = -1;
    const int artBucket = controller.playlistView.artPixels;
    // The settings' display style as the panel's view took it (DisplayStyle.h), -1 with no view.
    SimPlaylistView *view = controller.playlistView;
    const long long style = view ? (long long)[view probeDisplayStyle] : -1;
    const bool settled = strcmp(settle, "ok") == 0;
    const std::string firstDraw = firstDrawNs >= postNs && firstDrawNs != 0 ? formatted("%.2f", (double)(firstDrawNs - postNs) / 1e6) : "-";
    const std::string artSettled = settled && lastDrawNs >= postNs ? formatted("%.2f", (double)(lastDrawNs - postNs) / 1e6) : "-";
    NSDictionary *step = run->steps[run->step];
    const std::string name = tokenField(step, @"name");
    // Where the render below will have the scrollers, which round_trip_equal leaves out.
    const std::pair<PixelRect, PixelRect> scrollers = stylesScrollerRects(controller, kShotScale);
    // What the scrollers' pixels showed of the document, in points: its height, which the verdict holds the first and last
    // steps to, and the clip's, the two apart its scroll extent. "-" with no view, or no scroll view for the clip.
    const std::string docHeight = view ? formatted("%.2f", (double)NSHeight(view.frame)) : "-";
    const std::string clipHeight = view && view.enclosingScrollView ? formatted("%.2f", (double)view.viewportHeight) : "-";
    // Y10: what kind of step, its apply spans, the style the plan asked for, the clip's width and Grid's columns, and in
    // Grid the art window the plan is given; for a width step, what the view had before it, and its anchor's item after.
    const double clipWidth = view ? stylesClipWidth(view) : -1;
    const long columns = view ? (long)[view probeGridColumns] : 0;
    NSInteger tilesWanted = 0;
    NSInteger tilesVisible = 0;
    uint64_t wantedBytes = 0;
    const bool gridArt = view && [view probeGridArtWanted:&tilesWanted visible:&tilesVisible bytes:&wantedBytes];
    std::string grid = gridArt ? formatted("grid_tiles_wanted=%ld grid_tiles_visible=%ld grid_wanted_bytes=%llu",
                                           (long)tilesWanted, (long)tilesVisible, (unsigned long long)wantedBytes)
                               : std::string("grid_tiles_wanted=- grid_tiles_visible=- grid_wanted_bytes=-");
    const StylesRun::WidthStep &width = run->width;
    const StylesRun::OpenStep &opening = run->openStep;
    const StylesRun::PreviewStep &previewing = run->preview;
    const char *kind = width.active ? "width" : opening.active ? "open" : previewing.active ? "preview" : "settings";
    // Y11: Grid's open group on every step's line, and an open step's own fields.
    const long gridOpen = view ? (long)[view probeGridOpenStart] : -1;
    std::string widthText;
    if (opening.active) {
        widthText = formatted(" open_target=%ld toggled=%d grid_open_before=%ld doc_h_before=%s anchor_index=%ld anchor_y_before=%s anchor_y_after=%s",
                              opening.target, opening.toggled ? 1 : 0, opening.openBefore,
                              opening.docBefore >= 0 ? formatted("%.2f", opening.docBefore).c_str() : "-", opening.anchorIndex,
                              stylesPoints(opening.anchorYBefore).c_str(),
                              stylesPoints(view ? stylesItemY(view, opening.anchorIndex) : NAN).c_str());
    }
    if (previewing.active) {
        // Y14: the step's own round trip, the panel before the session began against the panel now; what the component
        // wrote to the config meanwhile; and whether a session is still under way.
        g_recordConfigWrites.store(false, std::memory_order_relaxed);
        NSBitmapImageRep *now = controller && !panelHidden(controller) ? renderPanelOffscreen(controller.view, kShotScale) : nil;
        const std::pair<PixelRect, PixelRect> nowScrollers = stylesScrollerRects(controller, kShotScale);
        std::vector<PixelRect> leftOut = previewing.firstScrollers;
        if (nowScrollers.first.w > 0) leftOut.push_back(nowScrollers.first);
        if (nowScrollers.second.w > 0) leftOut.push_back(nowScrollers.second);
        NSBitmapImageRep *first = previewing.firstRender;
        RenderDiff diff;
        if (first && now && first.pixelsWide == now.pixelsWide && first.pixelsHigh == now.pixelsHigh &&
            first.bitsPerPixel == 32 && now.bitsPerPixel == 32 && !first.isPlanar && !now.isPlanar) {
            diff = diffRendersOutside(first.bitmapData, (size_t)first.bytesPerRow, now.bitmapData, (size_t)now.bytesPerRow,
                                      (int)first.pixelsWide, (int)first.pixelsHigh, leftOut);
        }
        std::string choices;
        for (long choice : previewing.choices) choices += (choices.empty() ? "" : ",") + formatted("%ld", choice);
        const uint64_t previews = counts.previews;
        widthText = formatted(" preview_choices=%s commit=%ld pin_index=%ld previews=%llu preview_classes=%u parts_settled=%u parts=%zu config_writes=%llu keys_written=%s preview_equal=%d preview_diff_px=%s preview_scroller_diff_px=%s previewing_after=%d",
                              choices.c_str(), previewing.commit, previewing.pinIndex, (unsigned long long)previews,
                              previewing.classes, previewing.partsSettled, previewing.choices.size() + 1,
                              (unsigned long long)(g_componentConfigWrites.load(std::memory_order_relaxed) -
                                                   previewing.configWritesAtBegin),
                              configWriteKeysText().c_str(), diff.sameSize && rendersMatchOutside(diff) ? 1 : 0,
                              diff.sameSize ? formatted("%llu", (unsigned long long)diff.outside).c_str() : "-",
                              diff.sameSize ? formatted("%llu", (unsigned long long)diff.inside).c_str() : "-",
                              controller && [controller probeStylePreviewActive] ? 1 : 0);
    }
    if (width.active) {
        widthText = formatted(" width_pt=%.2f clip_w_before=%s columns_before=%ld anchor_index=%ld anchor_y_before=%s anchor_y_after=%s",
                              width.points, width.clipBefore >= 0 ? formatted("%.2f", width.clipBefore).c_str() : "-",
                              width.columnsBefore, width.anchorIndex, stylesPoints(width.anchorYBefore).c_str(),
                              stylesPoints(view ? stylesItemY(view, width.anchorIndex) : NAN).c_str());
    }
    flush(nullptr);
    noteAt("styles_step", now,
           "index=%lu step=%zu name=%s settle=%s waited_ms=%llu classes=%u applied=%llu rebuilds=%llu jobs=%llu query_called=%llu sync=%llu dur_walk=%llu apply_ms=%.3f first_draw_ms=%s art_settled_ms=%s draws=%llu top_index=%ld top_offset=%.2f art_bucket=%d style=%lld scroller_v_px=%s scroller_h_px=%s doc_h=%s clip_h=%s kind=%s applies=%llu asked_style=%ld clip_w=%s columns=%ld %s grid_open=%ld%s",
           (unsigned long)run->index, run->step, name.c_str(), settle, (now - postNs) / NSEC_PER_MSEC, classes, applied,
           counts.rebuilds, counts.jobs, counts.queries, counts.syncs, counts.durWalks, (double)counts.applyNs / 1e6,
           firstDraw.c_str(), artSettled.c_str(), draws, (long)top, offset, artBucket, style,
           pixelRectText(scrollers.first).c_str(), pixelRectText(scrollers.second).c_str(), docHeight.c_str(),
           clipHeight.c_str(), kind, counts.applies, run->askedStyle,
           clipWidth >= 0 ? formatted("%.2f", clipWidth).c_str() : "-", columns, grid.c_str(), gridOpen, widthText.c_str());
    run->width = StylesRun::WidthStep();
    run->openStep = StylesRun::OpenStep();
    run->preview = StylesRun::PreviewStep();

    NSBitmapImageRep *render = controller && !panelHidden(controller) ? renderPanelOffscreen(controller.view, kShotScale) : nil;
    if (render && render.CGImage) {
        const std::string file = formatted("styles-%zu-", run->step) + name + ".png";
        writeImagePng(render.CGImage, file.c_str(), "styles_png");
    } else {
        note("styles_png", "status=failed reason=no_render");
    }
    std::vector<PixelRect> scrollerRects;
    if (scrollers.first.w > 0) scrollerRects.push_back(scrollers.first);
    if (scrollers.second.w > 0) scrollerRects.push_back(scrollers.second);
    if (run->step == 0) {
        run->firstRender = render;
        run->firstScrollers = scrollerRects;
        run->firstTop = (long)top;
        run->firstOffset = offset;
    }
    run->lastRender = render;
    run->lastScrollers = scrollerRects;
    run->lastTop = (long)top;
    run->lastOffset = offset;
    if (!settled) run->timeouts++;
    run->step++;
    if (run->step < run->steps.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            stylesStartStep(run);
        });
        return;
    }
    stylesEnd(run, run->timeouts == 0 ? "ok" : "timeout");
}

void stylesWaitForStep(StylesRunPtr run) {
    try {
        const uint64_t now = nowNs();
        SimPlaylistController *controller = g_controller;
        StylesStepProgress progress;
        progress.widthStep = run->width.active;
        progress.openStep = run->openStep.active;
        progress.settingsApplied = g_settingsApplied.load(std::memory_order_relaxed) - run->settingsAppliedAtPost;
        progress.drawWanted = run->width.active      ? run->width.changed
                              : run->openStep.active ? run->openStep.toggled
                                                     : g_stylesClasses.load(std::memory_order_relaxed) != 0;
        progress.draws = g_drawCount - run->drawsAtPost;
        progress.sinceLastDrawNs = now - (progress.draws > 0 ? g_lastDrawNs : g_stylesPostNs);
        progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
        progress.panelWorkOut = [controller probeEditWorkPending];
        // Last, and only when it can decide: the count takes the cache's lock.
        if ((progress.widthStep || progress.openStep || progress.settingsApplied > 0) &&
            (!progress.drawWanted || progress.draws > 0) &&
            !progress.detectionOpen && !progress.panelWorkOut && progress.sinceLastDrawNs >= kSettledQuietNs) {
            progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];
            progress.artRedrawPending = artRedrawPending();
            progress.artSizeHolding = [controller probeArtSizeHolding];
            progress.artPlanStale = [controller probeArtPlanStale];
        }
        if (isStylesStepSettled(progress)) {
            stylesRecordStep(run, "ok");
            return;
        }
        if (now - g_stylesPostNs >= kTrialTimeoutNs) {
            stylesRecordStep(run, "timeout");
            return;
        }
        afterMs(kSettledPollMs, ^{
            stylesWaitForStep(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        stylesEnd(run, "error");
    }
}

// Ints and strings, as the store holds them, under the key without foo_simplaylist_mac., as the shots write theirs. A width
// step (Y10) writes nothing: it takes what the view has, then changes the scroll view's width by its points. It makes a
// block, so it takes the run by value.
void stylesStartWidthStep(StylesRunPtr run, NSNumber *points) {
    SimPlaylistView *view = g_controller.playlistView;
    StylesRun::WidthStep &width = run->width;
    width = StylesRun::WidthStep();
    width.active = true;
    width.points = points.doubleValue;
    width.clipBefore = view ? stylesClipWidth(view) : -1;
    width.columnsBefore = view ? (long)[view probeGridColumns] : 0;
    NSInteger index = -1;
    double offset = 0;
    if (![g_controller probeAnchorIndex:&index offset:&offset]) index = -1;
    width.anchorIndex = (long)index;
    width.anchorYBefore = view ? stylesItemY(view, index) : NAN;
    run->atPost = stylesCountsNow();
    run->settingsAppliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
    run->drawsAtPost = g_drawCount;
    g_stylesClasses.store(0, std::memory_order_relaxed);
    g_stylesFirstDrawNs = 0;
    g_stylesPostNs = nowNs();
    if (view && stylesSetScrollWidth(view, width.points)) {
        run->widthStepped = true;
        width.changed = stylesClipWidth(view) != width.clipBefore;
    } else {
        note("styles_error", "step=%zu no_width points=%.2f", run->step, width.points);
    }
    afterMs(kSettledPollMs, ^{
        stylesWaitForStep(run);
    });
}

// An open step (Y11) writes nothing: it takes what the view has, then clicks the tile of a group beside the anchor's in its
// tile row, as a plain click's mouse-up does. It makes a block, so it takes the run by value.
void stylesStartOpenStep(StylesRunPtr run) {
    SimPlaylistView *view = g_controller.playlistView;
    StylesRun::OpenStep &opening = run->openStep;
    opening = StylesRun::OpenStep();
    opening.active = true;
    opening.openBefore = view ? (long)[view probeGridOpenStart] : -1;
    opening.docBefore = view ? (double)NSHeight(view.frame) : -1;
    NSInteger index = -1;
    double offset = 0;
    if (![g_controller probeAnchorIndex:&index offset:&offset]) index = -1;
    opening.anchorIndex = (long)index;
    opening.anchorYBefore = view ? stylesItemY(view, index) : NAN;
    opening.target = view && index >= 0 ? (long)[view probeGridGroupStartBeside:index] : -1;
    run->atPost = stylesCountsNow();
    run->settingsAppliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
    run->drawsAtPost = g_drawCount;
    g_stylesClasses.store(0, std::memory_order_relaxed);
    g_stylesFirstDrawNs = 0;
    g_stylesPostNs = nowNs();
    opening.toggled = opening.target >= 0 && [view probeGridToggleGroupAt:(NSInteger)opening.target];
    if (!opening.toggled) note("styles_error", "step=%zu no_open target=%ld", run->step, opening.target);
    afterMs(kSettledPollMs, ^{
        stylesWaitForStep(run);
    });
}

// A track in the middle of the panel's view, as a right-click there would pin it: the track row under the view's middle,
// or the first below it; else the viewport's top track. -1 with none.
NSInteger probeTrackInView(SimPlaylistController *controller) {
    SimPlaylistView *view = controller.playlistView;
    if (!view) return -1;
    const NSRect visible = view.visibleRect;
    for (CGFloat y = NSMidY(visible); y < NSMaxY(visible); y += 4) {
        for (CGFloat x : {NSMidX(visible), NSMinX(visible) + 8}) {
            const NSInteger row = [view rowAtPoint:NSMakePoint(x, y)];
            const NSInteger index = row >= 0 ? [view playlistIndexForRow:row] : -1;
            if (index >= 0) return index;
        }
    }
    NSInteger top = -1;
    double offset = 0;
    return [controller probeAnchorIndex:&top offset:&offset] ? top : -1;
}

void stylesPreviewNext(StylesRunPtr run);

// A preview step's part has settled, or run out of time: a choice's render, then the next part; the end's, the step's line.
void stylesPreviewPartDone(StylesRunPtr run, bool settled) {
    StylesRun::PreviewStep &preview = run->preview;
    preview.classes |= g_stylesPreviewClasses.load(std::memory_order_relaxed);
    if (settled) {
        preview.partsSettled++;
    } else {
        preview.partTimeouts++;
    }
    if (preview.ending) {
        stylesRecordStep(run, preview.partTimeouts == 0 ? "ok" : "timeout");
        return;
    }
    SimPlaylistController *controller = g_controller;
    NSBitmapImageRep *render = controller && !panelHidden(controller) ? renderPanelOffscreen(controller.view, kShotScale) : nil;
    if (render && render.CGImage) {
        // Its own tag: the step's render, styles_png, comes with its line, as every step's does.
        const std::string file = formatted("styles-%zu-", run->step) + tokenField(run->steps[run->step], @"name") +
                                 formatted("-c%ld.png", preview.choices[preview.part]);
        writeImagePng(render.CGImage, file.c_str(), "styles_preview_png");
    } else {
        note("styles_preview_png", "status=failed reason=no_render");
    }
    preview.part++;
    dispatch_async(dispatch_get_main_queue(), ^{
        stylesPreviewNext(run);
    });
}

// A part settles as a settings step does, with the preview's style_preview in place of settings_applied
// (StylesStepProgress::previewStep): a draw if it changed anything, nothing out, every cover in view in, the quiet.
void stylesWaitForPreviewPart(StylesRunPtr run) {
    try {
        const uint64_t now = nowNs();
        const StylesRun::PreviewStep &preview = run->preview;
        SimPlaylistController *controller = g_controller;
        StylesStepProgress progress;
        progress.previewStep = true;
        progress.drawWanted = g_stylesPreviewClasses.load(std::memory_order_relaxed) != 0;
        progress.draws = g_drawCount - preview.drawsAtPart;
        progress.sinceLastDrawNs = now - (progress.draws > 0 ? g_lastDrawNs : preview.partPostNs);
        progress.detectionOpen = g_detectionOpen.load(std::memory_order_relaxed);
        progress.panelWorkOut = [controller probeEditWorkPending];
        if ((!progress.drawWanted || progress.draws > 0) && !progress.detectionOpen && !progress.panelWorkOut &&
            progress.sinceLastDrawNs >= kSettledQuietNs) {
            progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount];
            progress.artRedrawPending = artRedrawPending();
            progress.artSizeHolding = [controller probeArtSizeHolding];
            progress.artPlanStale = [controller probeArtPlanStale];
        }
        if (isStylesStepSettled(progress)) {
            stylesPreviewPartDone(run, true);
            return;
        }
        if (now - preview.partPostNs >= kTrialTimeoutNs) {
            stylesPreviewPartDone(run, false);
            return;
        }
        afterMs(kSettledPollMs, ^{
            stylesWaitForPreviewPart(run);
        });
    } catch (const std::exception &e) {
        g_recordConfigWrites.store(false, std::memory_order_relaxed);
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        stylesEnd(run, "error");
    }
}

// The next part: a choice shown as a highlight resting on it shows it, or past the last the end, a revert or the commit.
void stylesPreviewNext(StylesRunPtr run) {
    try {
        StylesRun::PreviewStep &preview = run->preview;
        SimPlaylistController *controller = g_controller;
        preview.drawsAtPart = g_drawCount;
        g_stylesPreviewClasses.store(0, std::memory_order_relaxed);
        preview.partPostNs = nowNs();
        if (preview.part < preview.choices.size()) {
            [controller probeStylePreviewChoice:(NSInteger)preview.choices[preview.part]];
        } else {
            preview.ending = true;
            [controller probeStylePreviewEnd:(NSInteger)preview.commit];
        }
        afterMs(kSettledPollMs, ^{
            stylesWaitForPreviewPart(run);
        });
    } catch (const std::exception &e) {
        g_recordConfigWrites.store(false, std::memory_order_relaxed);
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        stylesEnd(run, "error");
    }
}

// A preview step (Y14) writes nothing itself: the panel rendered first, for the step's own round trip, then a session
// pinned at a track in the middle of the view, as a right-click on it pins it, each choice in turn, then the end. What
// the component writes to the config from here to the step's line is recorded. It makes a block, so it takes the run by
// value.
void stylesStartPreviewStep(StylesRunPtr run, NSDictionary *step) {
    SimPlaylistController *controller = g_controller;
    StylesRun::PreviewStep &preview = run->preview;
    preview = StylesRun::PreviewStep();
    preview.active = true;
    for (id choice in (NSArray *)step[@"preview"]) preview.choices.push_back((long)[(NSNumber *)choice integerValue]);
    NSInteger commit = -1;
    if (integerField(step, @"commit", &commit)) preview.commit = (long)commit;
    preview.pinIndex = (long)probeTrackInView(controller);
    preview.firstRender = controller && !panelHidden(controller) ? renderPanelOffscreen(controller.view, kShotScale) : nil;
    const std::pair<PixelRect, PixelRect> scrollers = stylesScrollerRects(controller, kShotScale);
    if (scrollers.first.w > 0) preview.firstScrollers.push_back(scrollers.first);
    if (scrollers.second.w > 0) preview.firstScrollers.push_back(scrollers.second);
    run->atPost = stylesCountsNow();
    run->settingsAppliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
    run->drawsAtPost = g_drawCount;
    g_stylesClasses.store(0, std::memory_order_relaxed);
    g_stylesFirstDrawNs = 0;
    g_stylesPostNs = nowNs();
    preview.configWritesAtBegin = g_componentConfigWrites.load(std::memory_order_relaxed);
    clearConfigWriteKeys();
    g_recordConfigWrites.store(true, std::memory_order_relaxed);
    [controller probeStylePreviewBegin:(NSInteger)preview.pinIndex];
    stylesPreviewNext(run);
}

void stylesStartStep(StylesRunPtr run) {
    try {
        NSDictionary *step = run->steps[run->step];
        if (step[@"preview"]) {
            stylesStartPreviewStep(run, step);
            return;
        }
        id points = step[@"width"];
        if ([points isKindOfClass:[NSNumber class]]) {
            stylesStartWidthStep(run, (NSNumber *)points);
            return;
        }
        if (step[@"grid_open"]) {
            stylesStartOpenStep(run);
            return;
        }
        NSDictionary *settings = step[@"settings"];
        NSInteger askedStyle = 0;
        if (integerField(settings, @"display_style", &askedStyle)) run->askedStyle = (long)askedStyle;
        configOverlay().setOn(true);
        for (NSString *key in settings) {
            id value = settings[key];
            if ([value isKindOfClass:[NSNumber class]]) {
                configOverlay().writeInt(key.UTF8String, [(NSNumber *)value longLongValue]);
            } else if ([value isKindOfClass:[NSString class]]) {
                configOverlay().writeString(key.UTF8String, [(NSString *)value UTF8String]);
            } else {
                note("styles_error", "step=%zu bad_setting key=%s", run->step, key.UTF8String);
            }
        }
        run->atPost = stylesCountsNow();
        run->settingsAppliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
        run->drawsAtPost = g_drawCount;
        g_stylesClasses.store(0, std::memory_order_relaxed);
        g_stylesFirstDrawNs = 0;
        g_stylesPostNs = nowNs();
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        afterMs(kSettledPollMs, ^{
            stylesWaitForStep(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        stylesEnd(run, "error");
    }
}

// The open's line once it has settled or run out of time: what it cost, and where it left the view. Then the steps.
void stylesOpened(StylesRunPtr run, const char *settle) {
    const StylesCounts counts = stylesCountsNow() - run->atStart;
    NSInteger top = -1;
    double offset = 0;
    if (![g_controller probeAnchorIndex:&top offset:&offset]) top = -1;
    flush(nullptr);
    note("styles_open", "index=%lu settle=%s waited_ms=%llu rebuilds=%llu jobs=%llu query_called=%llu top_index=%ld top_offset=%.2f",
         (unsigned long)run->index, settle, (nowNs() - run->open->startNs) / NSEC_PER_MSEC, counts.rebuilds, counts.jobs,
         counts.queries, (long)top, offset);
    if (strcmp(settle, "ok") != 0) {
        stylesEnd(run, "open_timeout");
        return;
    }
    afterMs(kBetweenTrialsMs, ^{
        stylesStartStep(run);
    });
}

void stylesWaitForOpen(StylesRunPtr run) {
    try {
        const uint64_t now = nowNs();
        const TrialProgress progress = progressOf(*run->open, now);
        if (isSettled(progress)) {
            stylesOpened(run, "ok");
            return;
        }
        if (now - run->open->startNs >= kTrialTimeoutNs) {
            stylesOpened(run, "timeout");
            return;
        }
        if (progress.draws == 0 && now - run->open->startNs >= kFirstDrawWaitNs && !g_orderedFront) orderFrontFallback();
        afterMs(kSettledPollMs, ^{
            stylesWaitForOpen(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        stylesEnd(run, "error");
    }
}

// The width a width step may change the scroll view by, either way, in points.
constexpr double kStylesWidthMaxPt = 4000;

// A choice index of kDisplayStyleChoices, as a plan gives it: a whole number in range.
bool isStylesChoice(id value) {
    if (![value isKindOfClass:[NSNumber class]]) return false;
    NSNumber *number = (NSNumber *)value;
    return number.doubleValue == (double)number.longLongValue && number.longLongValue >= 0 &&
           number.longLongValue < (long long)simplaylist::kDisplayStyleChoiceCount;
}

// A preview step (Y14): "preview", a non-empty list of choices, and "commit", a choice, or none for a revert.
bool stylesPreviewStepValid(NSDictionary *step) {
    id listed = step[@"preview"];
    if (![listed isKindOfClass:[NSArray class]] || ((NSArray *)listed).count == 0) return false;
    for (id choice in (NSArray *)listed) {
        if (!isStylesChoice(choice)) return false;
    }
    id commit = step[@"commit"];
    return !commit || isStylesChoice(commit);
}

// The plan's steps, each a dictionary with a non-empty settings dictionary or, from Y10, a width (a whole number of points,
// not 0, at most kStylesWidthMaxPt either way) and no settings, or from Y11 a grid_open of 1 and neither; and its playlist,
// which mustn't be the active one: the plan's quiet trial is on another, so the switch here is what opens it.
void startStyles(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    NSMutableArray<NSDictionary *> *steps = [NSMutableArray array];
    id listed = spec[@"steps"];
    if ([listed isKindOfClass:[NSArray class]]) {
        for (id step in (NSArray *)listed) {
            if (![step isKindOfClass:[NSDictionary class]]) continue;
            id settings = ((NSDictionary *)step)[@"settings"];
            id width = ((NSDictionary *)step)[@"width"];
            id gridOpen = ((NSDictionary *)step)[@"grid_open"];
            id preview = ((NSDictionary *)step)[@"preview"];
            if (preview) {
                if (!settings && !width && !gridOpen && stylesPreviewStepValid((NSDictionary *)step)) [steps addObject:step];
                continue;
            }
            if (gridOpen) {
                NSNumber *which = [gridOpen isKindOfClass:[NSNumber class]] ? (NSNumber *)gridOpen : nil;
                if (!settings && !width && which && which.doubleValue == 1) [steps addObject:step];
                continue;
            }
            if (width) {
                NSNumber *points = [width isKindOfClass:[NSNumber class]] ? (NSNumber *)width : nil;
                if (!settings && points && points.doubleValue == (double)points.longLongValue && points.longLongValue != 0 &&
                    fabs(points.doubleValue) <= kStylesWidthMaxPt) {
                    [steps addObject:step];
                }
                continue;
            }
            if ([settings isKindOfClass:[NSDictionary class]] && ((NSDictionary *)settings).count > 0) [steps addObject:step];
        }
    }
    if (steps.count == 0 || steps.count != ((NSArray *)listed).count) {
        note("trial_error", "index=%lu reason=bad_steps", (unsigned long)index);
        next();
        return;
    }
    if (!g_controller) {
        note("trial_error", "index=%lu reason=no_panel", (unsigned long)index);
        next();
        return;
    }
    auto open = std::make_shared<TimedTrial>();
    open->index = index;
    open->spec = spec;
    open->target = resolvePlaylist(spec, &open->resolvedBy);
    if (open->target == SIZE_MAX) {
        note("trial_error", "index=%lu reason=playlist_not_found label=%s", (unsigned long)index, tokenField(spec, @"label").c_str());
        next();
        return;
    }
    if (open->target == playlist_manager::get()->get_active_playlist()) {
        note("trial_error", "index=%lu reason=already_active label=%s", (unsigned long)index, tokenField(spec, @"label").c_str());
        next();
        return;
    }
    readSavedAnchor(open->target, &open->anchorIndex, &open->anchorOffset);

    auto run = std::make_shared<StylesRun>();
    run->index = index;
    run->spec = spec;
    run->steps = steps;
    run->open = open;
    run->next = next;

    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    open->startNs = nowNs();
    writeTrialBegin(*open, open->startNs, load);
    // From here to the trial's end: the open's counts too, for its one job on a first visit.
    g_stylesCounting.store(true, std::memory_order_relaxed);
    run->atStart = stylesCountsNow();
    open->rebuildsAtStart = g_rebuildsBegun.load(std::memory_order_relaxed);
    open->completionsAtStart = g_completions.load(std::memory_order_relaxed);
    open->drawsAtStart = g_drawCount;
    open->startNs = nowNs();
    SPL_MARK(switch_req);
    playlist_manager::get()->set_active_playlist(open->target);
    SPL_MARK(switch_ret);
    afterMs(kFirstSettledPollMs, ^{
        stylesWaitForOpen(run);
    });
}

void runStylesTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            startStyles(index, spec, next);
        } catch (const std::exception &e) {
            g_stylesCounting.store(false, std::memory_order_relaxed);
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- The panels trial's menu_preview (Y14): the live style preview in a real menu. ---
//
// docs/OPEN_PATH_PROBE.md, "Panels", menu_preview. After the panels trial's four steps, on the panel the resize step drove:
// the track menu popped on the right-click path (-probePopTrackMenuAt:, the view's delegate method with that track at the
// middle of its row), which blocks while the menu tracks, as the real one does. It's popped from a run loop timer, not a
// main-queue block, so the main queue is served while it tracks, as it is under a real right-click. Timers in the common
// modes, which fire while a menu tracks: kMenuHighlightS in, the Display Style menu's delegate is told an option is
// highlighted, as AppKit tells it (-probeStyleMenuHighlight:, which first opens it through its delegate if AppKit hasn't:
// the pointer never reached the submenu); kMenuTrackingS later the panel's draws since the highlight are counted, the
// panel and the others are rendered offscreen, and the menu's tracking is cancelled, as a click outside it would. After
// the return, the panel settles (the session over, its covers answered, a quiet second), then is rendered again. What
// the menu, its host and the preview did, in order, is the style_menu and style_preview marks of that time.
//
// What it should show (p6-design Y14): a draw of the panel while the menu tracked (the preview repaints under the menu,
// C2), the preview in the render while it tracked, the panel as it was after, the other panels as they were throughout,
// nothing written to the config, and no session left.

constexpr double kMenuHighlightS = 0.3;
constexpr double kMenuTrackingS = 0.7;   // the 80 ms delay, the apply and its draw, and some art
constexpr double kMenuSafetyS = 8.0;     // a cancel of its own, should the trial's not end the tracking
constexpr long kMenuPreviewChoice = 7;   // Grid, medium tiles (kDisplayStyleChoices)
constexpr uint64_t kMenuSettleCapNs = 30 * NSEC_PER_SEC;
constexpr uint64_t kMenuQuietNs = NSEC_PER_SEC;

struct MenuPreviewRun {
    NSUInteger target = 0;
    __weak SimPlaylistController *controller = nil;
    NSInteger track = -1;
    NSBitmapImageRep *first = nil;
    std::vector<PixelRect> firstScrollers;
    std::vector<std::pair<NSUInteger, NSBitmapImageRep *>> othersFirst;  // each other visible panel, by its place
    uint64_t popNs = 0;
    bool highlightFired = false;
    uint64_t highlightNs = 0;
    NSInteger highlightResult = 0;
    uint64_t drawsAtHighlight = 0;
    bool cancelFired = false;
    bool cancelled = false;
    uint64_t cancelNs = 0;
    uint64_t drawsTracking = 0;
    RenderDiff trackingDiff;
    bool activeDuring = false;
    uint64_t othersDiffDuring = 0;
    bool othersComparedDuring = true;
    bool safety = false;
    bool returned = false;
    uint64_t returnNs = 0;
    uint64_t configWritesAtBegin = 0;
    NSTimer *highlightTimer = nil;
    NSTimer *cancelTimer = nil;
    NSTimer *safetyTimer = nil;
};
using MenuPreviewRunPtr = std::shared_ptr<MenuPreviewRun>;

// Two renders' pixels apart outside the rects left out, or nothing compared (sameSize false) for renders that can't be.
RenderDiff menuRenderDiff(NSBitmapImageRep *a, NSBitmapImageRep *b, const std::vector<PixelRect> &leftOut) {
    if (!a || !b || a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh || a.bitsPerPixel != 32 ||
        b.bitsPerPixel != 32 || a.isPlanar || b.isPlanar) {
        return RenderDiff();
    }
    return diffRendersOutside(a.bitmapData, (size_t)a.bytesPerRow, b.bitmapData, (size_t)b.bytesPerRow, (int)a.pixelsWide,
                              (int)a.pixelsHigh, leftOut);
}

std::vector<PixelRect> menuScrollers(SimPlaylistController *controller) {
    const std::pair<PixelRect, PixelRect> rects = stylesScrollerRects(controller, kShotScale);
    std::vector<PixelRect> out;
    if (rects.first.w > 0) out.push_back(rects.first);
    if (rects.second.w > 0) out.push_back(rects.second);
    return out;
}

// The other panels now against their first renders: the most pixels apart in any, outside their scrollers. compared false
// if one couldn't be compared.
uint64_t menuOthersDiff(const MenuPreviewRun &menu, bool *compared) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    uint64_t most = 0;
    for (const auto &[place, before] : menu.othersFirst) {
        if (place >= panels.count) {
            *compared = false;
            continue;
        }
        SimPlaylistController *other = panels[place];
        std::vector<PixelRect> leftOut = menuScrollers(other);
        NSBitmapImageRep *now = panelHidden(other) ? nil : renderPanelOffscreen(other.view, kShotScale);
        const RenderDiff diff = menuRenderDiff(before, now, leftOut);
        if (!diff.sameSize) *compared = false;
        most = std::max(most, diff.outside);
    }
    return most;
}

std::string msSince(uint64_t from, uint64_t to) {
    return from != 0 && to >= from ? formatted("%.1f", (double)(to - from) / 1e6) : std::string("-");
}

void menuPreviewEnd(PanelsRunPtr run, MenuPreviewRunPtr menu, const char *settle) {
    SimPlaylistController *controller = menu->controller;
    const std::vector<PixelRect> leftOut = [&] {
        std::vector<PixelRect> rects = menu->firstScrollers;
        for (const PixelRect &rect : menuScrollers(controller)) rects.push_back(rect);
        return rects;
    }();
    NSBitmapImageRep *final = controller && !panelHidden(controller) ? renderPanelOffscreen(controller.view, kShotScale) : nil;
    if (final && final.CGImage) writeImagePng(final.CGImage, "menu_preview-final.png", "menu_preview_png");
    const RenderDiff finalDiff = menuRenderDiff(menu->first, final, leftOut);
    bool othersCompared = true;
    const uint64_t othersAfter = menu->othersFirst.empty() ? 0 : menuOthersDiff(*menu, &othersCompared);
    othersCompared = othersCompared && menu->othersComparedDuring;
    const uint64_t othersMost = std::max(othersAfter, menu->othersDiffDuring);
    g_recordStyleMenu = false;
    g_recordConfigWrites.store(false, std::memory_order_relaxed);
    const bool tracking = menu->highlightFired && menu->cancelFired && menu->cancelled && !menu->safety &&
                          menu->returnNs >= menu->cancelNs;
    std::string others = "-";
    if (!menu->othersFirst.empty()) others = othersCompared && othersMost == 0 ? "1" : "0";
    note("menu_preview",
         "status=ok i=%lu track=%ld choice=%ld tracking=%d highlight=%ld highlight_ms=%s cancel_ms=%s returned_ms=%s safety=%d draws_tracking=%llu preview_shown=%d preview_diff_px=%s active_during=%d settle=%s final_equal=%d final_diff_px=%s others=%zu others_unchanged=%s others_diff_px=%s config_writes=%llu keys_written=%s active_after=%d order=%s",
         (unsigned long)menu->target, (long)menu->track, kMenuPreviewChoice, tracking ? 1 : 0, (long)menu->highlightResult,
         msSince(menu->popNs, menu->highlightNs).c_str(), msSince(menu->popNs, menu->cancelNs).c_str(),
         msSince(menu->popNs, menu->returnNs).c_str(), menu->safety ? 1 : 0, (unsigned long long)menu->drawsTracking,
         menu->trackingDiff.sameSize && menu->trackingDiff.outside > 0 ? 1 : 0,
         menu->trackingDiff.sameSize ? formatted("%llu", (unsigned long long)menu->trackingDiff.outside).c_str() : "-",
         menu->activeDuring ? 1 : 0, settle, finalDiff.sameSize && rendersMatchOutside(finalDiff) ? 1 : 0,
         finalDiff.sameSize ? formatted("%llu", (unsigned long long)finalDiff.outside).c_str() : "-",
         menu->othersFirst.size(), others.c_str(),
         menu->othersFirst.empty() ? "-" : othersCompared ? formatted("%llu", (unsigned long long)othersMost).c_str() : "-",
         (unsigned long long)(g_componentConfigWrites.load(std::memory_order_relaxed) - menu->configWritesAtBegin),
         configWriteKeysText().c_str(), controller && [controller probeStylePreviewActive] ? 1 : 0,
         g_styleMenuOrder.empty() ? "-" : g_styleMenuOrder.c_str());
    flush(nullptr);
    panelsFinish(run);
}

// After the return: the session over, the panel's covers in view answered and drawn, then a quiet second.
void menuPreviewWait(PanelsRunPtr run, MenuPreviewRunPtr menu, uint64_t startNs) {
    try {
        SimPlaylistController *controller = menu->controller;
        const uint64_t now = nowNs();
        const bool ready = controller && ![controller probeStylePreviewActive] && panelArtOf(controller).unanswered == 0 &&
                           ![controller probeArtRedrawScheduled] && !g_artRedrawAwaitingDraw;
        if (ready && now - std::max(g_lastDrawNs, menu->returnNs) >= kMenuQuietNs) {
            menuPreviewEnd(run, menu, "ok");
            return;
        }
        if (now - startNs >= kMenuSettleCapNs) {
            menuPreviewEnd(run, menu, "timeout");
            return;
        }
        afterMs(kPanelsPollMs, ^{
            menuPreviewWait(run, menu, startNs);
        });
    } catch (const std::exception &e) {
        g_recordStyleMenu = false;
        g_recordConfigWrites.store(false, std::memory_order_relaxed);
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        panelsFinish(run);
    }
}

NSTimer *menuTimer(double seconds, void (^block)(void)) {
    NSTimer *timer = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *) {
        block();
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    return timer;
}

// Popped from a timer's callout, not a main-queue block: while the menu tracks, the run loop serves the main queue then.
void menuPreviewPop(PanelsRunPtr run, MenuPreviewRunPtr menu) {
    SimPlaylistController *controller = menu->controller;
    if (!controller) {
        note("menu_preview", "status=no_panel");
        panelsFinish(run);
        return;
    }
    SimPlaylistView *view = controller.playlistView;
    menu->highlightTimer = menuTimer(kMenuHighlightS, ^{
        if (menu->returned) return;
        menu->highlightFired = true;
        menu->highlightNs = nowNs();
        menu->drawsAtHighlight = panelDraws(view);
        menu->highlightResult = [controller probeStyleMenuHighlight:kMenuPreviewChoice];
    });
    menu->cancelTimer = menuTimer(kMenuHighlightS + kMenuTrackingS, ^{
        if (menu->returned) return;
        menu->cancelFired = true;
        menu->cancelNs = nowNs();
        menu->drawsTracking = panelDraws(view) - menu->drawsAtHighlight;
        menu->activeDuring = [controller probeStylePreviewActive];
        NSBitmapImageRep *tracking = panelHidden(controller) ? nil : renderPanelOffscreen(controller.view, kShotScale);
        std::vector<PixelRect> leftOut = menu->firstScrollers;
        for (const PixelRect &rect : menuScrollers(controller)) leftOut.push_back(rect);
        menu->trackingDiff = menuRenderDiff(menu->first, tracking, leftOut);
        if (tracking && tracking.CGImage) writeImagePng(tracking.CGImage, "menu_preview-tracking.png", "menu_preview_png");
        bool compared = true;
        menu->othersDiffDuring = menu->othersFirst.empty() ? 0 : menuOthersDiff(*menu, &compared);
        menu->othersComparedDuring = compared;
        menu->cancelled = [controller probeStyleMenuCancelTracking];
    });
    menu->safetyTimer = menuTimer(kMenuSafetyS, ^{
        if (menu->returned) return;
        menu->safety = true;
        [controller probeStyleMenuCancelTracking];
    });
    menu->popNs = nowNs();
    [controller probePopTrackMenuAt:menu->track];
    menu->returned = true;
    menu->returnNs = nowNs();
    [menu->highlightTimer invalidate];
    [menu->cancelTimer invalidate];
    [menu->safetyTimer invalidate];
    const uint64_t startNs = nowNs();
    afterMs(kPanelsPollMs, ^{
        menuPreviewWait(run, menu, startNs);
    });
}

void panelsMenuPreview(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        if (panels.count == 0) {
            note("menu_preview", "status=no_panel");
            panelsFinish(run);
            return;
        }
        auto menu = std::make_shared<MenuPreviewRun>();
        menu->target = panelsResizeTarget(panels);
        SimPlaylistController *controller = panels[menu->target];
        menu->controller = controller;
        if (panelHidden(controller)) {
            note("menu_preview", "status=no_panel i=%lu", (unsigned long)menu->target);
            panelsFinish(run);
            return;
        }
        menu->track = probeTrackInView(controller);
        if (menu->track < 0) {
            note("menu_preview", "status=no_track i=%lu", (unsigned long)menu->target);
            panelsFinish(run);
            return;
        }
        menu->first = renderPanelOffscreen(controller.view, kShotScale);
        menu->firstScrollers = menuScrollers(controller);
        if (menu->first && menu->first.CGImage) writeImagePng(menu->first.CGImage, "menu_preview-first.png", "menu_preview_png");
        for (NSUInteger i = 0; i < panels.count; i++) {
            if (i == menu->target || panelHidden(panels[i])) continue;
            menu->othersFirst.emplace_back(i, renderPanelOffscreen(panels[i].view, kShotScale));
        }
        menu->configWritesAtBegin = g_componentConfigWrites.load(std::memory_order_relaxed);
        clearConfigWriteKeys();
        g_recordConfigWrites.store(true, std::memory_order_relaxed);
        g_styleMenuOrder.clear();
        g_recordStyleMenu = true;
        menuTimer(0, ^{
            menuPreviewPop(run, menu);
        });
    } catch (const std::exception &e) {
        g_recordStyleMenu = false;
        g_recordConfigWrites.store(false, std::memory_order_relaxed);
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        panelsFinish(run);
    }
}

// --- Trial kind "router" (W12): the play router's lock, fork, Show, undo and queue verbs, with no playback. ---
//
// docs/OPEN_PATH_PROBE.md, "Router". measure_open_path.sh --router: one launch on a fresh run copy whose plan pins
// jl.browsing.enabled to 1 (pin_settings, D230). The config overlay stays off but for the Finder step. Only playlists the
// trial makes are written: Browser and Now Playing, which ensure makes, and the Finder step's target, which the Finder-open
// policy makes; the cleanup removes all three. Nothing starts playback: the router's start hook is a recorder in every
// probe build ("# router_start", D230), SdkPlaylistHost's default action and play/pause are recorders in an armed one, and
// the fork is reached through the installed lock's execute_default_action, which the trial calls through the Instance's
// pointer, never through the core's playlist_execute_default_action (K2). So the core's own routing of the default action
// through a lock, and what it does with the queue then, aren't asked here (p7-design 11 items 2 and 3: hands-on).
//
// Each step writes "# router_step index= step=<name> ok=0|1 why=<reason, - for none>" and its fields: counts, hashes
// compared as 0 or 1, the recorder's last call as <role>:<item>; never a name, a GUID or a path.
//   start         the router's start hop has run: browsing_on=1 and an event with on=1 (K4); both fixtures found
//   census        no playlist carries the role property (tagged), nor the origin (origins), nor our lock (ours)
//   ensure        ensure(Browser) and ensure(NowPlaying), UserAsked: 2 playlists more, at the end, named as the router
//                 names them, tags read back, owner keys written; then, a hop later, our lock on the Browser (mask 0x40,
//                 a name with "router 1"), and none on Now Playing; and the K11 marks fired for those writes, at least
//                 one router_lock install and one router_prop (installs=, prop_writes=), so the mode-0 census that
//                 holds both to none is known to see them (BC-F)
//   show1         show(the 10k fixture's tracks): the Browser holds them (count, order), its origin has a generation and
//                 the label, holds its list, and the Browser has an undo point (K18)
//   fork1         3 tracks queued by handle, then the lock's execute_default_action(37): it says it forks; a hop later the
//                 recorder has (nowplaying, 37), and Now Playing holds the Browser's list (count, order) with an origin via
//                 the Browser at show1's generation that holds it; the Browser and the fixture as they were; undo on Now
//                 Playing; nothing playing and no guard stop. The queue's count after is reported, not checked
//   start_only    the same call again: the recorder again at 37 and Now Playing as it was; then one playlist_undo_restore on
//                 Now Playing empties it (so the repeat made no undo point) and playlist_redo_restore puts the list back
//   fork2         show(the 50k fixture's tracks), a new generation, and the lock's call at 7: Now Playing holds the 50k list
//                 at that generation; then its undo gives show1's 10k list and redo the 50k one (master phase A's undo)
//   browser_undo  K18: the Browser made active, a panel showing it first responder, Cmd+Z through its
//                 performKeyEquivalent: gives the first Show's list back, and the band reads plain "Browser" (the origin
//                 no longer holds the list) or the first Show's label (an origin that holds it and names the first),
//                 never the second's (band=plain|first|second|other; label_second says whether the origin still names
//                 the second, reported, not gated, BC-F); Cmd+Shift+Z gives the second list back, which its origin holds
//   key_show      W16: "# menu_keys" first, the main menu's items bound to Option+Return (K14), none expected. Then the
//                 10k fixture made active, a panel showing it first responder, its rows 2-4 selected (a click and a
//                 shift-click) and Option+Return through its keyDown:: SimPlaylist's own Show (shows=1) puts those 3
//                 tracks in the Browser at a new generation, its origin of kind playlist labelled with the fixture's name
//                 (compared, not printed) and holding them; one undo point (K18): undo gives back the list before, redo
//                 the 3; the fixture still active and the Browser not (K12), the fixture's list as it was, nothing
//                 recorded or playing
//   finder        finder_open_behavior 1, then 2 with the target named, through the overlay: (a) Now Playing active, a new
//                 Show and a fork into it; (b) the Browser active and a Show. acts_* is how often the Finder-open policy
//                 changed a list (finder_exit acted or cleared), skips_* how often a role playlist's clear was kept from
//                 its detector (finder_role_skip). From W13 (D217) it passes with no act and a skip in each part; before
//                 W13 (W12's archive, the negative control) the policy acts in each and nothing skips
//   queue         the queue flushed, addToQueue(3 tracks): 3 entries, all by handle; playNext(1 track): 4, the new one
//                 first and the 3 after it in their order. Then flushed
//   mode_off      the pin to 0 and browsingChanged: an event with on=0, browsing_on=0, our lock off the Browser, the
//                 playlist count as it was, both tags still there, and the Browser no role (roleOf in mode 0). Before the
//                 pin, every panel gets an echo row as a stand-in for one drawn in mode 1 (playback is blocked, K2); after
//                 the event none may keep it (BC-F): the Active panel shows the Browser here, the Finder step left it active
//   cleanup       the playlist active at the start active again, Browser, Now Playing and the Finder target removed, the
//                 queue flushed: the playlist count as at the start
// Then "# trial_end kind=router" with how many steps passed and the guard's stops. The router_fork span (OpenPathTimers.h)
// times each fork on main; router_lock and router_prop mark the lock and every property write (K11).
//
// W15 adds a second launch, on its own fresh copy with Scripts/layouts/role-pair.txt (a role:browser panel beside a
// role:nowplaying one) and the plan's "panels": 1 (trial_begin's panels=1). Its keys go to the panels as AppKit sends them:
// Return, Space and Q through the view's keyDown:, which is where the view takes them (its performKeyEquivalent: takes
// only Cmd+Z and Cmd+F), Cmd+Z and Cmd+Shift+Z through performKeyEquivalent:, the view first responder. SimPlaylist's own
// Play is the router's fork made directly (D213), so it is read as the key returns; the recorder is the start (K2):
//   start         as above
//   panels        the role panels made Browser and Now Playing at their open (D211's PanelOpen, one hop after the
//                 router's start event, K17), each shown by its panel: the two last playlists, the only tagged ones, our
//                 lock on the Browser (mask 0x40, router 1), none on Now Playing. The playlist count before them is
//                 the cleanup's base
//   show1         as above
//   key_return    the queue flushed, the Browser panel's row 3 clicked, Return: the recorder at (nowplaying, 3) as the key
//                 returns, through SimPlaylist's own Play (direct=1) and not the lock (lock_reached=0); Now Playing holds
//                 the Browser's list via the Browser at show1's generation, with an undo point; the Browser as it was
//   key_space     playback stopped, the view's focus still on row 3, Space: the same Play again, which only starts (Now
//                 Playing as it was). A toggle would be a play_pause line, which the verdict holds to none
//   key_return2   show(the 50k fixture's tracks), a new generation, then row 7 and Return: Now Playing holds the 50k list
//   np_undo       Cmd+Z through the Now Playing panel: the first Show's list back; Cmd+Shift+Z: the second's
//   browser_undo  as above, through the role:browser panel, the Browser never made active
//   key_queue     the queue flushed; rows 0-4 of the Browser panel clicked and Q: 5 entries, each by handle and holding
//                 the Browser's tracks 0-4 in order, and the queue column's map there names rows 0-4 as 1-5 (a queue_map
//                 mark); then rows 0-1 of the Now Playing panel and Q: 2 more, by handle. Then flushed
//   cleanup       as above (no Finder target)

constexpr int64_t kRouterPollMs = 50;
constexpr uint64_t kRouterHopWaitNs = 3 * NSEC_PER_SEC;
constexpr uint64_t kRouterPanelWaitNs = 20 * NSEC_PER_SEC;
constexpr int64_t kRouterFinderWaitMs = 500;  // the Finder-open policy's override is one hop after its detect
constexpr size_t kRouterForkItem = 37;
constexpr size_t kRouterForkItem2 = 7;
constexpr size_t kRouterQueued = 3;
constexpr NSInteger kRouterKeyItem = 3;    // W15: the Browser panel's row Return and Space play, near the top
constexpr NSInteger kRouterKeyItem2 = 7;   // and the second Return's
constexpr NSInteger kRouterQueueLast = 4;  // Q in the Browser panel takes its rows 0-4
constexpr NSInteger kRouterNpQueueLast = 1;  // and in the Now Playing panel its rows 0-1
constexpr NSInteger kRouterShowFirst = 2;    // W16: key_show selects the fixture panel's rows 2-4, near the top
constexpr NSInteger kRouterShowLast = 4;
const char *const kRouterFinderTarget = "spl router finder";
const char *const kRouterLabel1 = "probe show 1";
const char *const kRouterLabel2 = "probe show 2";

struct RouterRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    size_t step = 0;
    unsigned passed = 0;
    uint64_t startNs = 0;
    GUID f10k = {};
    GUID f50k = {};
    GUID browser = {};
    GUID nowPlaying = {};
    bool haveBrowser = false;
    bool haveNowPlaying = false;
    GUID activeAtStart = {};
    bool hadActive = false;
    size_t playlistsAtStart = 0;
    uint64_t g1 = 0;
    uint64_t g2 = 0;
    bool overlaySet = false;
    NSResponder *responderBefore = nil;
    NSWindow *responderWindow = nil;
    bool panels = false;          // W15: the second launch, with role-pair.txt's panels
    NSInteger eventNumber = 0;    // its clicks'
};
using RouterRunPtr = std::shared_ptr<RouterRun>;

void routerRunStep(RouterRunPtr run);

// A list as the trial compares lists: its count, the probe's own order hash over its locations, and the router's
// (jl_router's trackKey and orderHashAdd), which is what an origin records.
struct RouterList {
    bool found = false;
    size_t count = 0;
    uint64_t order = 0;
    uint64_t routerOrder = jl_router::kOrderHashEmpty;
};

// A list of tracks as RouterList has it: a playlist's (routerList), or W16's key_show's slice of a fixture.
RouterList routerListOf(const metadb_handle_list &items) {
    RouterList list;
    std::vector<uint64_t> locations;
    locations.reserve(items.get_count());
    for (size_t i = 0; i < items.get_count(); i++) {
        const playable_location &location = items[i]->get_location();
        locations.push_back(locationHash(location.get_path(), location.get_subsong()));
        list.routerOrder = jl_router::orderHashAdd(list.routerOrder,
                                                   jl_router::trackKey(location.get_path() ?: "", location.get_subsong()));
    }
    list.found = true;
    list.count = items.get_count();
    list.order = orderHash(locations);
    return list;
}

// The playlist's at this number; not found for SIZE_MAX.
RouterList routerList(size_t playlist) {
    if (playlist == SIZE_MAX) return RouterList();
    metadb_handle_list items;
    playlist_manager::get()->playlist_get_all_items(playlist, items);
    return routerListOf(items);
}

bool sameList(const RouterList &a, const RouterList &b) {
    return a.found && b.found && a.count == b.count && a.order == b.order;
}

// The properties as they are, whatever the mode: the router's own reads go by the mode, these don't.
std::optional<std::string> routerProperty(size_t playlist, const GUID &property) {
    if (playlist == SIZE_MAX) return std::nullopt;
    pfc::array_t<uint8_t> bytes;
    if (!playlist_manager_v2::get()->playlist_get_property(playlist, property, bytes)) return std::nullopt;
    return std::string(reinterpret_cast<const char *>(bytes.get_ptr()), bytes.get_size());
}

jl_router::Role routerTag(size_t playlist) {
    const std::optional<std::string> tag = routerProperty(playlist, jl_router::kRoleProperty);
    if (!tag) return jl_router::Role::None;
    return jl_router::parseRoleTag(reinterpret_cast<const uint8_t *>(tag->data()), tag->size());
}

std::optional<jl_router::Origin> routerOrigin(size_t playlist) {
    const std::optional<std::string> bytes = routerProperty(playlist, jl_router::kOriginProperty);
    if (!bytes) return std::nullopt;
    return jl_router::decodeOrigin(reinterpret_cast<const uint8_t *>(bytes->data()), bytes->size());
}

bool routerHolds(const std::optional<jl_router::Origin> &origin, const RouterList &list) {
    return origin && list.found && jl_router::holdsList(*origin, list.count, list.routerOrder);
}

size_t routerBrowser(const RouterRun &run) {
    return run.haveBrowser ? playlistByGuid(run.browser) : SIZE_MAX;
}

size_t routerNowPlaying(const RouterRun &run) {
    return run.haveNowPlaying ? playlistByGuid(run.nowPlaying) : SIZE_MAX;
}

// The recorder's last call, as <role>:<item>, by the trial's own record of which playlist is which.
std::string routerStartText(const RouterRun &run, const simplaylist::RouterProbeCounts &counts) {
    if (counts.starts == 0) return "none";
    const size_t at = counts.lastStartPlaylist;
    const char *role = at == routerNowPlaying(run) ? "nowplaying" : at == routerBrowser(run) ? "browser" : "other";
    return formatted("%s:%zu", role, counts.lastStartItem);
}

bool routerPlaying() {
    return playback_control::get()->is_playing();
}

bool routerLockOn(size_t playlist, uint32_t *mask, bool *named) {
    *mask = 0;
    *named = false;
    if (playlist == SIZE_MAX) return false;
    auto manager = playlist_manager::get();
    if (!manager->playlist_lock_is_present(playlist)) return false;
    *mask = (uint32_t)manager->playlist_lock_get_filter_mask(playlist);
    pfc::string8 name;
    *named = manager->playlist_lock_query_name(playlist, name) && strstr(name.c_str(), "(router 1)") != nullptr;
    return true;
}

metadb_handle_list routerFixtureItems(const GUID &fixture) {
    metadb_handle_list items;
    const size_t at = playlistByGuid(fixture);
    if (at != SIZE_MAX) playlist_manager::get()->playlist_get_all_items(at, items);
    return items;
}

metadb_handle_list routerFirst(const metadb_handle_list &items, size_t from, size_t count) {
    metadb_handle_list out;
    for (size_t i = from; i < items.get_count() && i < from + count; i++) out.add_item(items[i]);
    return out;
}

jl_router::Origin routerShowOrigin(const char *label) {
    jl_router::Origin origin;
    origin.source = "probe";
    origin.kind = "playlist";
    origin.label = label;
    return origin;
}

// By value: the block below keeps run alive, which a reference wouldn't.
void routerDone(RouterRunPtr run, const char *step, bool ok, const char *why, const std::string &fields) {
    if (ok) run->passed++;
    note("router_step", "index=%lu step=%s ok=%d why=%s playing=%d guard_stops=%u %s", (unsigned long)run->index, step,
         ok ? 1 : 0, (why && why[0]) ? why : "-", routerPlaying() ? 1 : 0, g_guardStops, fields.c_str());
    run->step++;
    dispatch_async(dispatch_get_main_queue(), ^{
        routerRunStep(run);
    });
}

// Looks every kRouterPollMs until done says so or kRouterHopWaitNs has gone, then then(whether it did).
void routerWait(RouterRunPtr run, uint64_t sinceNs, uint64_t waitNs, bool (^done)(), void (^then)(bool)) {
    if (done()) {
        then(true);
        return;
    }
    if (nowNs() - sinceNs >= waitNs) {
        then(false);
        return;
    }
    afterMs(kRouterPollMs, ^{
        routerWait(run, sinceNs, waitNs, done, then);
    });
}

// The lock's execute_default_action at item through the Instance's pointer (K2), then the fork's hop waited for. took:
// what the lock answered; came: whether the hop ran.
void routerLockCall(RouterRunPtr run, size_t item, void (^then)(bool took, bool came)) {
    service_ptr_t<playlist_lock> lock = simplaylist::routerProbeInstance().installedLock();
    if (!lock.is_valid()) {
        then(false, false);
        return;
    }
    const unsigned forksBefore = simplaylist::routerProbeCounts().forks;
    const bool took = lock->execute_default_action(item);
    if (!took) {
        then(false, false);
        return;
    }
    routerWait(run, nowNs(), kRouterHopWaitNs, ^bool {
        return simplaylist::routerProbeCounts().forks > forksBefore;
    }, ^(bool came) {
        then(true, came);
    });
}

void routerStepStart(RouterRunPtr run) {
    const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
    const bool fixtures = playlistByGuid(run->f10k) != SIZE_MAX && playlistByGuid(run->f50k) != SIZE_MAX;
    const bool ok = simplaylist::browsingOn() && counts.events >= 1 && counts.lastEventOn && fixtures;
    routerDone(run, "start", ok, fixtures ? (ok ? "" : "not_started") : "no_fixtures",
               formatted("browsing_on=%d events=%u last_on=%d fixtures=%d playlists=%zu", simplaylist::browsingOn() ? 1 : 0,
                         counts.events, counts.lastEventOn ? 1 : 0, fixtures ? 1 : 0, run->playlistsAtStart));
}

void routerStepCensus(RouterRunPtr run) {
    auto manager = playlist_manager::get();
    size_t tagged = 0, origins = 0, ours = 0;
    for (size_t i = 0; i < manager->get_playlist_count(); i++) {
        if (routerProperty(i, jl_router::kRoleProperty)) tagged++;
        if (routerProperty(i, jl_router::kOriginProperty)) origins++;
        uint32_t mask = 0;
        bool named = false;
        if (routerLockOn(i, &mask, &named) && named) ours++;
    }
    routerDone(run, "census", tagged == 0 && origins == 0 && ours == 0, tagged ? "tagged" : "",
               formatted("tagged=%zu origins=%zu ours=%zu", tagged, origins, ours));
}

void routerStepEnsure(RouterRunPtr run) {
    auto manager = playlist_manager::get();
    const size_t before = manager->get_playlist_count();
    auto &router = simplaylist::routerProbeInstance().router();
    const std::optional<size_t> browser = router.ensure(jl_router::Role::Browser, jl_router::CreateWhy::UserAsked);
    const std::optional<size_t> nowPlaying = router.ensure(jl_router::Role::NowPlaying, jl_router::CreateWhy::UserAsked);
    playlist_manager_v5::ptr manager5 = playlist_manager_v5::get();
    if (browser) {
        run->browser = manager5->playlist_get_guid(*browser);
        run->haveBrowser = true;
    }
    if (nowPlaying) {
        run->nowPlaying = manager5->playlist_get_guid(*nowPlaying);
        run->haveNowPlaying = true;
    }
    const size_t after = manager->get_playlist_count();
    const bool atEnd = browser && nowPlaying && *browser == before && *nowPlaying == before + 1 && after == before + 2;
    pfc::string8 browserName, nowPlayingName;
    const bool names = browser && nowPlaying && manager->playlist_get_name(*browser, browserName) &&
                       manager->playlist_get_name(*nowPlaying, nowPlayingName) && strcmp(browserName.c_str(), "Browser") == 0 &&
                       strcmp(nowPlayingName.c_str(), "Now Playing") == 0;
    const bool browserTag = browser && routerTag(*browser) == jl_router::Role::Browser;
    const bool nowPlayingTag = nowPlaying && routerTag(*nowPlaying) == jl_router::Role::NowPlaying;
    const std::optional<GUID> ownerBrowser = simplaylist_config::getSharedConfigGuid(jl_router::kOwnerBrowserKey);
    const std::optional<GUID> ownerNowPlaying = simplaylist_config::getSharedConfigGuid(jl_router::kOwnerNowPlayingKey);
    const bool ownersOk = browser && nowPlaying && ownerBrowser && *ownerBrowser == run->browser && ownerNowPlaying &&
                          *ownerNowPlaying == run->nowPlaying;
    const long added = (long)after - (long)before;
    // The lock comes from the router's own refresh, a hop after the playlists' creation.
    afterMs(4 * kRouterPollMs, ^{
        uint32_t mask = 0, npMask = 0;
        bool named = false, npNamed = false;
        const bool lock = routerLockOn(routerBrowser(*run), &mask, &named);
        const bool npLock = routerLockOn(routerNowPlaying(*run), &npMask, &npNamed);
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        // K11's marks for the writes just made (BC-F): the census holds both to none in mode 0, so they have to fire here.
        const bool marks = counts.lockInstalls >= 1 && counts.propertyWrites >= 1;
        const bool ok = added == 2 && atEnd && names && browserTag && nowPlayingTag && ownersOk && lock && mask == 0x40 &&
                        named && !npLock && marks;
        routerDone(run, "ensure", ok, !browser || !nowPlaying ? "not_made" : !lock ? "no_lock" : !marks ? "no_marks" : "",
                   formatted("added=%ld at_end=%d names=%d browser_tag=%d np_tag=%d owners=%d lock=%d mask=0x%x lock_name=%d "
                             "np_lock=%d installs=%u prop_writes=%u",
                             added, atEnd ? 1 : 0, names ? 1 : 0, browserTag ? 1 : 0, nowPlayingTag ? 1 : 0, ownersOk ? 1 : 0,
                             lock ? 1 : 0, mask, named ? 1 : 0, npLock ? 1 : 0, counts.lockInstalls, counts.propertyWrites));
    });
}

void routerStepShow1(RouterRunPtr run) {
    const metadb_handle_list items = routerFixtureItems(run->f10k);
    const jl_router::Result result =
        simplaylist::routerProbeInstance().router().show(items, routerShowOrigin(kRouterLabel1));
    const size_t browser = routerBrowser(*run);
    const RouterList list = routerList(browser);
    const RouterList fixture = routerList(playlistByGuid(run->f10k));
    const std::optional<jl_router::Origin> origin = routerOrigin(browser);
    run->g1 = origin ? origin->gen : 0;
    const bool undo = browser != SIZE_MAX && playlist_manager::get()->playlist_is_undo_available(browser);
    const bool label = origin && origin->label == kRouterLabel1;
    const bool ok = result == jl_router::Result::Done && sameList(list, fixture) && run->g1 != 0 && routerHolds(origin, list) &&
                    undo && label;
    routerDone(run, "show1", ok, "",
               formatted("result=%d count=%zu same_as_fixture=%d gen=%d holds=%d undo=%d label=%d", (int)result, list.count,
                         sameList(list, fixture) ? 1 : 0, run->g1 != 0 ? 1 : 0, routerHolds(origin, list) ? 1 : 0, undo ? 1 : 0,
                         label ? 1 : 0));
}

void routerStepFork1(RouterRunPtr run) {
    auto manager = playlist_manager::get();
    const size_t queueBefore = manager->queue_get_count();
    const metadb_handle_list fixture = routerFixtureItems(run->f10k);
    for (size_t i = 0; i < kRouterQueued && i < fixture.get_count(); i++) manager->queue_add_item(fixture[i]);
    const RouterList browserBefore = routerList(routerBrowser(*run));
    const RouterList fixtureBefore = routerList(playlistByGuid(run->f10k));
    const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
    routerLockCall(run, kRouterForkItem, ^(bool took, bool came) {
        auto pm = playlist_manager::get();
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        const size_t nowPlaying = routerNowPlaying(*run);
        const RouterList np = routerList(nowPlaying);
        const RouterList browser = routerList(routerBrowser(*run));
        const RouterList fixtureNow = routerList(playlistByGuid(run->f10k));
        const std::optional<jl_router::Origin> origin = routerOrigin(nowPlaying);
        const bool genOk = origin && origin->gen == run->g1 && run->g1 != 0;
        const bool via = origin && origin->via == jl_router::kViaBrowser;
        const bool undo = nowPlaying != SIZE_MAX && pm->playlist_is_undo_available(nowPlaying);
        const size_t focus = nowPlaying != SIZE_MAX ? pm->playlist_get_focus_item(nowPlaying) : SIZE_MAX;
        const std::string start = routerStartText(*run, counts);
        const bool reached = counts.lockReached == at.lockReached + 1 && counts.lockForked == at.lockForked + 1;
        const bool ok = took && came && reached && counts.lastForkResult == (int)jl_router::Result::Done &&
                        start == formatted("nowplaying:%zu", kRouterForkItem) && sameList(np, browser) && genOk && via &&
                        routerHolds(origin, np) && sameList(browser, browserBefore) && sameList(fixtureNow, fixtureBefore) && undo &&
                        !routerPlaying() && g_guardStops == 0;
        routerDone(run, "fork1", ok, !took ? "lock_said_no" : !came ? "no_hop" : "",
                   formatted("took=%d lock_reached=%d result=%d start=%s np_count=%zu np_same=%d np_gen=%d np_via=%d np_holds=%d "
                             "browser_same=%d fixture_same=%d np_undo=%d np_focus=%ld queue_before=%zu queue_after=%zu fork_us=%llu",
                             took ? 1 : 0, reached ? 1 : 0, counts.lastForkResult, start.c_str(), np.count, sameList(np, browser) ? 1 : 0,
                             genOk ? 1 : 0, via ? 1 : 0, routerHolds(origin, np) ? 1 : 0, sameList(browser, browserBefore) ? 1 : 0,
                             sameList(fixtureNow, fixtureBefore) ? 1 : 0, undo ? 1 : 0, focus == SIZE_MAX ? -1L : (long)focus,
                             queueBefore, pm->queue_get_count(), (unsigned long long)(counts.lastForkNs / NSEC_PER_USEC)));
    });
}

void routerStepStartOnly(RouterRunPtr run) {
    const RouterList before = routerList(routerNowPlaying(*run));
    const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
    routerLockCall(run, kRouterForkItem, ^(bool took, bool came) {
        auto pm = playlist_manager::get();
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        const size_t nowPlaying = routerNowPlaying(*run);
        const RouterList same = routerList(nowPlaying);
        const std::string start = routerStartText(*run, counts);
        const bool started = counts.starts == at.starts + 1 && start == formatted("nowplaying:%zu", kRouterForkItem);
        const bool undone = nowPlaying != SIZE_MAX && pm->playlist_undo_restore(nowPlaying);
        const size_t undoCount = nowPlaying != SIZE_MAX ? pm->playlist_get_item_count(nowPlaying) : SIZE_MAX;
        const bool redone = nowPlaying != SIZE_MAX && pm->playlist_redo_restore(nowPlaying);
        const RouterList back = routerList(nowPlaying);
        const bool ok = took && came && started && sameList(same, before) && undone && undoCount == 0 && redone &&
                        sameList(back, before) && !routerPlaying() && g_guardStops == 0;
        routerDone(run, "start_only", ok, !took ? "lock_said_no" : !came ? "no_hop" : "",
                   formatted("took=%d start=%s starts_delta=%u np_same=%d undo_ok=%d undo_count=%ld redo_ok=%d redo_same=%d",
                             took ? 1 : 0, start.c_str(), counts.starts - at.starts, sameList(same, before) ? 1 : 0, undone ? 1 : 0,
                             undoCount == SIZE_MAX ? -1L : (long)undoCount, redone ? 1 : 0, sameList(back, before) ? 1 : 0));
    });
}

void routerStepFork2(RouterRunPtr run) {
    const metadb_handle_list items = routerFixtureItems(run->f50k);
    const jl_router::Result result =
        simplaylist::routerProbeInstance().router().show(items, routerShowOrigin(kRouterLabel2));
    const std::optional<jl_router::Origin> shown = routerOrigin(routerBrowser(*run));
    run->g2 = shown ? shown->gen : 0;
    const bool genNew = run->g2 != 0 && run->g2 != run->g1;
    routerLockCall(run, kRouterForkItem2, ^(bool took, bool came) {
        auto pm = playlist_manager::get();
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        const size_t nowPlaying = routerNowPlaying(*run);
        const RouterList np = routerList(nowPlaying);
        const RouterList browser = routerList(routerBrowser(*run));
        const std::optional<jl_router::Origin> origin = routerOrigin(nowPlaying);
        const bool genOk = origin && origin->gen == run->g2 && run->g2 != 0;
        const std::string start = routerStartText(*run, counts);
        const uint64_t forkUs = counts.lastForkNs / NSEC_PER_USEC;
        const bool undone = nowPlaying != SIZE_MAX && pm->playlist_undo_restore(nowPlaying);
        const RouterList afterUndo = routerList(nowPlaying);
        const bool redone = nowPlaying != SIZE_MAX && pm->playlist_redo_restore(nowPlaying);
        const RouterList afterRedo = routerList(nowPlaying);
        const RouterList first = routerList(playlistByGuid(run->f10k));
        const RouterList second = routerList(playlistByGuid(run->f50k));
        const bool ok = result == jl_router::Result::Done && genNew && took && came &&
                        start == formatted("nowplaying:%zu", kRouterForkItem2) && sameList(np, browser) && sameList(np, second) &&
                        genOk && undone && sameList(afterUndo, first) && redone && sameList(afterRedo, second) &&
                        !routerPlaying() && g_guardStops == 0;
        routerDone(run, "fork2", ok, !took ? "lock_said_no" : !came ? "no_hop" : "",
                   formatted("result=%d gen_new=%d took=%d start=%s np_count=%zu np_same=%d np_gen=%d undo_ok=%d undo_first=%d "
                             "redo_ok=%d redo_second=%d fork_us=%llu",
                             (int)result, genNew ? 1 : 0, took ? 1 : 0, start.c_str(), np.count, sameList(np, browser) ? 1 : 0,
                             genOk ? 1 : 0, undone ? 1 : 0, sameList(afterUndo, first) ? 1 : 0, redone ? 1 : 0,
                             sameList(afterRedo, second) ? 1 : 0, (unsigned long long)forkUs));
    });
}

// The first visible panel that shows the playlist with this GUID, or nil.
SimPlaylistController *routerPanelShowing(const GUID &guid) {
    const std::string want = simplaylist::PlaylistRef::fromGuid(guid).toString();
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (panelHidden(controller)) continue;
        NSString *current = [controller probePanelSummary][@"current"];
        if ([current isKindOfClass:[NSString class]] && sameGuidText(current.UTF8String ?: "", want)) return controller;
    }
    return nil;
}

// The first visible panel whose layout line binds it to this role (role-pair.txt's, W15), or nil.
SimPlaylistController *routerRolePanel(jl_router::Role role) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (panelHidden(controller)) continue;
        NSString *bind = [controller probePanelSummary][@"bind_text"];
        if ([bind isKindOfClass:[NSString class]] && bindRole(bind.UTF8String ?: "") == role) return controller;
    }
    return nil;
}

// Whether the panel shows the playlist at this number now.
bool routerPanelShows(SimPlaylistController *panel, size_t playlist) {
    if (!panel || playlist == SIZE_MAX) return false;
    playlist_manager_v5::ptr manager5;
    if (!playlist_manager_v5::tryGet(manager5) || playlist >= manager5->get_playlist_count()) return false;
    NSString *current = [panel probePanelSummary][@"current"];
    const std::string want = simplaylist::PlaylistRef::fromGuid(manager5->playlist_get_guid(playlist)).toString();
    return [current isKindOfClass:[NSString class]] && sameGuidText(current.UTF8String ?: "", want);
}

// The view first responder, what held that first kept for the cleanup.
bool routerFirstResponder(RouterRun &run, SimPlaylistView *view) {
    NSWindow *window = view.window;
    if (!window) return false;
    if (!run.responderWindow) {
        run.responderWindow = window;
        run.responderBefore = window.firstResponder;
    }
    if (window.firstResponder != view) [window makeFirstResponder:view];
    return window.firstResponder == view;
}

// Cmd+Z, or Cmd+Shift+Z, through the view's performKeyEquivalent:, the view made first responder, as listopsUndo does.
bool routerUndoKey(RouterRun &run, SimPlaylistView *view, bool redo) {
    if (!routerFirstResponder(run, view)) return false;
    NSEvent *event = listopsKeyEvent(view, redo ? @"Z" : @"z", 6, NSEventModifierFlagCommand | (redo ? NSEventModifierFlagShift : 0));
    return [view performKeyEquivalent:event];
}

void routerRestoreResponder(RouterRun &run) {
    if (run.responderWindow) [run.responderWindow makeFirstResponder:run.responderBefore];
    run.responderWindow = nil;
    run.responderBefore = nil;
}

// The panel browser_undo's keys go through: in the first launch the first visible panel showing the Browser, which the step
// made active; with role-pair.txt (W15) the role:browser panel, while it shows the Browser, which stays inactive.
SimPlaylistController *routerBrowserUndoPanel(const RouterRun &run) {
    if (!run.panels) return routerPanelShowing(run.browser);
    SimPlaylistController *panel = routerRolePanel(jl_router::Role::Browser);
    return routerPanelShows(panel, routerBrowser(run)) ? panel : nil;
}

void routerStepBrowserUndo(RouterRunPtr run) {
    const size_t browser = routerBrowser(*run);
    if (browser == SIZE_MAX) {
        routerDone(run, "browser_undo", false, "no_browser", "panel=0");
        return;
    }
    if (!run->panels) playlist_manager::get()->set_active_playlist(browser);
    routerWait(run, nowNs(), kRouterPanelWaitNs, ^bool {
        return routerBrowserUndoPanel(*run) != nil;
    }, ^(bool shown) {
        SimPlaylistController *panel = shown ? routerBrowserUndoPanel(*run) : nil;
        if (!panel) {
            routerDone(run, "browser_undo", false, "no_panel", "panel=0");
            return;
        }
        const size_t at = routerBrowser(*run);
        const bool keyUndo = routerUndoKey(*run, panel.playlistView, false);
        const RouterList afterUndo = routerList(at);
        const std::optional<jl_router::Origin> originUndo = routerOrigin(at);
        const bool undoFirst = sameList(afterUndo, routerList(playlistByGuid(run->f10k)));
        const bool labelSecond = originUndo && originUndo->label == kRouterLabel2 && originUndo->gen == run->g2;
        const bool holdsUndo = routerHolds(originUndo, afterUndo);
        // What the band reads after the undo (K18, BC-F): plain while the origin doesn't hold the list, its label while it
        // does. Plain or the first Show's label pass; the second's never.
        const char *band = !holdsUndo                                        ? "plain"
                           : originUndo && originUndo->label == kRouterLabel1 ? "first"
                           : originUndo && originUndo->label == kRouterLabel2 ? "second"
                                                                             : "other";
        const bool bandOk = strcmp(band, "plain") == 0 || strcmp(band, "first") == 0;
        const bool keyRedo = routerUndoKey(*run, panel.playlistView, true);
        const RouterList afterRedo = routerList(at);
        const std::optional<jl_router::Origin> originRedo = routerOrigin(at);
        const bool redoSecond = sameList(afterRedo, routerList(playlistByGuid(run->f50k)));
        const bool holdsRedo = routerHolds(originRedo, afterRedo);
        routerRestoreResponder(*run);
        const bool ok = keyUndo && undoFirst && bandOk && keyRedo && redoSecond && holdsRedo;
        routerDone(run, "browser_undo", ok, !keyUndo ? "key_not_taken" : !bandOk ? "band_second" : "",
                   formatted("panel=1 key_undo=%d undo_first=%d label_second=%d holds_after_undo=%d band=%s key_redo=%d "
                             "redo_second=%d holds_after_redo=%d",
                             keyUndo ? 1 : 0, undoFirst ? 1 : 0, labelSecond ? 1 : 0, holdsUndo ? 1 : 0, band,
                             keyRedo ? 1 : 0, redoSecond ? 1 : 0, holdsRedo ? 1 : 0));
    });
}

// --- W15: the second launch's steps, with role-pair.txt's role panels (measure_open_path.sh --router, launch 2). ---

// A click on a track's row through the view's own mouseDown: and mouseUp:, as listopsClick makes it.
NSEvent *routerMouseEvent(RouterRun &run, SimPlaylistView *view, NSEventType type, NSPoint inWindow, NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type
                              location:inWindow
                         modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:view.window.windowNumber
                               context:nil
                           eventNumber:++run.eventNumber
                            clickCount:1
                              pressure:1.0];
}

std::string routerClick(RouterRun &run, SimPlaylistView *view, NSInteger playlistIndex, NSEventModifierFlags flags) {
    NSPoint inWindow = NSZeroPoint;
    const std::string why = listopsTrackPoint(view, playlistIndex, false, &inWindow);
    if (!why.empty()) return why;
    [view mouseDown:routerMouseEvent(run, view, NSEventTypeLeftMouseDown, inWindow, flags)];
    [view mouseUp:routerMouseEvent(run, view, NSEventTypeLeftMouseUp, inWindow, flags)];
    return "";
}

// The role panel once it shows its role playlist with that playlist's whole list, laid out from its top: then(the panel,
// or nil after kRouterPanelWaitNs).
void routerRolePanelReady(RouterRunPtr run, jl_router::Role role, void (^then)(SimPlaylistController *panel)) {
    SimPlaylistController *(^ready)(void) = ^SimPlaylistController * {
        const size_t playlist = role == jl_router::Role::Browser ? routerBrowser(*run) : routerNowPlaying(*run);
        SimPlaylistController *panel = routerRolePanel(role);
        if (!routerPanelShows(panel, playlist)) return nil;
        SimPlaylistView *view = panel.playlistView;
        const size_t count = playlist_manager::get()->playlist_get_item_count(playlist);
        if (count == 0 || (size_t)view.itemCount != count || [view rowForPlaylistIndex:0] < 0) return nil;
        return panel;
    };
    routerWait(run, nowNs(), kRouterPanelWaitNs, ^bool {
        return ready() != nil;
    }, ^(bool came) {
        then(came ? ready() : nil);
    });
}

// The view first responder, scrolled to its top, and a click on the track at index: the view's focus, and its selection.
std::string routerFocusRow(RouterRun &run, SimPlaylistController *panel, NSInteger index) {
    SimPlaylistView *view = panel.playlistView;
    if (!routerFirstResponder(run, view)) return "not_first_responder";
    [panel probeScrollToTop];
    const std::string why = routerClick(run, view, index, 0);
    if (!why.empty()) return why;
    return view.focusIndex == index ? "" : "focus_not_set";
}

void routerStepPanels(RouterRunPtr run) {
    // The role panels make their playlists one hop after the router's start event (D211's PanelOpen, K17), so the trial
    // may begin before or after: it waits for both, each shown by its panel.
    routerWait(run, nowNs(), kRouterPanelWaitNs, ^bool {
        auto &router = simplaylist::routerProbeInstance().router();
        const std::optional<size_t> browser = router.find(jl_router::Role::Browser);
        const std::optional<size_t> nowPlaying = router.find(jl_router::Role::NowPlaying);
        return browser && nowPlaying && routerPanelShows(routerRolePanel(jl_router::Role::Browser), *browser) &&
               routerPanelShows(routerRolePanel(jl_router::Role::NowPlaying), *nowPlaying);
    }, ^(bool shown) {
        auto manager = playlist_manager::get();
        auto &router = simplaylist::routerProbeInstance().router();
        const std::optional<size_t> browser = router.find(jl_router::Role::Browser);
        const std::optional<size_t> nowPlaying = router.find(jl_router::Role::NowPlaying);
        playlist_manager_v5::ptr manager5 = playlist_manager_v5::get();
        if (browser) {
            run->browser = manager5->playlist_get_guid(*browser);
            run->haveBrowser = true;
        }
        if (nowPlaying) {
            run->nowPlaying = manager5->playlist_get_guid(*nowPlaying);
            run->haveNowPlaying = true;
        }
        const size_t count = manager->get_playlist_count();
        size_t tagged = 0;
        for (size_t i = 0; i < count; i++) {
            if (routerProperty(i, jl_router::kRoleProperty)) tagged++;
        }
        // Made at the end, by the panels' open, on a fresh copy: the two last playlists, and the only tagged ones.
        const bool atEnd = browser && nowPlaying && count >= 2 && std::max(*browser, *nowPlaying) == count - 1 &&
                           std::min(*browser, *nowPlaying) == count - 2;
        if (atEnd && tagged == 2) run->playlistsAtStart = count - 2;
        uint32_t mask = 0, npMask = 0;
        bool named = false, npNamed = false;
        const bool lock = routerLockOn(routerBrowser(*run), &mask, &named);
        const bool npLock = routerLockOn(routerNowPlaying(*run), &npMask, &npNamed);
        const bool ok = shown && atEnd && tagged == 2 && lock && mask == 0x40 && named && !npLock;
        routerDone(run, "panels", ok, !shown ? "not_shown" : !lock ? "no_lock" : "",
                   formatted("shown=%d at_end=%d tagged=%zu lock=%d mask=0x%x lock_name=%d np_lock=%d base=%zu", shown ? 1 : 0,
                             atEnd ? 1 : 0, tagged, lock ? 1 : 0, mask, named ? 1 : 0, npLock ? 1 : 0, run->playlistsAtStart));
    });
}

// What a key in the Browser panel did, read at once: SimPlaylist's own Play is the router's fork made directly (D213), so
// the recorder has it before the key returns, and the lock wasn't reached.
struct RouterKeyPlay {
    std::string start;
    unsigned starts = 0;
    unsigned direct = 0;
    unsigned lockReached = 0;
    int result = -1;
    uint64_t forkUs = 0;
};

RouterKeyPlay routerKeyPlay(const RouterRun &run, const simplaylist::RouterProbeCounts &at) {
    const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
    RouterKeyPlay play;
    play.start = routerStartText(run, counts);
    play.starts = counts.starts - at.starts;
    play.direct = counts.directPlays - at.directPlays;
    play.lockReached = counts.lockReached - at.lockReached;
    play.result = counts.lastForkResult;
    play.forkUs = counts.lastForkNs / NSEC_PER_USEC;
    return play;
}

bool routerKeyPlayed(const RouterKeyPlay &play, NSInteger item) {
    return play.starts == 1 && play.direct == 1 && play.lockReached == 0 && play.result == (int)jl_router::Result::Done &&
           play.start == formatted("nowplaying:%ld", (long)item);
}

std::string routerKeyFields(const RouterKeyPlay &play) {
    return formatted("start=%s starts_delta=%u direct=%u lock_reached=%u result=%d fork_us=%llu", play.start.c_str(), play.starts,
                     play.direct, play.lockReached, play.result, (unsigned long long)play.forkUs);
}

// Return through the Browser panel's keyDown: on the row clicked at item, with the queue empty: the router's fork into Now
// Playing at that item, recorded (K2). gen is the Show the Browser holds, whose list Now Playing must then hold.
void routerReturnKey(RouterRunPtr run, const char *step, NSInteger item, uint64_t gen) {
    routerRolePanelReady(run, jl_router::Role::Browser, ^(SimPlaylistController *panel) {
        if (!panel) {
            routerDone(run, step, false, "no_panel", "panel=0");
            return;
        }
        auto manager = playlist_manager::get();
        manager->queue_flush();
        const std::string why = routerFocusRow(*run, panel, item);
        if (!why.empty()) {
            routerDone(run, step, false, why.c_str(), "panel=1");
            return;
        }
        const RouterList browserBefore = routerList(routerBrowser(*run));
        const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
        SimPlaylistView *view = panel.playlistView;
        [view keyDown:listopsKeyEvent(view, @"\r", 36, 0)];
        const RouterKeyPlay play = routerKeyPlay(*run, at);
        const size_t nowPlaying = routerNowPlaying(*run);
        const RouterList np = routerList(nowPlaying);
        const RouterList browser = routerList(routerBrowser(*run));
        const std::optional<jl_router::Origin> origin = routerOrigin(nowPlaying);
        const bool genOk = origin && gen != 0 && origin->gen == gen;
        const bool via = origin && origin->via == jl_router::kViaBrowser;
        const bool undo = nowPlaying != SIZE_MAX && manager->playlist_is_undo_available(nowPlaying);
        const bool ok = routerKeyPlayed(play, item) && sameList(np, browser) && sameList(browser, browserBefore) && genOk && via &&
                        routerHolds(origin, np) && undo && !routerPlaying() && g_guardStops == 0;
        routerDone(run, step, ok, "",
                   formatted("panel=1 focus=%ld %s np_count=%zu np_same=%d browser_same=%d np_gen=%d np_via=%d np_holds=%d np_undo=%d "
                             "queue=%zu",
                             (long)item, routerKeyFields(play).c_str(), np.count, sameList(np, browser) ? 1 : 0,
                             sameList(browser, browserBefore) ? 1 : 0, genOk ? 1 : 0, via ? 1 : 0, routerHolds(origin, np) ? 1 : 0,
                             undo ? 1 : 0, manager->queue_get_count()));
    });
}

void routerStepKeyReturn(RouterRunPtr run) {
    routerReturnKey(run, "key_return", kRouterKeyItem, run->g1);
}

// Space through the Browser panel's keyDown:, playback stopped, the view's focus still on key_return's row: the same Play,
// which now only starts, as Now Playing holds this Show's list (D214): Now Playing as it was. A toggle would be recorded as
// play_pause instead, which the verdict holds to none.
void routerStepKeySpace(RouterRunPtr run) {
    routerRolePanelReady(run, jl_router::Role::Browser, ^(SimPlaylistController *panel) {
        if (!panel) {
            routerDone(run, "key_space", false, "no_panel", "panel=0");
            return;
        }
        SimPlaylistView *view = panel.playlistView;
        if (!routerFirstResponder(*run, view)) {
            routerDone(run, "key_space", false, "not_first_responder", "panel=1");
            return;
        }
        const bool stopped = !routerPlaying() && !playback_control::get()->is_paused();
        const NSInteger focus = view.focusIndex;
        const RouterList npBefore = routerList(routerNowPlaying(*run));
        const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
        [view keyDown:listopsKeyEvent(view, @" ", 49, 0)];
        const RouterKeyPlay play = routerKeyPlay(*run, at);
        const RouterList np = routerList(routerNowPlaying(*run));
        const bool ok = stopped && focus == kRouterKeyItem && routerKeyPlayed(play, kRouterKeyItem) && sameList(np, npBefore) &&
                        !routerPlaying() && g_guardStops == 0;
        routerDone(run, "key_space", ok, stopped ? "" : "not_stopped",
                   formatted("panel=1 stopped=%d focus=%ld %s np_same=%d", stopped ? 1 : 0, (long)focus, routerKeyFields(play).c_str(),
                             sameList(np, npBefore) ? 1 : 0));
    });
}

// A second Show, the 50k fixture, with a new generation, then Return on another row: Now Playing holds the 50k list.
void routerStepKeyReturn2(RouterRunPtr run) {
    const metadb_handle_list items = routerFixtureItems(run->f50k);
    const jl_router::Result result = simplaylist::routerProbeInstance().router().show(items, routerShowOrigin(kRouterLabel2));
    const std::optional<jl_router::Origin> shown = routerOrigin(routerBrowser(*run));
    run->g2 = shown ? shown->gen : 0;
    if (result != jl_router::Result::Done || run->g2 == 0 || run->g2 == run->g1) {
        routerDone(run, "key_return2", false, "show_failed", formatted("show=%d gen_new=0", (int)result));
        return;
    }
    routerReturnKey(run, "key_return2", kRouterKeyItem2, run->g2);
}

// Cmd+Z through the Now Playing panel's performKeyEquivalent: gives back what the second Play replaced, the first Show's
// list; Cmd+Shift+Z the second's (master phase A's undo, through the panel).
void routerStepNpUndo(RouterRunPtr run) {
    routerRolePanelReady(run, jl_router::Role::NowPlaying, ^(SimPlaylistController *panel) {
        if (!panel) {
            routerDone(run, "np_undo", false, "no_panel", "panel=0");
            return;
        }
        const size_t nowPlaying = routerNowPlaying(*run);
        const bool keyUndo = routerUndoKey(*run, panel.playlistView, false);
        const RouterList afterUndo = routerList(nowPlaying);
        const bool keyRedo = routerUndoKey(*run, panel.playlistView, true);
        const RouterList afterRedo = routerList(nowPlaying);
        const bool undoFirst = sameList(afterUndo, routerList(playlistByGuid(run->f10k)));
        const bool redoSecond = sameList(afterRedo, routerList(playlistByGuid(run->f50k)));
        const bool ok = keyUndo && undoFirst && keyRedo && redoSecond && !routerPlaying() && g_guardStops == 0;
        routerDone(run, "np_undo", ok, !keyUndo || !keyRedo ? "key_not_taken" : "",
                   formatted("panel=1 key_undo=%d undo_first=%d undo_count=%zu key_redo=%d redo_second=%d redo_count=%zu",
                             keyUndo ? 1 : 0, undoFirst ? 1 : 0, afterUndo.count, keyRedo ? 1 : 0, redoSecond ? 1 : 0,
                             afterRedo.count));
    });
}

// The queue's entries from first on, each by handle (no playlist), holding items's tracks from 0 on, in order.
bool routerQueuedByHandle(const pfc::list_t<t_playback_queue_item> &queue, size_t first, const metadb_handle_list &items,
                          size_t count) {
    if (queue.get_count() < first + count || items.get_count() < count) return false;
    for (size_t i = 0; i < count; i++) {
        const t_playback_queue_item &entry = queue[first + i];
        if (entry.m_playlist != pfc_infinite || entry.m_handle != items[i]) return false;
    }
    return true;
}

// Q through a role panel's keyDown: with its rows 0-last clicked (a click and a shift-click). why: empty when Q was sent.
std::string routerQueueKey(RouterRun &run, SimPlaylistController *panel, NSInteger last) {
    std::string why = routerFocusRow(run, panel, 0);
    if (why.empty()) why = routerClick(run, panel.playlistView, last, NSEventModifierFlagShift);
    if (!why.empty()) return why;
    SimPlaylistView *view = panel.playlistView;
    if ((NSInteger)view.selectedIndices.count != last + 1) return "not_selected";
    [view keyDown:listopsKeyEvent(view, @"q", 12, 0)];
    return "";
}

// D223: Q in the Browser panel queues its rows 0-4 by handle, and the queue column's map there names those rows 1-5
// (queue_map, read through the panel's map); then Q in the Now Playing panel adds its rows 0-1, by handle too. The queue
// flushed before and after.
void routerStepKeyQueue(RouterRunPtr run) {
    routerRolePanelReady(run, jl_router::Role::Browser, ^(SimPlaylistController *browserPanel) {
        if (!browserPanel) {
            routerDone(run, "key_queue", false, "no_panel", "panel=0");
            return;
        }
        auto manager = playlist_manager::get();
        manager->queue_flush();
        const std::string why = routerQueueKey(*run, browserPanel, kRouterQueueLast);
        if (!why.empty()) {
            manager->queue_flush();
            routerDone(run, "key_queue", false, why.c_str(), "panel=1");
            return;
        }
        pfc::list_t<t_playback_queue_item> queue;
        manager->queue_get_contents(queue);
        metadb_handle_list browserItems;
        const size_t browser = routerBrowser(*run);
        if (browser != SIZE_MAX) manager->playlist_get_all_items(browser, browserItems);
        const size_t queued = queue.get_count();
        const bool byHandle = queued == (size_t)kRouterQueueLast + 1 &&
                              routerQueuedByHandle(queue, 0, browserItems, (size_t)kRouterQueueLast + 1);
        NSDictionary<NSNumber *, NSNumber *> *map = [browserPanel probeQueueMap];
        bool mapRows = true;
        for (NSInteger row = 0; row <= kRouterQueueLast; row++) {
            mapRows = mapRows && [map[@(row)] integerValue] == row + 1;
        }
        routerRolePanelReady(run, jl_router::Role::NowPlaying, ^(SimPlaylistController *npPanel) {
            auto pm = playlist_manager::get();
            const std::string npWhy = npPanel ? routerQueueKey(*run, npPanel, kRouterNpQueueLast) : "no_np_panel";
            pfc::list_t<t_playback_queue_item> after;
            pm->queue_get_contents(after);
            metadb_handle_list npItems;
            const size_t nowPlaying = routerNowPlaying(*run);
            if (nowPlaying != SIZE_MAX) pm->playlist_get_all_items(nowPlaying, npItems);
            const bool npByHandle = npWhy.empty() && after.get_count() == queued + (size_t)kRouterNpQueueLast + 1 &&
                                    routerQueuedByHandle(after, queued, npItems, (size_t)kRouterNpQueueLast + 1);
            pm->queue_flush();
            const bool ok = byHandle && mapRows && npByHandle && !routerPlaying() && g_guardStops == 0;
            routerDone(run, "key_queue", ok, !npWhy.empty() ? npWhy.c_str() : "",
                       formatted("panel=1 queued=%zu by_handle=%d map_rows=%lu map_first=%d np_queued=%zu np_by_handle=%d "
                                 "queue_after=%zu",
                                 queued, byHandle ? 1 : 0, (unsigned long)map.count, mapRows ? 1 : 0, after.get_count() - queued,
                                 npByHandle ? 1 : 0, pm->queue_get_count()));
        });
    });
}

// --- W16: Show in Browser through a panel's keys (the first launch). ---

// The first visible panel showing the 10k fixture, once it has the fixture's whole list laid out from its top; nil until
// then.
SimPlaylistController *routerFixturePanelReady(const RouterRun &run) {
    SimPlaylistController *panel = routerPanelShowing(run.f10k);
    if (!panel) return nil;
    const size_t fixture = playlistByGuid(run.f10k);
    if (fixture == SIZE_MAX) return nil;
    SimPlaylistView *view = panel.playlistView;
    const size_t count = playlist_manager::get()->playlist_get_item_count(fixture);
    if (count == 0 || (size_t)view.itemCount != count || [view rowForPlaylistIndex:0] < 0) return nil;
    return panel;
}

// The main menu's items, at any depth, whose key equivalent is Return or keypad Enter with Option alone of the four
// modifiers (K14): the menu bar would take Option+Return before the view's keyDown: saw it. Their titles, with spaces,
// tabs, '=' and ',' as '_' so the note's fields and the list's entries stay apart.
void routerOptionReturnItems(NSMenu *menu, std::vector<std::string> &titles) {
    const NSEventModifierFlags four = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption |
                                      NSEventModifierFlagControl;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) routerOptionReturnItems(item.submenu, titles);
        NSString *key = item.keyEquivalent;
        if (key.length != 1) continue;
        const unichar c = [key characterAtIndex:0];
        if (c != '\r' && c != '\n' && c != NSEnterCharacter) continue;
        if ((item.keyEquivalentModifierMask & four) != NSEventModifierFlagOption) continue;
        std::string title = item.title.UTF8String ?: "";
        for (char &ch : title) {
            if (ch == ' ' || ch == '\t' || ch == '=' || ch == ',') ch = '_';
        }
        titles.push_back(title.empty() ? "(untitled)" : title);
    }
}

// W16 (K12, K14, K18): Option+Return through the fixture panel's keyDown:, the panel first responder and its rows 2-4
// selected (a click and a shift-click), the fixture made active: Show in Browser, SimPlaylist's own (shows=1). The Browser
// holds those 3 tracks in order, at a new generation, its origin of kind playlist with the fixture's name as its label
// (compared in process, never printed) and holding the list; one undo point: undo gives back the Browser's list before,
// redo the 3; the fixture still active, the Browser not, the fixture's own list unchanged; nothing recorded or playing.
// First "# menu_keys": the main menu's items bound to Option+Return, none expected (the host would take the key first).
void routerStepKeyShow(RouterRunPtr run) {
    std::vector<std::string> bound;
    routerOptionReturnItems([NSApp mainMenu], bound);
    std::string titles;
    for (const std::string &title : bound) titles += (titles.empty() ? "" : ",") + title;
    note("menu_keys", "opt_return=%zu titles=%s", bound.size(), titles.empty() ? "-" : titles.c_str());
    const size_t fixture = playlistByGuid(run->f10k);
    if (fixture == SIZE_MAX) {
        routerDone(run, "key_show", false, "no_fixture", formatted("panel=0 menu_keys=%zu", bound.size()));
        return;
    }
    playlist_manager::get()->set_active_playlist(fixture);
    routerWait(run, nowNs(), kRouterPanelWaitNs, ^bool {
        return routerFixturePanelReady(*run) != nil;
    }, ^(bool came) {
        SimPlaylistController *panel = came ? routerFixturePanelReady(*run) : nil;
        if (!panel) {
            routerDone(run, "key_show", false, "no_panel", formatted("panel=0 menu_keys=%zu", bound.size()));
            return;
        }
        SimPlaylistView *view = panel.playlistView;
        const NSInteger picked = kRouterShowLast - kRouterShowFirst + 1;
        std::string why = routerFocusRow(*run, panel, kRouterShowFirst);
        if (why.empty()) why = routerClick(*run, view, kRouterShowLast, NSEventModifierFlagShift);
        if (why.empty() && (NSInteger)view.selectedIndices.count != picked) why = "not_selected";
        if (!why.empty()) {
            routerRestoreResponder(*run);
            routerDone(run, "key_show", false, why.c_str(), formatted("panel=1 menu_keys=%zu", bound.size()));
            return;
        }
        auto pm = playlist_manager::get();
        const size_t browser = routerBrowser(*run);
        const RouterList before = routerList(browser);
        const std::optional<jl_router::Origin> originBefore = routerOrigin(browser);
        const RouterList fixtureBefore = routerList(playlistByGuid(run->f10k));
        const RouterList want = routerListOf(routerFirst(routerFixtureItems(run->f10k), (size_t)kRouterShowFirst, (size_t)picked));
        const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
        [view keyDown:listopsKeyEvent(view, @"\r", 36, NSEventModifierFlagOption)];
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        const RouterList shown = routerList(routerBrowser(*run));
        const std::optional<jl_router::Origin> origin = routerOrigin(routerBrowser(*run));
        const size_t fixtureNow = playlistByGuid(run->f10k);
        pfc::string8 name;
        if (fixtureNow != SIZE_MAX) pm->playlist_get_name(fixtureNow, name);
        const bool label = origin && fixtureNow != SIZE_MAX && origin->label == name.c_str();
        const bool kind = origin && origin->kind == "playlist";
        const bool genNew = origin && origin->gen != 0 && origin->gen != run->g1 && origin->gen != run->g2 &&
                            (!originBefore || origin->gen != originBefore->gen);
        const bool holds = routerHolds(origin, shown);
        const size_t active = pm->get_active_playlist();
        const bool fixtureActive = fixtureNow != SIZE_MAX && active == fixtureNow;
        const bool browserActive = routerBrowser(*run) != SIZE_MAX && active == routerBrowser(*run);
        const bool fixtureSame = sameList(routerList(fixtureNow), fixtureBefore);
        const unsigned shows = counts.shows - at.shows;
        const unsigned starts = counts.starts - at.starts;
        const size_t browserNow = routerBrowser(*run);
        const bool undone = browserNow != SIZE_MAX && pm->playlist_undo_restore(browserNow);
        const RouterList afterUndo = routerList(browserNow);
        const bool redone = browserNow != SIZE_MAX && pm->playlist_redo_restore(browserNow);
        const RouterList afterRedo = routerList(browserNow);
        routerRestoreResponder(*run);
        const bool ok = shows == 1 && counts.lastShowResult == (int)jl_router::Result::Done && sameList(shown, want) && label &&
                        kind && genNew && holds && fixtureActive && !browserActive && fixtureSame && undone &&
                        sameList(afterUndo, before) && redone && sameList(afterRedo, want) && starts == 0 && bound.empty() &&
                        !routerPlaying() && g_guardStops == 0;
        routerDone(run, "key_show", ok, !bound.empty() ? "menu_keys" : shows == 0 ? "key_not_taken" : "",
                   formatted("panel=1 selected=%ld shows=%u result=%d count=%zu same=%d label=%d kind=%d gen_new=%d holds=%d "
                             "fixture_active=%d browser_active=%d fixture_same=%d undo_ok=%d undo_before=%d redo_ok=%d "
                             "redo_shown=%d starts_delta=%u menu_keys=%zu",
                             (long)picked, shows, counts.lastShowResult, shown.count, sameList(shown, want) ? 1 : 0, label ? 1 : 0,
                             kind ? 1 : 0, genNew ? 1 : 0, holds ? 1 : 0, fixtureActive ? 1 : 0, browserActive ? 1 : 0,
                             fixtureSame ? 1 : 0, undone ? 1 : 0, sameList(afterUndo, before) ? 1 : 0, redone ? 1 : 0,
                             sameList(afterRedo, want) ? 1 : 0, starts, bound.size()));
    });
}

// What one Finder part saw: how often the policy changed a list (finder_exit acted or cleared), and how often a role
// playlist's clear was kept from its detector (finder_role_skip, W13).
struct RouterFinderSeen {
    uint64_t acts = 0;
    uint64_t skips = 0;
};

// One of the Finder step's four: the behavior in the overlay, then (a) Now Playing active, a Show into the Browser, which
// isn't active, and the lock's fork into Now Playing, or (b) the Browser active and a Show into it. Then the policy's hop.
void routerFinderPart(RouterRunPtr run, int behavior, bool intoNowPlaying, void (^then)(RouterFinderSeen seen)) {
    configOverlay().writeInt(simplaylist_config::kFinderOpenBehavior, behavior);
    if (behavior == 2) configOverlay().writeString(simplaylist_config::kFinderOpenTargetPlaylist, kRouterFinderTarget);
    const uint64_t actsBefore = g_finderActs.load(std::memory_order_relaxed);
    const uint64_t skipsBefore = g_finderRoleSkips.load(std::memory_order_relaxed);
    RouterFinderSeen (^seen)() = ^RouterFinderSeen {
        return RouterFinderSeen{g_finderActs.load(std::memory_order_relaxed) - actsBefore,
                                g_finderRoleSkips.load(std::memory_order_relaxed) - skipsBefore};
    };
    auto &router = simplaylist::routerProbeInstance().router();
    auto manager = playlist_manager::get();
    const metadb_handle_list items = routerFixtureItems(intoNowPlaying ? run->f10k : run->f50k);
    if (intoNowPlaying) {
        const size_t nowPlaying = routerNowPlaying(*run);
        if (nowPlaying != SIZE_MAX) manager->set_active_playlist(nowPlaying);
        router.show(items, routerShowOrigin(kRouterLabel1));
        routerLockCall(run, 0, ^(bool, bool) {
            afterMs(kRouterFinderWaitMs, ^{
                then(seen());
            });
        });
        return;
    }
    const size_t browser = routerBrowser(*run);
    if (browser != SIZE_MAX) manager->set_active_playlist(browser);
    router.show(items, routerShowOrigin(kRouterLabel2));
    afterMs(kRouterFinderWaitMs, ^{
        then(seen());
    });
}

// W13: each part's clear of the active role playlist is kept from the detector (a role skip in each), and the policy
// changes no list. Before W13 (W12's negative control) the policy acts in each and no part skips.
void routerStepFinder(RouterRunPtr run) {
    configOverlay().setOn(true);
    run->overlaySet = true;
    routerFinderPart(run, 1, true, ^(RouterFinderSeen npAppend) {
        routerFinderPart(run, 1, false, ^(RouterFinderSeen browserAppend) {
            routerFinderPart(run, 2, true, ^(RouterFinderSeen npSend) {
                routerFinderPart(run, 2, false, ^(RouterFinderSeen browserSend) {
                    configOverlay().remove(simplaylist_config::kFinderOpenBehavior);
                    configOverlay().remove(simplaylist_config::kFinderOpenTargetPlaylist);
                    configOverlay().setOn(false);
                    run->overlaySet = false;
                    const bool target = playlist_manager::get()->find_playlist(kRouterFinderTarget) != SIZE_MAX;
                    const bool acted = npAppend.acts != 0 || browserAppend.acts != 0 || npSend.acts != 0 || browserSend.acts != 0;
                    const bool skipped = npAppend.skips != 0 && browserAppend.skips != 0 && npSend.skips != 0 &&
                                         browserSend.skips != 0;
                    const bool ok = !acted && skipped;
                    routerDone(run, "finder", ok, acted ? "policy_acted" : !skipped ? "no_role_skip" : "",
                               formatted("acts_np_append=%llu acts_browser_append=%llu acts_np_send=%llu acts_browser_send=%llu "
                                         "skips_np_append=%llu skips_browser_append=%llu skips_np_send=%llu "
                                         "skips_browser_send=%llu target_made=%d",
                                         (unsigned long long)npAppend.acts, (unsigned long long)browserAppend.acts,
                                         (unsigned long long)npSend.acts, (unsigned long long)browserSend.acts,
                                         (unsigned long long)npAppend.skips, (unsigned long long)browserAppend.skips,
                                         (unsigned long long)npSend.skips, (unsigned long long)browserSend.skips,
                                         target ? 1 : 0));
                });
            });
        });
    });
}

void routerStepQueue(RouterRunPtr run) {
    auto manager = playlist_manager::get();
    auto &router = simplaylist::routerProbeInstance().router();
    const metadb_handle_list fixture = routerFixtureItems(run->f10k);
    manager->queue_flush();
    const jl_router::Result added = router.addToQueue(routerFirst(fixture, 0, kRouterQueued));
    pfc::list_t<t_playback_queue_item> queue;
    manager->queue_get_contents(queue);
    const size_t afterAdd = queue.get_count();
    size_t byHandle = 0;
    for (size_t i = 0; i < queue.get_count(); i++) {
        if (queue[i].m_playlist == SIZE_MAX) byHandle++;
    }
    const jl_router::Result next = router.playNext(routerFirst(fixture, kRouterQueued, 1));
    queue.remove_all();
    manager->queue_get_contents(queue);
    const size_t afterNext = queue.get_count();
    const bool firstNew = afterNext > 0 && fixture.get_count() > kRouterQueued && queue[0].m_handle == fixture[kRouterQueued];
    bool restKept = afterNext == kRouterQueued + 1;
    for (size_t i = 0; restKept && i < kRouterQueued; i++) restKept = queue[i + 1].m_handle == fixture[i];
    manager->queue_flush();
    const bool ok = added == jl_router::Result::Done && afterAdd == kRouterQueued && byHandle == kRouterQueued &&
                    next == jl_router::Result::Done && firstNew && restKept;
    routerDone(run, "queue", ok, "",
               formatted("add=%d after_add=%zu by_handle=%zu next=%d after_next=%zu first_new=%d rest_kept=%d", (int)added, afterAdd,
                         byHandle, (int)next, afterNext, firstNew ? 1 : 0, restKept ? 1 : 0));
}

void routerStepModeOff(RouterRunPtr run) {
    const size_t before = playlist_manager::get()->get_playlist_count();
    const unsigned eventsBefore = simplaylist::routerProbeCounts().events;
    // BC-F: an echo on every panel, role or not, which Browsing going off must clear (each panel re-reads its echo at the
    // event). Row 0, whatever the panel shows: the read in mode 0 gives -1 for any.
    size_t panels = 0;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        [controller.playlistView probeSetEchoIndex:0];
        panels++;
    }
    configOverlay().pinInt(jl_router::kModeKey, 0);
    simplaylist::browsingChanged();
    routerWait(run, nowNs(), kRouterHopWaitNs, ^bool {
        return simplaylist::routerProbeCounts().events > eventsBefore;
    }, ^(bool came) {
        const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
        const size_t browser = routerBrowser(*run);
        uint32_t mask = 0;
        bool named = false;
        const bool lock = routerLockOn(browser, &mask, &named);
        const bool countSame = playlist_manager::get()->get_playlist_count() == before;
        const bool browserTag = routerTag(browser) == jl_router::Role::Browser;
        const bool nowPlayingTag = routerTag(routerNowPlaying(*run)) == jl_router::Role::NowPlaying;
        const bool roleNone = simplaylist::roleOfIndex(browser) == jl_router::Role::None;
        size_t echoes = 0;
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
            if ([controller.playlistView probeEchoIndex] != -1) echoes++;
        }
        const bool ok = came && !counts.lastEventOn && !simplaylist::browsingOn() && !lock && countSame && browserTag &&
                        nowPlayingTag && roleNone && panels > 0 && echoes == 0;
        routerDone(run, "mode_off", ok, !came ? "no_event" : echoes > 0 ? "echo_kept" : "",
                   formatted("event=%d last_on=%d browsing_on=%d lock=%d count_same=%d browser_tag=%d np_tag=%d role_none=%d "
                             "panels=%zu echoes=%zu",
                             came ? 1 : 0, counts.lastEventOn ? 1 : 0, simplaylist::browsingOn() ? 1 : 0, lock ? 1 : 0,
                             countSame ? 1 : 0, browserTag ? 1 : 0, nowPlayingTag ? 1 : 0, roleNone ? 1 : 0, panels,
                             echoes));
    });
}

// Whatever the steps before did or didn't, on every way out: the overlay off, the first responder back, the playlist active
// at the start active again, the trial's playlists removed and the queue flushed. Mode 0 is pinned by then (mode_off, or
// here, with browsingChanged, idempotent), so the router doesn't answer the removals. Counts what it removed.
size_t routerPutBack(RouterRun &run) {
    if (run.overlaySet) {
        configOverlay().remove(simplaylist_config::kFinderOpenBehavior);
        configOverlay().remove(simplaylist_config::kFinderOpenTargetPlaylist);
        configOverlay().setOn(false);
        run.overlaySet = false;
    }
    routerRestoreResponder(run);
    configOverlay().pinInt(jl_router::kModeKey, 0);
    simplaylist::browsingChanged();
    auto manager = playlist_manager::get();
    if (run.hadActive) {
        const size_t active = playlistByGuid(run.activeAtStart);
        if (active != SIZE_MAX) manager->set_active_playlist(active);
    }
    const size_t count = manager->get_playlist_count();
    pfc::bit_array_bittable mask(count);
    size_t removing = 0;
    for (size_t at : {routerBrowser(run), routerNowPlaying(run), manager->find_playlist(kRouterFinderTarget)}) {
        if (at != SIZE_MAX && at < count && !mask.get(at)) {
            mask.set(at, true);
            removing++;
        }
    }
    if (removing > 0) manager->remove_playlists(mask);
    manager->queue_flush();
    return removing;
}

void routerStepCleanup(RouterRunPtr run) {
    const size_t removed = routerPutBack(*run);
    auto manager = playlist_manager::get();
    const bool countBack = manager->get_playlist_count() == run->playlistsAtStart;
    const bool activeBack = !run->hadActive || manager->get_active_playlist() == playlistByGuid(run->activeAtStart);
    routerDone(run, "cleanup", countBack && activeBack, "",
               formatted("removed=%zu count_back=%d active_back=%d queue=%zu", removed, countBack ? 1 : 0, activeBack ? 1 : 0,
                         manager->queue_get_count()));
}

const std::pair<const char *, void (*)(RouterRunPtr)> kRouterSteps[] = {
    {"start", routerStepStart},         {"census", routerStepCensus},     {"ensure", routerStepEnsure},
    {"show1", routerStepShow1},         {"fork1", routerStepFork1},       {"start_only", routerStepStartOnly},
    {"fork2", routerStepFork2},         {"browser_undo", routerStepBrowserUndo}, {"key_show", routerStepKeyShow},
    {"finder", routerStepFinder},       {"queue", routerStepQueue},       {"mode_off", routerStepModeOff},
    {"cleanup", routerStepCleanup},
};
constexpr size_t kRouterStepCount = sizeof(kRouterSteps) / sizeof(kRouterSteps[0]);

// W15's launch, with role-pair.txt: the role panels' own playlists, then Return, Space, Cmd+Z and Q through them.
const std::pair<const char *, void (*)(RouterRunPtr)> kRouterPanelSteps[] = {
    {"start", routerStepStart},           {"panels", routerStepPanels},         {"show1", routerStepShow1},
    {"key_return", routerStepKeyReturn},  {"key_space", routerStepKeySpace},    {"key_return2", routerStepKeyReturn2},
    {"np_undo", routerStepNpUndo},        {"browser_undo", routerStepBrowserUndo}, {"key_queue", routerStepKeyQueue},
    {"cleanup", routerStepCleanup},
};
constexpr size_t kRouterPanelStepCount = sizeof(kRouterPanelSteps) / sizeof(kRouterPanelSteps[0]);

void routerFinish(const RouterRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=router status=%s elapsed_ms=%llu steps=%zu passed=%u guard_stops=%u",
         (unsigned long)run->index, status, (nowNs() - run->startNs) / NSEC_PER_MSEC, run->step, run->passed, g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

void routerRunStep(RouterRunPtr run) {
    if (run->step >= (run->panels ? kRouterPanelStepCount : kRouterStepCount)) {
        routerFinish(run, "done");
        return;
    }
    const auto &step = run->panels ? kRouterPanelSteps[run->step] : kRouterSteps[run->step];
    try {
        step.second(run);
    } catch (const std::exception &) {
        note("router_step", "index=%lu step=%s ok=0 why=exception", (unsigned long)run->index, step.first);
        routerPutBack(*run);
        routerFinish(run, "exception");
    }
}

void startRouter(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<RouterRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    const id panelsSpec = spec[@"panels"];
    run->panels = [panelsSpec isKindOfClass:[NSNumber class]] && [panelsSpec boolValue];
    auto manager = playlist_manager::get();
    std::string resolvedBy;
    const id f10kSpec = spec[@"f10k"];
    const id f50kSpec = spec[@"f50k"];
    const size_t f10k = [f10kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f10kSpec, &resolvedBy) : SIZE_MAX;
    const size_t f50k = [f50kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f50kSpec, &resolvedBy) : SIZE_MAX;
    playlist_manager_v5::ptr manager5;
    const bool guids = playlist_manager_v5::tryGet(manager5);
    if (guids && f10k != SIZE_MAX) run->f10k = manager5->playlist_get_guid(f10k);
    if (guids && f50k != SIZE_MAX) run->f50k = manager5->playlist_get_guid(f50k);
    run->playlistsAtStart = manager->get_playlist_count();
    const size_t active = manager->get_active_playlist();
    run->hadActive = guids && active != SIZE_MAX;
    if (run->hadActive) run->activeAtStart = manager5->playlist_get_guid(active);
    note("trial_begin", "index=%lu kind=router f10k=%d f50k=%d playlists=%zu mode=%lld panels=%d", (unsigned long)index,
         f10k != SIZE_MAX ? 1 : 0, f50k != SIZE_MAX ? 1 : 0, run->playlistsAtStart,
         (long long)simplaylist::browsingModeRead(), run->panels ? 1 : 0);
    if (!guids || f10k == SIZE_MAX || f50k == SIZE_MAX) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, guids ? "no_fixtures" : "no_playlist_guids");
        routerFinish(run, "error");
        return;
    }
    routerRunStep(run);
}

void runRouterTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            startRouter(index, spec, next);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- W18: the browser variant's Shows (an edits trial with "browser": 1), and trial kind "browser". ---
//
// docs/OPEN_PATH_PROBE.md, "Browser replace and the 200k Browser". measure_open_path.sh --browser: three launches, each on a
// fresh run copy with Scripts/layouts/roles-browser.txt (one role:browser panel) and the 10k fixture active, each plan
// pinning jl.browsing.enabled to 1 (pin_settings, D230). Each plan has three trials:
//   edits    "browser": 1. The Shows below as timed steps, edit_b just before each and edit_e once it has settled
//            (isEditStepSettled), so the report reads them as X1's full replace. After each, "# browser_show": what Show
//            answered and what it took on main (show_us: the router's undo point, clear, add and origin, the host's
//            callbacks inside), the Browser's count against what was shown and whether it holds that list in order (same),
//            with an origin that holds it (holds) and an undo point (undo); what the panel shows, by class (browser when
//            it is the router's resolved Browser, K15), and how many rows; the active playlist by class, whether it is the
//            one at the start (active_same) and whether the Browser is active (browser_active, never: K12); and the
//            distinct tracks in the list shown, with how many times over (the 200k's duplicates). Step 0 is before the
//            first Show
//   flick    "browser": 1, on the playlist the panel shows, the 200k Browser: 40 steps of 400 pt every 16 ms from its top
//   browser  the fork at 200k through the installed lock (K2: never the core's default action, the start a recorder),
//            then the cleanup
// The Shows, in order (OpenPathTimers.h, EditStep):
//   show_cold        the 50k fixture into the Browser as the panel made it (empty on a fresh copy): its tracks' tags read by
//                    a panel for the first time in this process, on a run copy that is a fresh clone (reported)
//   show_10k         the 10k fixture over the 50k list (X1's 50k-to-10k, judged)
//   show_same_count  the 50k fixture's first tracks, as many as the Browser holds: the count kept, so the panel keeps the
//                    old groups up until validation has read the list (p7-design section 6 item 2; reported)
//   show_50k         the 50k fixture over that 10k list (X1's 10k-to-50k, judged): a count change opens the list again where
//                    it lands, whichever 10k it held
//   show_200k        the 50k fixture's handles four times over: the scratch 200k Browser, its distinct tracks the 50k
//                    fixture's, which can be under 50,000 where the sources list a track twice
// Only playlists the router makes are written: the Browser, which the panel's open makes (D211), and Now Playing, which the
// fork makes; the browser trial removes both. Nothing starts playback.

constexpr int kBrowserScratchRepeats = 4;
constexpr size_t kBrowserForkItem = 37;
constexpr uint64_t kBrowserQuietWaitNs = 10 * NSEC_PER_SEC;
const char *const kBrowserShowLabel = "probe browser show";

void browserShowItems(const EditsTrial &trial, EditStep step, size_t count, metadb_handle_list &out) {
    out.remove_all();
    const metadb_handle_list f50k = routerFixtureItems(trial.f50kGuid);
    switch (step) {
        case edit_show_cold:
        case edit_show_50k:
            out = f50k;
            break;
        case edit_show_10k:
            out = routerFixtureItems(trial.f10kGuid);
            break;
        case edit_show_same_count:
            // Another list of as many tracks: the 50k fixture starts with p1, the 10k fixture with p2.
            if (count > 0 && f50k.get_count() >= count) out = routerFirst(f50k, 0, count);
            break;
        case edit_show_200k:
            out.prealloc(f50k.get_count() * kBrowserScratchRepeats);
            for (int i = 0; i < kBrowserScratchRepeats; i++) out.add_items(f50k);
            break;
        default:
            break;
    }
}

void browserShow(EditsTrial &trial) {
    const uint64_t began = nowNs();
    const jl_router::Result result =
        simplaylist::routerProbeInstance().router().show(trial.shown, routerShowOrigin(kBrowserShowLabel));
    trial.showNs = nowNs() - began;
    trial.showResult = (int)result;
}

// How many different tracks a list holds: a location has one handle, so by the handle.
size_t distinctTracks(const metadb_handle_list &items) {
    std::set<const metadb_handle *> seen;
    for (size_t i = 0; i < items.get_count(); i++) seen.insert(items[i].get_ptr());
    return seen.size();
}

void noteBrowserShow(const EditsTrial &trial, int step) {
    auto manager = playlist_manager::get();
    const size_t browser = playlistByGuid(trial.browserGuid);
    const RouterList held = routerList(browser);
    SimPlaylistController *controller = g_controller;
    NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
    const std::string current = [summary[@"current"] UTF8String] ?: "";
    const char *panelRef = controller ? boundRefClass(trial.refs, current) : "none";
    const long panelCount = controller ? (long)controller.playlistView.itemCount : -1L;
    const long opens = (long)[summary[@"opens"] integerValue];
    const size_t active = manager->get_active_playlist();
    const bool activeSame = active != SIZE_MAX && active == playlistByGuid(trial.activeGuid);
    const bool browserActive = browser != SIZE_MAX && active == browser;
    if (step == 0) {
        note("browser_show",
             "index=%lu step=0 result=- show_us=- count=%zu expected=- same=- holds=- undo=- panel_ref=%s panel_count=%ld "
             "panel_opens=%ld active=%s active_same=%d browser_active=%d distinct=- repeats=-",
             (unsigned long)trial.timed.index, held.count, panelRef, panelCount, opens, boundRefClassOf(trial.refs, active),
             activeSame ? 1 : 0, browserActive ? 1 : 0);
        return;
    }
    const RouterList shown = routerListOf(trial.shown);
    const std::optional<jl_router::Origin> origin = routerOrigin(browser);
    const bool undo = browser != SIZE_MAX && manager->playlist_is_undo_available(browser);
    const bool same = sameList(held, shown);
    note("browser_show",
         "index=%lu step=%d result=%d show_us=%llu count=%zu expected=%zu same=%d holds=%d undo=%d panel_ref=%s panel_count=%ld "
         "panel_opens=%ld active=%s active_same=%d browser_active=%d distinct=%zu repeats=%d",
         (unsigned long)trial.timed.index, step, trial.showResult, (unsigned long long)(trial.showNs / NSEC_PER_USEC), held.count,
         shown.count, same ? 1 : 0, routerHolds(origin, held) ? 1 : 0, undo ? 1 : 0, panelRef, panelCount, opens,
         boundRefClassOf(trial.refs, active), activeSame ? 1 : 0, browserActive ? 1 : 0, distinctTracks(trial.shown),
         step == edit_show_200k ? kBrowserScratchRepeats : 1);
}

// Before the first Show: nothing of the panel's still out and no draw for the usual quiet, or kBrowserQuietWaitNs. The
// Browser the panel made is empty, so there's nothing to settle but its own open.
void waitForBrowserQuiet(std::shared_ptr<EditsTrial> trial, uint64_t sinceNs, dispatch_block_t next) {
    const uint64_t now = nowNs();
    const bool quiet = ![g_controller probeEditWorkPending] && !g_detectionOpen.load(std::memory_order_relaxed) &&
                       now - g_lastDrawNs >= kSettledQuietNs;
    if (quiet || now - sinceNs >= kBrowserQuietWaitNs) {
        trial->timed.target = playlistByGuid(trial->browserGuid);
        beginEdits(trial, next);
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForBrowserQuiet(trial, sinceNs, next);
    });
}

// The role:browser panel shows the router's Browser once its open has made it (D211's PanelOpen, one hop after the router's
// start event, K17): waits up to kRouterPanelWaitNs for that, then for the panel to go quiet.
void waitForBrowserPanel(std::shared_ptr<EditsTrial> trial, uint64_t sinceNs, dispatch_block_t next) {
    try {
        const size_t shown = panelPlaylist(g_controller);
        if (shown == SIZE_MAX || simplaylist::roleOfIndex(shown) != jl_router::Role::Browser) {
            if (nowNs() - sinceNs >= kRouterPanelWaitNs) {
                note("trial_error", "index=%lu reason=no_browser_panel", (unsigned long)trial->timed.index);
                next();
                return;
            }
            afterMs(kRouterPollMs, ^{
                waitForBrowserPanel(trial, sinceNs, next);
            });
            return;
        }
        playlist_manager_v5::ptr manager5 = playlist_manager_v5::get();
        const size_t active = manager5->get_active_playlist();
        if (active == SIZE_MAX || active == shown) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index,
                 active == SIZE_MAX ? "no_active_playlist" : "browser_active");
            next();
            return;
        }
        trial->browserGuid = manager5->playlist_get_guid(shown);
        trial->activeGuid = manager5->playlist_get_guid(active);
        waitForBrowserQuiet(trial, nowNs(), next);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index, e.what());
        next();
    }
}

void startBrowserEdits(std::shared_ptr<EditsTrial> trial, dispatch_block_t next) {
    NSDictionary *spec = trial->timed.spec;
    std::string resolvedBy;
    const id f10kSpec = spec[@"f10k"];
    const id f50kSpec = spec[@"f50k"];
    const size_t f10k = [f10kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f10kSpec, &resolvedBy) : SIZE_MAX;
    const size_t f50k = [f50kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f50kSpec, &resolvedBy) : SIZE_MAX;
    playlist_manager_v5::ptr manager5;
    if (!g_controller || f10k == SIZE_MAX || f50k == SIZE_MAX || !playlist_manager_v5::tryGet(manager5) ||
        !simplaylist::browsingOn()) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)trial->timed.index,
             simplaylist::browsingOn() ? "browser_nothing_to_show" : "browsing_off");
        next();
        return;
    }
    trial->f10kGuid = manager5->playlist_get_guid(f10k);
    trial->f50kGuid = manager5->playlist_get_guid(f50k);
    trial->refs.f10k = playlistGuidText(f10k);
    trial->refs.f50k = playlistGuidText(f50k);
    trial->timed.resolvedBy = "role";
    waitForBrowserPanel(trial, nowNs(), next);
}

// Trial kind "browser": after the flick, the fork at 200k and the cleanup. Each step writes its record:
//   # browser_fork     the lock's execute_default_action(37) through the Instance's pointer (K2), and its hop: the lock
//                      said it forks (took), the hop ran (came), the router's counts say the lock was reached and forked
//                      once, the fork's result, the recorder's call as <role>:<item>, the Browser's count, Now Playing's
//                      count and whether it holds the Browser's list in order, the Browser as it was, and the fork's
//                      time on main (fork_us, RouterProbeCounts::lastForkNs; the router_fork span times it too). ok when
//                      all of that holds with the recorder at (nowplaying, 37) and nothing playing
//   # browser_cleanup  mode 0 pinned and browsingChanged, the playlist active at the start active again, the Browser and
//                      Now Playing removed by GUID, the queue flushed: ok when both are gone, 2 removed, the active back
// Then "# trial_end kind=browser" with how many steps passed and the guard's stops.
struct BrowserRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    size_t steps = 0;
    unsigned passed = 0;
    GUID activeAtStart = {};
    bool hadActive = false;
};
using BrowserRunPtr = std::shared_ptr<BrowserRun>;

// The router's resolved playlist for a role (K15), or SIZE_MAX: none in mode 0.
size_t rolePlaylist(jl_router::Role role) {
    auto manager = playlist_manager::get();
    for (size_t i = 0; i < manager->get_playlist_count(); i++) {
        if (simplaylist::roleOfIndex(i) == role) return i;
    }
    return SIZE_MAX;
}

void browserFinish(const BrowserRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=browser status=%s elapsed_ms=%llu steps=%zu passed=%u guard_stops=%u",
         (unsigned long)run->index, status, (nowNs() - run->startNs) / NSEC_PER_MSEC, run->steps, run->passed, g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

void browserStepCleanup(BrowserRunPtr run) {
    // Found while Browsing is on: mode 0 reads no role.
    playlist_manager_v5::ptr manager5 = playlist_manager_v5::get();
    const size_t browser = rolePlaylist(jl_router::Role::Browser);
    const size_t nowPlaying = rolePlaylist(jl_router::Role::NowPlaying);
    const GUID browserGuid = browser != SIZE_MAX ? manager5->playlist_get_guid(browser) : GUID{};
    const GUID nowPlayingGuid = nowPlaying != SIZE_MAX ? manager5->playlist_get_guid(nowPlaying) : GUID{};
    configOverlay().pinInt(jl_router::kModeKey, 0);
    simplaylist::browsingChanged();
    auto manager = playlist_manager::get();
    if (run->hadActive) {
        const size_t active = playlistByGuid(run->activeAtStart);
        if (active != SIZE_MAX) manager->set_active_playlist(active);
    }
    const size_t count = manager->get_playlist_count();
    pfc::bit_array_bittable mask(count);
    size_t removing = 0;
    for (size_t at : {browser != SIZE_MAX ? playlistByGuid(browserGuid) : SIZE_MAX,
                      nowPlaying != SIZE_MAX ? playlistByGuid(nowPlayingGuid) : SIZE_MAX}) {
        if (at != SIZE_MAX && at < count && !mask.get(at)) {
            mask.set(at, true);
            removing++;
        }
    }
    if (removing > 0) manager->remove_playlists(mask);
    manager->queue_flush();
    const bool browserGone = browser == SIZE_MAX || playlistByGuid(browserGuid) == SIZE_MAX;
    const bool nowPlayingGone = nowPlaying == SIZE_MAX || playlistByGuid(nowPlayingGuid) == SIZE_MAX;
    const bool activeBack = !run->hadActive || manager->get_active_playlist() == playlistByGuid(run->activeAtStart);
    const bool ok = removing == 2 && browserGone && nowPlayingGone && activeBack;
    note("browser_cleanup", "index=%lu ok=%d why=%s removed=%zu browser_gone=%d np_gone=%d active_back=%d playlists=%zu queue=%zu",
         (unsigned long)run->index, ok ? 1 : 0, removing == 2 ? "-" : "not_both_found", removing, browserGone ? 1 : 0,
         nowPlayingGone ? 1 : 0, activeBack ? 1 : 0, manager->get_playlist_count(), manager->queue_get_count());
    if (ok) run->passed++;
    run->steps++;
    browserFinish(run, "done");
}

void browserStepFork(BrowserRunPtr run) {
    const size_t browser = rolePlaylist(jl_router::Role::Browser);
    const RouterList before = routerList(browser);
    const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
    // routerLockCall's wait takes a router run for its own recursion, and reads nothing of it.
    auto lockRun = std::make_shared<RouterRun>();
    routerLockCall(lockRun, kBrowserForkItem, ^(bool took, bool came) {
        try {
            const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
            const size_t nowPlaying = rolePlaylist(jl_router::Role::NowPlaying);
            const size_t browserNow = rolePlaylist(jl_router::Role::Browser);
            const RouterList np = routerList(nowPlaying);
            const RouterList after = routerList(browserNow);
            const bool reached = counts.lockReached == at.lockReached + 1 && counts.lockForked == at.lockForked + 1;
            std::string start = "none";
            if (counts.starts > at.starts) {
                const size_t where = counts.lastStartPlaylist;
                start = formatted("%s:%zu", where == nowPlaying ? "nowplaying" : where == browserNow ? "browser" : "other",
                                  counts.lastStartItem);
            }
            const bool startOk = counts.starts == at.starts + 1 && start == formatted("nowplaying:%zu", kBrowserForkItem);
            const bool ok = took && came && reached && counts.lastForkResult == (int)jl_router::Result::Done && startOk &&
                            before.found && before.count > 0 && sameList(np, after) && sameList(after, before) &&
                            !routerPlaying() && g_guardStops == 0;
            const char *why = !before.found ? "no_browser" : !took ? "lock_said_no" : !came ? "no_hop" : "-";
            note("browser_fork",
                 "index=%lu ok=%d why=%s took=%d came=%d lock_reached=%d result=%d start=%s browser_count=%zu np_count=%zu "
                 "np_same=%d browser_same=%d fork_us=%llu playing=%d guard_stops=%u",
                 (unsigned long)run->index, ok ? 1 : 0, why, took ? 1 : 0, came ? 1 : 0, reached ? 1 : 0, counts.lastForkResult,
                 start.c_str(), before.count, np.count, sameList(np, after) ? 1 : 0, sameList(after, before) ? 1 : 0,
                 (unsigned long long)(counts.lastForkNs / NSEC_PER_USEC), routerPlaying() ? 1 : 0, g_guardStops);
            if (ok) run->passed++;
            run->steps++;
            afterMs(kBetweenTrialsMs, ^{
                try {
                    browserStepCleanup(run);
                } catch (const std::exception &) {
                    note("browser_cleanup", "index=%lu ok=0 why=exception", (unsigned long)run->index);
                    browserFinish(run, "exception");
                }
            });
        } catch (const std::exception &) {
            note("browser_fork", "index=%lu ok=0 why=exception", (unsigned long)run->index);
            browserFinish(run, "exception");
        }
    });
}

void runBrowserTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    (void)spec;
    waitForFirstDraw(^{
        auto run = std::make_shared<BrowserRun>();
        run->index = index;
        run->next = next;
        run->startNs = nowNs();
        try {
            auto manager = playlist_manager::get();
            playlist_manager_v5::ptr manager5;
            const bool guids = playlist_manager_v5::tryGet(manager5);
            const size_t active = manager->get_active_playlist();
            run->hadActive = guids && active != SIZE_MAX;
            if (run->hadActive) run->activeAtStart = manager5->playlist_get_guid(active);
            note("trial_begin", "index=%lu kind=browser playlists=%zu mode=%lld browser=%d", (unsigned long)index,
                 manager->get_playlist_count(), (long long)simplaylist::browsingModeRead(),
                 rolePlaylist(jl_router::Role::Browser) != SIZE_MAX ? 1 : 0);
            browserStepFork(run);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            browserFinish(run, "exception");
        }
    });
}

// --- Trial kind "roles" (W13): the role playlists across a restart, K3's copies and K15's Finder rule, with no playback. ---
//
// docs/OPEN_PATH_PROBE.md, "Roles". measure_open_path.sh --roles: two launches on one run copy, the first on a fresh one,
// each with the 10k fixture active and jl.browsing.enabled pinned to 1 (pin_settings, D230); the plan's "part" says which.
// Only playlists the trial makes are written: Browser and Now Playing (ensure, and in part 2 the Browser a Show makes),
// two copies of the Browser made as a user's duplicate is (playlist_get_sideinfo, then create_playlist_ex with it, which
// copies the properties), and the recycler's restore of the Browser. Part 1 leaves them in the run copy for part 2, which
// removes them all; the router's owner keys stay in the copy. Nothing starts playback: the router's start hook is a
// recorder in every probe build, and nothing here plays.
//
// Each step writes "# roles_step index= part= step=<name> ok=0|1 why=<reason, - for none> playing= guard_stops=" and its
// fields; a playlist is named by its GUID's census hash (gh, as probe_sandbox.sh census and "# census_pl" name it), its
// properties by an FNV hash of its side info, which holds its properties and nothing else (measured on the host, TIDAL's
// GUID findings of 2026-11-05). Never a name, a GUID or a path.
// Part 1, on a fresh copy:
//   start        the router's start hop ran with Browsing on (an event with on=1); both fixtures found
//   census       no playlist carries the role or origin property, nor our lock
//   ensure       ensure(Browser) and ensure(NowPlaying), UserAsked: 2 playlists more at the end, tagged, the owner keys
//                written; a hop later our lock on the Browser (mask 0x40), none on Now Playing
//   show1        show(the 10k fixture's tracks): the Browser holds them
//   duplicate    the Browser duplicated with its side info, at the end: the copy carries the role tag; a hop later the
//                router has it in jl.browsing.owner.copies, roleOf says none (K15), it has no lock, the Browser keeps its
//                role and our lock, and no router write came with it
//   show2        show(the 50k fixture's tracks): the Browser holds them; the copy's count and side info as at its making
//   remove       the Browser removed: our lock went with it, roleOf finds no Browser, the owner key not rewritten, and the
//                recycler has one entry more
//   restore      that entry restored (by its id): a new GUID at the end, the role tag kept (p7-design 11 item 7, measured
//                again); a hop later the router re-linked it (K3: created after the owner's removal, in this session and
//                mode, with the name the Browser had at its removal, BC-F): find names it, the owner key names it, our
//                lock is on it (0x40); the copy still a copy
//   roles        "# roles" with the Browser's, Now Playing's and the copy's hashes, the live copies recorded, the playlist
//                count, the Browser's count and the copy's side info hash, which part 2 and the census between the two
//                launches are held against. Then the plan quits
// Part 2, on the same copy after the restart:
//   start        as part 1's
//   scan         what the router's own start hop found: our lock on the Browser before the trial began (lock_installs),
//                find names a tagged Browser and Now Playing, one live recorded copy whose roleOf is none and which has no
//                lock; "# roles" again, for the report to hold against part 1's
//   k3_off       K3: mode 0 pinned and browsingChanged (our lock comes off), the Browser duplicated (a second copy, made
//                while Browsing is off) and removed; no router write, no key written
//   k3_on        mode 1 pinned and browsingChanged: no re-link (find names no Browser, the owner key still the removed one),
//                the second copy recorded as a copy, roleOf none for both copies, no lock of ours anywhere
//   k3_show      show(the 10k fixture's tracks): a new Browser at the end, tagged, the owner key naming it, our lock on it a
//                hop later; both copies' counts and side info as they were
//   copy_finder  K15: finder_open_behavior 1 through the overlay. The second copy active, cleared and filled with its own
//                tracks as a Finder open does: the policy reads it (a detect) and skips nothing, as for any playlist. Then
//                the Browser active, the same: a role skip and no detect (D217). Neither list changes (count and order)
//   cleanup      mode 0, the overlay off, the playlist active at the start active again, every playlist the trial made
//                removed and the queue flushed: 4 removed, the count part 1 started with
// Then "# trial_end kind=roles part=" with how many steps passed and the guard's stops.

constexpr uint64_t kRolesHopWaitNs = 3 * NSEC_PER_SEC;
constexpr int64_t kRolesFinderWaitMs = 500;  // the Finder-open policy's override is one hop after its detect
const char *const kRolesCopyName = "spl roles copy";
const char *const kRolesLabel1 = "probe roles 1";
const char *const kRolesLabel2 = "probe roles 2";

struct RolesRun {
    NSUInteger index = 0;
    int part = 0;
    dispatch_block_t next = nil;
    size_t step = 0;
    unsigned passed = 0;
    uint64_t startNs = 0;
    GUID f10k = {};
    GUID f50k = {};
    GUID activeAtStart = {};
    bool hadActive = false;
    size_t playlistsAtStart = 0;
    unsigned lockInstallsAtStart = 0;
    std::optional<GUID> browser;     // the Browser as the trial last knew it
    std::optional<GUID> nowPlaying;
    std::optional<GUID> copy1;       // part 1's duplicate
    std::optional<GUID> copy2;       // part 2's, made in mode 0 (K3)
    std::optional<GUID> removedBrowser;
    std::optional<uint32_t> recyclerId;  // the recycler entry part 1's removal added
    uint64_t copy1Props = 0;         // its side info hash when it was made (part 1) or found (part 2)
    size_t copy1Count = 0;
    uint64_t copy2Props = 0;
    size_t copy2Count = 0;
    bool overlaySet = false;
};
using RolesRunPtr = std::shared_ptr<RolesRun>;

void rolesRunStep(RolesRunPtr run);

size_t rolesIndex(const std::optional<GUID> &guid) {
    return guid ? playlistByGuid(*guid) : SIZE_MAX;
}

std::string rolesHash(const std::optional<GUID> &guid) {
    if (!guid) return "-";
    const pfc::string8 text = pfc::print_guid(*guid);
    return formatted("%016llx", (unsigned long long)censusGuidHash(text.c_str()));
}

std::optional<GUID> rolesGuidAt(size_t playlist) {
    playlist_manager_v5::ptr manager;
    if (playlist == SIZE_MAX || !playlist_manager_v5::tryGet(manager) || playlist >= manager->get_playlist_count()) {
        return std::nullopt;
    }
    return manager->playlist_get_guid(playlist);
}

// The playlist's properties as one FNV hash, 0 for none: the router's two (role and origin), each as present or not and its
// bytes, and the size of its side info, which holds every property and nothing else. Neither part hangs on the order the
// host lists its properties in, which a restart may change; a property the router doesn't know of changes the size.
uint64_t rolesProps(size_t playlist) {
    playlist_manager_v4::ptr manager;
    if (playlist == SIZE_MAX || !playlist_manager_v4::tryGet(manager) || playlist >= manager->get_playlist_count()) return 0;
    stream_writer_buffer_simple writer;
    manager->playlist_get_sideinfo(playlist, &writer, fb2k::noAbort);
    uint64_t hash = fnv1aWord(writer.m_buffer.get_size(), kFnvOffset);
    for (const GUID &property : {jl_router::kRoleProperty, jl_router::kOriginProperty}) {
        const std::optional<std::string> bytes = routerProperty(playlist, property);
        hash = fnv1aWord(bytes ? bytes->size() + 1 : 0, hash);
        if (bytes) hash = fnv1a(bytes->data(), bytes->size(), hash);
    }
    return hash;
}

// A duplicate of the playlist as a user's is made with its side info: its tracks and properties, at the end, under the
// trial's own name. Its GUID, or none.
std::optional<GUID> rolesDuplicate(size_t source) {
    playlist_manager_v5::ptr manager;
    if (source == SIZE_MAX || !playlist_manager_v5::tryGet(manager) || source >= manager->get_playlist_count()) {
        return std::nullopt;
    }
    stream_writer_buffer_simple writer;
    manager->playlist_get_sideinfo(source, &writer, fb2k::noAbort);
    metadb_handle_list items;
    manager->playlist_get_all_items(source, items);
    stream_reader_memblock_ref reader(writer.m_buffer.get_ptr(), writer.m_buffer.get_size());
    const size_t at = manager->create_playlist_ex(kRolesCopyName, strlen(kRolesCopyName), SIZE_MAX, items, &reader,
                                                  fb2k::noAbort);
    return rolesGuidAt(at);
}

std::vector<uint32_t> rolesRecyclerIds() {
    std::vector<uint32_t> ids;
    playlist_manager_v3::ptr manager;
    if (!playlist_manager_v3::tryGet(manager)) return ids;
    for (size_t i = 0; i < manager->recycler_get_count(); i++) ids.push_back(manager->recycler_get_id(i));
    return ids;
}

// The copies the router has recorded (jl.browsing.owner.copies) that the host still has.
std::vector<GUID> rolesLiveCopies() {
    std::vector<GUID> live;
    for (const jl_router::Id &id : jl_router::decodeCopies(simplaylist_config::getSharedConfigString(jl_router::kOwnerCopiesKey, ""))) {
        const GUID guid = jl_router::guidOfId(id);
        if (playlistByGuid(guid) != SIZE_MAX) live.push_back(guid);
    }
    return live;
}

bool rolesRecorded(const std::optional<GUID> &guid) {
    if (!guid) return false;
    for (const GUID &copy : rolesLiveCopies()) {
        if (copy == *guid) return true;
    }
    return false;
}

std::optional<GUID> rolesOwner(const char *key) {
    return simplaylist_config::getSharedConfigGuid(key);
}

// Whether any playlist has our lock on it.
size_t rolesOurLocks() {
    size_t ours = 0;
    auto manager = playlist_manager::get();
    for (size_t i = 0; i < manager->get_playlist_count(); i++) {
        uint32_t mask = 0;
        bool named = false;
        if (routerLockOn(i, &mask, &named) && named) ours++;
    }
    return ours;
}

bool rolesOurLockOn(size_t playlist) {
    uint32_t mask = 0;
    bool named = false;
    return routerLockOn(playlist, &mask, &named) && named && mask == playlist_lock::filter_default_action;
}

// --- Role panels (W14): what the role:browser and role:nowplaying panels show. ---

// The role panels of the layout, and the playlist each shows by GUID, none for none: for the panels trial's role steps
// and the roles trial's scan. The last panel of a role wins; a role layout has one of each.
struct RolePanelsSeen {
    uint64_t rolePanels = 0;
    uint64_t showing = 0;
    std::optional<GUID> browser;
    std::optional<GUID> nowPlaying;
};

RolePanelsSeen rolePanelsSeen() {
    RolePanelsSeen seen;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
        const jl_router::Role role = bindRole([summary[@"bind_text"] UTF8String] ?: "");
        if (role == jl_router::Role::None) continue;
        seen.rolePanels++;
        const std::string current = [summary[@"current"] UTF8String] ?: "";
        std::optional<GUID> guid;
        if (isGuidText(current)) guid = pfc::GUID_from_text(current.c_str());
        if (guid) seen.showing++;
        if (role == jl_router::Role::Browser) {
            seen.browser = guid;
        } else {
            seen.nowPlaying = guid;
        }
    }
    return seen;
}

// The playlists carrying the role tag, whatever the mode (the router's reads go by the mode, this doesn't): how many of
// each role, and the last of each.
struct RoleTagged {
    size_t browsers = 0;
    size_t nowPlayings = 0;
    std::optional<GUID> browser;
    std::optional<GUID> nowPlaying;
};

RoleTagged roleTagged() {
    RoleTagged tagged;
    auto manager = playlist_manager::get();
    for (size_t i = 0; i < manager->get_playlist_count(); i++) {
        const jl_router::Role role = routerTag(i);
        if (role == jl_router::Role::Browser) {
            tagged.browsers++;
            tagged.browser = rolesGuidAt(i);
        } else if (role == jl_router::Role::NowPlaying) {
            tagged.nowPlayings++;
            tagged.nowPlaying = rolesGuidAt(i);
        }
    }
    return tagged;
}

// --- The panels trial's role steps (W14, K4): role panels across the switch. ---
//
// docs/OPEN_PATH_PROBE.md, "Role panels". With the plan's role_steps, after the four steps (role-pair.txt asks for no
// bound steps) and before the menu preview: the mode pinned in turn to 1, 0 and 1 again, each followed by browsingChanged,
// as Preferences' Browsing box does it. Each step waits for the router's event, then for every role panel to show what the
// mode gives and our lock to be where it should (isRoleStepReady), then the panel quiet as any step does; then
// "# panels_step", "# role_step" and a "# panel" line per panel. Nothing starts playback.
//
//   role_on        mode 1. In a copy that never had Browsing on, each panel's ensure (PanelOpen, a hop after the event,
//                  K17) makes its role's playlist at the end, and the router's refresh puts our lock on the Browser
//   role_off       mode 0: both panels "Browsing is off" over an empty list, our lock off; the two playlists stay
//   role_on_again  mode 1: the same two playlists again, none made, as their owners are recorded and found
//
// The config overlay the trial turned on keeps the router's owner keys in the process (the overlay holds every write),
// so the copy's config.sqlite never gets them; the playlists themselves, and their properties, are the host's to save.

void roleStepsWait(PanelsRunPtr run);
void roleStepsRecord(PanelsRunPtr run, const char *settle);

void roleStepsStart(PanelsRunPtr run) {
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        run->stepStartNs = nowNs();
        run->readySinceNs = 0;
        run->drawsAtStart.clear();
        for (SimPlaylistController *controller in panels) {
            run->drawsAtStart[(__bridge const void *)controller.playlistView] = panelDraws(controller.playlistView);
        }
        RoleStepsRun &roles = run->roles;
        roles.eventsAtStep = simplaylist::routerProbeCounts().events;
        configOverlay().pinInt(jl_router::kModeKey, kRoleStepModes[roles.step]);
        simplaylist::browsingChanged();
        afterMs(kPanelsPollMs, ^{
            roleStepsWait(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        run->next();
    }
}

void roleStepsWait(PanelsRunPtr run) {
    try {
        RoleStepsRun &roles = run->roles;
        const RolePanelsSeen seen = rolePanelsSeen();
        RoleStepProgress role;
        role.eventCame = simplaylist::routerProbeCounts().events > roles.eventsAtStep;
        role.wantOn = kRoleStepModes[roles.step] == 1;
        role.rolePanels = seen.rolePanels;
        role.showing = seen.showing;
        role.lockOn = rolesOurLocks() > 0;
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        PanelsStepProgress progress;
        progress.panels = panels.count;
        progress.artRedrawPending = g_artRedrawAwaitingDraw;
        progress.changesPending = SimPlaylistCallbackManager::instance().changesPending();
        for (SimPlaylistController *controller in panels) {
            if ([controller probeEditWorkPending]) progress.workPending = true;
            if (panelHidden(controller)) continue;
            if ([controller probeArtRedrawScheduled]) progress.artRedrawPending = true;
            progress.unanswered += (uint64_t)panelArtOf(controller).unanswered;
        }
        const uint64_t now = nowNs();
        const bool ready = isRoleStepReady(role) && isPanelsStepReady(progress);
        if (!ready) {
            run->readySinceNs = 0;
        } else if (run->readySinceNs == 0) {
            run->readySinceNs = now;
        }
        if (isPanelsStepSettled(ready, ready ? now - run->readySinceNs : 0, now - g_lastDrawNs)) {
            roleStepsRecord(run, "ok");
            return;
        }
        if (now - run->stepStartNs >= kPanelsStepCapNs) {
            run->timeouts++;
            roleStepsRecord(run, "timeout");
            return;
        }
        afterMs(kPanelsPollMs, ^{
            roleStepsWait(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        run->next();
    }
}

// The step's records: "# panels_step", "# role_step" (counts, 0 or 1, playlists by their GUIDs' census hash, never a
// name), then the panel lines; then the next role step, or what follows the steps.
void roleStepsRecord(PanelsRunPtr run, const char *settle) {
    RoleStepsRun &roles = run->roles;
    const char *step = kRoleSteps[roles.step];
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    run->panels = MAX(run->panels, panels.count);
    note("panels_step", "step=%s settle=%s waited_ms=%llu panels=%lu", step, settle,
         (nowNs() - run->stepStartNs) / NSEC_PER_MSEC, (unsigned long)panels.count);
    const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
    const RolePanelsSeen seen = rolePanelsSeen();
    const RoleTagged tagged = roleTagged();
    const size_t playlists = playlist_manager::get()->get_playlist_count();
    const size_t browser = rolesIndex(tagged.browser);
    const size_t nowPlaying = rolesIndex(tagged.nowPlaying);
    note("role_step",
         "index=%lu step=%s mode=%d event=%d browsing_on=%d playlists=%zu added=%lld tagged_browser=%zu tagged_np=%zu "
         "browser=%s nowplaying=%s lock=%zu lock_browser=%d lock_np=%d panel_browser=%s panel_nowplaying=%s "
         "role_panels=%llu props=%u playing=%d guard_stops=%u",
         (unsigned long)run->index, step, kRoleStepModes[roles.step], counts.events > roles.eventsAtStep ? 1 : 0,
         simplaylist::browsingOn() ? 1 : 0, playlists, (long long)playlists - (long long)roles.playlistsAtTrial,
         tagged.browsers, tagged.nowPlayings, rolesHash(tagged.browser).c_str(), rolesHash(tagged.nowPlaying).c_str(),
         rolesOurLocks(), browser != SIZE_MAX && rolesOurLockOn(browser) ? 1 : 0,
         nowPlaying != SIZE_MAX && rolesOurLockOn(nowPlaying) ? 1 : 0, rolesHash(seen.browser).c_str(),
         rolesHash(seen.nowPlaying).c_str(), (unsigned long long)seen.rolePanels,
         counts.propertyWrites - roles.propsAtTrial, routerPlaying() ? 1 : 0, g_guardStops);
    panelsRecordLines(*run, step);
    flush(nullptr);
    roles.step++;
    if (roles.step < kRoleStepCount) {
        dispatch_async(dispatch_get_main_queue(), ^{
            roleStepsStart(run);
        });
        return;
    }
    panelsAfterSteps(run);
}

void rolesDone(RolesRunPtr run, const char *step, bool ok, const char *why, const std::string &fields) {
    if (ok) run->passed++;
    note("roles_step", "index=%lu part=%d step=%s ok=%d why=%s playing=%d guard_stops=%u %s", (unsigned long)run->index,
         run->part, step, ok ? 1 : 0, (why && why[0]) ? why : "-", routerPlaying() ? 1 : 0, g_guardStops, fields.c_str());
    run->step++;
    dispatch_async(dispatch_get_main_queue(), ^{
        rolesRunStep(run);
    });
}

// Looks every kRouterPollMs until done says so or waitNs has gone, then then(whether it did).
void rolesWait(RolesRunPtr run, uint64_t sinceNs, uint64_t waitNs, bool (^done)(), void (^then)(bool)) {
    if (done()) {
        then(true);
        return;
    }
    if (nowNs() - sinceNs >= waitNs) {
        then(false);
        return;
    }
    afterMs(kRouterPollMs, ^{
        rolesWait(run, sinceNs, waitNs, done, then);
    });
}

// The mode pinned and browsingChanged, then the router's event for it waited for.
void rolesSetMode(RolesRunPtr run, int mode, void (^then)(bool came)) {
    const unsigned eventsBefore = simplaylist::routerProbeCounts().events;
    configOverlay().pinInt(jl_router::kModeKey, mode);
    simplaylist::browsingChanged();
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        return simplaylist::routerProbeCounts().events > eventsBefore;
    }, then);
}

// The roles line: what part 2 and the census between the launches are held against.
void rolesNoteRoles(const RolesRun &run, size_t copies) {
    note("roles", "index=%lu part=%d browser=%s nowplaying=%s copy=%s copies=%zu playlists=%zu browser_count=%zu copy_props=%016llx",
         (unsigned long)run.index, run.part, rolesHash(run.browser).c_str(), rolesHash(run.nowPlaying).c_str(),
         rolesHash(run.copy1).c_str(), copies, playlist_manager::get()->get_playlist_count(),
         routerList(rolesIndex(run.browser)).count, (unsigned long long)rolesProps(rolesIndex(run.copy1)));
}

void rolesStepStart(RolesRunPtr run) {
    const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
    const bool fixtures = playlistByGuid(run->f10k) != SIZE_MAX && playlistByGuid(run->f50k) != SIZE_MAX;
    const bool ok = simplaylist::browsingOn() && counts.events >= 1 && counts.lastEventOn && fixtures;
    rolesDone(run, "start", ok, fixtures ? (ok ? "" : "not_started") : "no_fixtures",
              formatted("browsing_on=%d events=%u last_on=%d fixtures=%d playlists=%zu", simplaylist::browsingOn() ? 1 : 0,
                        counts.events, counts.lastEventOn ? 1 : 0, fixtures ? 1 : 0, run->playlistsAtStart));
}

void rolesStepCensus(RolesRunPtr run) {
    auto manager = playlist_manager::get();
    size_t tagged = 0, origins = 0;
    for (size_t i = 0; i < manager->get_playlist_count(); i++) {
        if (routerProperty(i, jl_router::kRoleProperty)) tagged++;
        if (routerProperty(i, jl_router::kOriginProperty)) origins++;
    }
    const size_t ours = rolesOurLocks();
    rolesDone(run, "census", tagged == 0 && origins == 0 && ours == 0, tagged ? "tagged" : "",
              formatted("tagged=%zu origins=%zu ours=%zu", tagged, origins, ours));
}

void rolesStepEnsure(RolesRunPtr run) {
    auto manager = playlist_manager::get();
    const size_t before = manager->get_playlist_count();
    auto &router = simplaylist::routerProbeInstance().router();
    const std::optional<size_t> browser = router.ensure(jl_router::Role::Browser, jl_router::CreateWhy::UserAsked);
    const std::optional<size_t> nowPlaying = router.ensure(jl_router::Role::NowPlaying, jl_router::CreateWhy::UserAsked);
    run->browser = browser ? rolesGuidAt(*browser) : std::nullopt;
    run->nowPlaying = nowPlaying ? rolesGuidAt(*nowPlaying) : std::nullopt;
    const bool added = manager->get_playlist_count() == before + 2;
    const bool atEnd = browser && nowPlaying && *browser >= before && *nowPlaying >= before;
    const bool tags = browser && nowPlaying && routerTag(*browser) == jl_router::Role::Browser &&
                      routerTag(*nowPlaying) == jl_router::Role::NowPlaying;
    const bool owners = run->browser && run->nowPlaying && rolesOwner(jl_router::kOwnerBrowserKey) == run->browser &&
                        rolesOwner(jl_router::kOwnerNowPlayingKey) == run->nowPlaying;
    // The lock comes from the router's own refresh, a hop after the playlists' creation.
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        return rolesOurLockOn(rolesIndex(run->browser));
    }, ^(bool lock) {
        const bool npLock = rolesOurLockOn(rolesIndex(run->nowPlaying));
        const bool ok = added && atEnd && tags && owners && lock && !npLock;
        rolesDone(run, "ensure", ok, !browser || !nowPlaying ? "not_made" : !lock ? "no_lock" : "",
                  formatted("added=%d at_end=%d tags=%d owners=%d lock=%d np_lock=%d", added ? 1 : 0, atEnd ? 1 : 0,
                            tags ? 1 : 0, owners ? 1 : 0, lock ? 1 : 0, npLock ? 1 : 0));
    });
}

// show(a fixture's tracks) and whether the Browser, as find names it, holds them.
bool rolesShow(RolesRun &run, const GUID &fixture, const char *label, jl_router::Result *result) {
    auto &router = simplaylist::routerProbeInstance().router();
    *result = router.show(routerFixtureItems(fixture), routerShowOrigin(label));
    const std::optional<size_t> browser = router.find(jl_router::Role::Browser);
    if (browser) run.browser = rolesGuidAt(*browser);
    return *result == jl_router::Result::Done && browser && sameList(routerList(*browser), routerList(playlistByGuid(fixture)));
}

void rolesStepShow1(RolesRunPtr run) {
    jl_router::Result result = jl_router::Result::Refused;
    const bool holds = rolesShow(*run, run->f10k, kRolesLabel1, &result);
    rolesDone(run, "show1", holds, "",
              formatted("result=%d holds=%d count=%zu", (int)result, holds ? 1 : 0, routerList(rolesIndex(run->browser)).count));
}

void rolesStepDuplicate(RolesRunPtr run) {
    const unsigned writesBefore = simplaylist::routerProbeCounts().propertyWrites;
    const size_t browser = rolesIndex(run->browser);
    run->copy1 = rolesDuplicate(browser);
    const size_t copy = rolesIndex(run->copy1);
    run->copy1Props = rolesProps(copy);
    run->copy1Count = routerList(copy).count;
    const bool tagged = routerTag(copy) == jl_router::Role::Browser;
    // The side info copied every property: the same role tag, the same origin, as many bytes.
    const bool sameProps = run->copy1Props != 0 && run->copy1Props == rolesProps(browser);
    // The router records it as a copy in its refresh, a hop after the creation.
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        return rolesRecorded(run->copy1);
    }, ^(bool recorded) {
        const size_t copyNow = rolesIndex(run->copy1);
        const size_t browserNow = rolesIndex(run->browser);
        const bool roleNone = copyNow != SIZE_MAX && simplaylist::roleOfIndex(copyNow) == jl_router::Role::None;
        const bool browserRole = browserNow != SIZE_MAX && simplaylist::roleOfIndex(browserNow) == jl_router::Role::Browser;
        uint32_t mask = 0;
        bool named = false;
        const bool copyLock = routerLockOn(copyNow, &mask, &named);
        const bool browserLock = rolesOurLockOn(browserNow);
        const bool noWrite = simplaylist::routerProbeCounts().propertyWrites == writesBefore;
        const bool ok = run->copy1 && tagged && sameProps && recorded && roleNone && browserRole && !copyLock && browserLock &&
                        noWrite;
        rolesDone(run, "duplicate", ok, !run->copy1 ? "not_made" : !tagged ? "untagged" : !recorded ? "not_recorded" : "",
                  formatted("copy=%s count=%zu tagged=%d same_props=%d recorded=%d role_none=%d browser_role=%d copy_lock=%d "
                            "browser_lock=%d no_write=%d",
                            rolesHash(run->copy1).c_str(), run->copy1Count, tagged ? 1 : 0, sameProps ? 1 : 0,
                            recorded ? 1 : 0, roleNone ? 1 : 0, browserRole ? 1 : 0, copyLock ? 1 : 0, browserLock ? 1 : 0,
                            noWrite ? 1 : 0));
    });
}

void rolesStepShow2(RolesRunPtr run) {
    jl_router::Result result = jl_router::Result::Refused;
    const bool holds = rolesShow(*run, run->f50k, kRolesLabel2, &result);
    const size_t copy = rolesIndex(run->copy1);
    const bool copyCount = copy != SIZE_MAX && routerList(copy).count == run->copy1Count;
    const bool copyProps = rolesProps(copy) == run->copy1Props;
    const bool notCopy = run->browser && run->copy1 && *run->browser != *run->copy1;
    const bool ok = holds && copyCount && copyProps && notCopy;
    rolesDone(run, "show2", ok, "",
              formatted("result=%d holds=%d count=%zu copy_count=%zu copy_count_same=%d copy_props_same=%d browser_not_copy=%d",
                        (int)result, holds ? 1 : 0, routerList(rolesIndex(run->browser)).count,
                        copy != SIZE_MAX ? routerList(copy).count : 0, copyCount ? 1 : 0, copyProps ? 1 : 0,
                        notCopy ? 1 : 0));
}

void rolesStepRemove(RolesRunPtr run) {
    auto manager = playlist_manager::get();
    const std::vector<uint32_t> idsBefore = rolesRecyclerIds();
    const size_t browser = rolesIndex(run->browser);
    const bool hadLock = rolesOurLockOn(browser);
    run->removedBrowser = run->browser;
    const bool removed = browser != SIZE_MAX && manager->remove_playlist(browser);
    const std::vector<uint32_t> idsAfter = rolesRecyclerIds();
    size_t fresh = 0;
    for (uint32_t id : idsAfter) {
        if (std::find(idsBefore.begin(), idsBefore.end(), id) != idsBefore.end()) continue;
        fresh++;
        run->recyclerId = id;
    }
    const bool gone = rolesIndex(run->removedBrowser) == SIZE_MAX;
    const bool lockGone = !simplaylist::routerProbeInstance().installedLock().is_valid() && rolesOurLocks() == 0;
    const std::optional<size_t> found = simplaylist::routerProbeInstance().router().find(jl_router::Role::Browser);
    const bool ownerKept = rolesOwner(jl_router::kOwnerBrowserKey) == run->removedBrowser;
    const bool ok = hadLock && removed && gone && lockGone && !found && ownerKept && fresh == 1;
    rolesDone(run, "remove", ok, !removed ? "not_removed" : "",
              formatted("had_lock=%d removed=%d gone=%d lock_gone=%d found=%d owner_kept=%d recycler_new=%zu", hadLock ? 1 : 0,
                        removed ? 1 : 0, gone ? 1 : 0, lockGone ? 1 : 0, found ? 1 : 0, ownerKept ? 1 : 0, fresh));
}

// The recycler's entry for the removed Browser: the one id the removal added (recycler_get_id before and after it).
// Restored by that id.
void rolesStepRestore(RolesRunPtr run) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager) || !run->recyclerId || manager->recycler_find_by_id(*run->recyclerId) == SIZE_MAX) {
        rolesDone(run, "restore", false, "no_entry", "restored=0");
        return;
    }
    const size_t before = manager->get_playlist_count();
    manager->recycler_restore_by_id(*run->recyclerId);
    const size_t after = manager->get_playlist_count();
    const std::optional<GUID> restored = after == before + 1 ? rolesGuidAt(after - 1) : std::nullopt;
    const bool newGuid = restored && run->removedBrowser && *restored != *run->removedBrowser;
    const bool tagKept = restored && routerTag(after - 1) == jl_router::Role::Browser;
    const size_t count = restored ? routerList(after - 1).count : 0;
    // The router's refresh, a hop after the creation, re-links it and puts the lock on it in one go.
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        return restored && rolesOwner(jl_router::kOwnerBrowserKey) == restored;
    }, ^(bool ownerUpdated) {
        const std::optional<size_t> found = simplaylist::routerProbeInstance().router().find(jl_router::Role::Browser);
        const bool relinked = found && restored && rolesGuidAt(*found) == restored;
        if (relinked) run->browser = restored;
        const bool lock = relinked && rolesOurLockOn(*found);
        const size_t copy = rolesIndex(run->copy1);
        const bool copyStays = copy != SIZE_MAX && simplaylist::roleOfIndex(copy) == jl_router::Role::None &&
                               rolesRecorded(run->copy1) && !rolesOurLockOn(copy);
        const bool ok = restored && newGuid && tagKept && ownerUpdated && relinked && lock && copyStays;
        rolesDone(run, "restore", ok, !restored ? "not_restored" : !tagKept ? "restored_untagged" : !relinked ? "not_relinked" : "",
                  formatted("restored=%d new_guid=%d restored_tag=%d count=%zu owner_updated=%d relinked=%d lock=%d copy_stays=%d",
                            restored ? 1 : 0, newGuid ? 1 : 0, tagKept ? 1 : 0, count, ownerUpdated ? 1 : 0, relinked ? 1 : 0,
                            lock ? 1 : 0, copyStays ? 1 : 0));
    });
}

void rolesStepRoles(RolesRunPtr run) {
    const size_t copies = rolesLiveCopies().size();
    rolesNoteRoles(*run, copies);
    const bool found = rolesIndex(run->browser) != SIZE_MAX && rolesIndex(run->nowPlaying) != SIZE_MAX &&
                       rolesIndex(run->copy1) != SIZE_MAX;
    const bool propsSame = rolesProps(rolesIndex(run->copy1)) == run->copy1Props;
    rolesDone(run, "roles", found && copies == 1 && propsSame, found ? "" : "missing",
              formatted("found=%d copies=%zu copy_props_same=%d", found ? 1 : 0, copies, propsSame ? 1 : 0));
}

// Part 2: what the router's start hop found, before the trial did anything.
// From W14 part 2 runs with role-pair.txt: the role panels, which resolve on the router's start-hop event and a hop after
// it, are waited for (each showing a playlist, or kRolesHopWaitNs), and what they show is part of the scan.
void rolesStepScanNow(RolesRunPtr run);

void rolesStepScan(RolesRunPtr run) {
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        const RolePanelsSeen seen = rolePanelsSeen();
        return seen.showing == seen.rolePanels;
    }, ^(bool) {
        rolesStepScanNow(run);
    });
}

void rolesStepScanNow(RolesRunPtr run) {
    auto &router = simplaylist::routerProbeInstance().router();
    const std::optional<size_t> browser = router.find(jl_router::Role::Browser);
    const std::optional<size_t> nowPlaying = router.find(jl_router::Role::NowPlaying);
    run->browser = browser ? rolesGuidAt(*browser) : std::nullopt;
    run->nowPlaying = nowPlaying ? rolesGuidAt(*nowPlaying) : std::nullopt;
    const std::vector<GUID> copies = rolesLiveCopies();
    if (copies.size() == 1) run->copy1 = copies.front();
    const size_t copy = rolesIndex(run->copy1);
    run->copy1Props = rolesProps(copy);
    run->copy1Count = routerList(copy).count;
    const bool tags = browser && nowPlaying && routerTag(*browser) == jl_router::Role::Browser &&
                      routerTag(*nowPlaying) == jl_router::Role::NowPlaying;
    const bool copyTagged = routerTag(copy) == jl_router::Role::Browser;
    const bool copyNone = copy != SIZE_MAX && simplaylist::roleOfIndex(copy) == jl_router::Role::None;
    const bool lock = browser && rolesOurLockOn(*browser);
    const bool copyLock = copy != SIZE_MAX && rolesOurLockOn(copy);
    const bool startHopLock = run->lockInstallsAtStart >= 1;
    // W14: role-pair's panels show what the scan found (their refs by GUID hash).
    const RolePanelsSeen seen = rolePanelsSeen();
    const bool panels = seen.rolePanels == 2 && run->browser && run->nowPlaying && seen.browser == run->browser &&
                        seen.nowPlaying == run->nowPlaying;
    rolesNoteRoles(*run, copies.size());
    const bool ok = tags && copies.size() == 1 && copyTagged && copyNone && lock && !copyLock && startHopLock && panels;
    rolesDone(run, "scan", ok,
              !browser ? "no_browser" : copies.size() != 1 ? "copies" : !lock ? "no_lock" : !panels ? "panels" : "",
              formatted("browser=%s nowplaying=%s copy=%s tags=%d copies=%zu copy_tagged=%d copy_role_none=%d lock=%d "
                        "copy_lock=%d lock_installs=%u browser_count=%zu role_panels=%llu panel_browser=%s "
                        "panel_nowplaying=%s",
                        rolesHash(run->browser).c_str(), rolesHash(run->nowPlaying).c_str(), rolesHash(run->copy1).c_str(),
                        tags ? 1 : 0, copies.size(), copyTagged ? 1 : 0, copyNone ? 1 : 0, lock ? 1 : 0, copyLock ? 1 : 0,
                        run->lockInstallsAtStart, browser ? routerList(*browser).count : 0,
                        (unsigned long long)seen.rolePanels, rolesHash(seen.browser).c_str(),
                        rolesHash(seen.nowPlaying).c_str()));
}

// K3 in mode 0: a duplicate made while Browsing is off, and the owner removed.
void rolesStepK3Off(RolesRunPtr run) {
    const std::string copiesBefore = simplaylist_config::getSharedConfigString(jl_router::kOwnerCopiesKey, "");
    const std::optional<GUID> ownerBefore = rolesOwner(jl_router::kOwnerBrowserKey);
    rolesSetMode(run, 0, ^(bool came) {
        const unsigned writesBefore = simplaylist::routerProbeCounts().propertyWrites;
        const bool off = came && !simplaylist::browsingOn() && rolesOurLocks() == 0;
        const size_t browser = rolesIndex(run->browser);
        run->copy2 = rolesDuplicate(browser);
        const size_t copy = rolesIndex(run->copy2);
        run->copy2Props = rolesProps(copy);
        run->copy2Count = routerList(copy).count;
        const bool tagged = routerTag(copy) == jl_router::Role::Browser;
        run->removedBrowser = run->browser;
        const size_t browserNow = rolesIndex(run->browser);
        const bool removed = browserNow != SIZE_MAX && playlist_manager::get()->remove_playlist(browserNow);
        const bool noWrite = simplaylist::routerProbeCounts().propertyWrites == writesBefore;
        const bool keysSame = simplaylist_config::getSharedConfigString(jl_router::kOwnerCopiesKey, "") == copiesBefore &&
                              rolesOwner(jl_router::kOwnerBrowserKey) == ownerBefore;
        const bool ok = off && run->copy2 && tagged && removed && noWrite && keysSame;
        rolesDone(run, "k3_off", ok, !came ? "no_event" : !run->copy2 ? "not_made" : "",
                  formatted("event=%d off=%d copy=%s count=%zu tagged=%d removed=%d no_write=%d keys_same=%d", came ? 1 : 0,
                            off ? 1 : 0, rolesHash(run->copy2).c_str(), run->copy2Count, tagged ? 1 : 0, removed ? 1 : 0,
                            noWrite ? 1 : 0, keysSame ? 1 : 0));
    });
}

// K3 back in mode 1: nothing re-linked.
void rolesStepK3On(RolesRunPtr run) {
    rolesSetMode(run, 1, ^(bool came) {
        const bool on = came && simplaylist::browsingOn();
        const std::optional<size_t> found = simplaylist::routerProbeInstance().router().find(jl_router::Role::Browser);
        const bool ownerKept = rolesOwner(jl_router::kOwnerBrowserKey) == run->removedBrowser;
        const bool recorded = rolesRecorded(run->copy2) && rolesRecorded(run->copy1);
        const size_t copy1 = rolesIndex(run->copy1);
        const size_t copy2 = rolesIndex(run->copy2);
        const bool rolesNone = copy1 != SIZE_MAX && copy2 != SIZE_MAX &&
                               simplaylist::roleOfIndex(copy1) == jl_router::Role::None &&
                               simplaylist::roleOfIndex(copy2) == jl_router::Role::None;
        const size_t ours = rolesOurLocks();
        const bool ok = on && !found && ownerKept && recorded && rolesNone && ours == 0 &&
                        !simplaylist::routerProbeInstance().installedLock().is_valid();
        rolesDone(run, "k3_on", ok, !came ? "no_event" : found ? "relinked" : "",
                  formatted("event=%d on=%d found=%d owner_kept=%d recorded=%d roles_none=%d ours=%zu", came ? 1 : 0,
                            on ? 1 : 0, found ? 1 : 0, ownerKept ? 1 : 0, recorded ? 1 : 0, rolesNone ? 1 : 0, ours));
    });
}

// K3: the next need makes a fresh Browser; the copies stay as they were.
void rolesStepK3Show(RolesRunPtr run) {
    const size_t before = playlist_manager::get()->get_playlist_count();
    jl_router::Result result = jl_router::Result::Refused;
    const bool holds = rolesShow(*run, run->f10k, kRolesLabel1, &result);
    const size_t browser = rolesIndex(run->browser);
    const bool fresh = run->browser && *run->browser != run->copy1.value_or(GUID{}) &&
                       *run->browser != run->copy2.value_or(GUID{}) && *run->browser != run->removedBrowser.value_or(GUID{});
    const bool atEnd = browser != SIZE_MAX && browser == before && playlist_manager::get()->get_playlist_count() == before + 1;
    const bool tagged = routerTag(browser) == jl_router::Role::Browser;
    const bool owner = run->browser && rolesOwner(jl_router::kOwnerBrowserKey) == run->browser;
    rolesWait(run, nowNs(), kRolesHopWaitNs, ^bool {
        return rolesOurLockOn(rolesIndex(run->browser));
    }, ^(bool lock) {
        const size_t copy1 = rolesIndex(run->copy1);
        const size_t copy2 = rolesIndex(run->copy2);
        const bool copy1Same = copy1 != SIZE_MAX && routerList(copy1).count == run->copy1Count && rolesProps(copy1) == run->copy1Props;
        const bool copy2Same = copy2 != SIZE_MAX && routerList(copy2).count == run->copy2Count && rolesProps(copy2) == run->copy2Props;
        const bool ok = holds && fresh && atEnd && tagged && owner && lock && copy1Same && copy2Same;
        rolesDone(run, "k3_show", ok, !holds ? "not_shown" : !fresh ? "not_fresh" : "",
                  formatted("result=%d holds=%d fresh=%d at_end=%d tagged=%d owner=%d lock=%d copy1_same=%d copy2_same=%d",
                            (int)result, holds ? 1 : 0, fresh ? 1 : 0, atEnd ? 1 : 0, tagged ? 1 : 0, owner ? 1 : 0,
                            lock ? 1 : 0, copy1Same ? 1 : 0, copy2Same ? 1 : 0));
    });
}

// What one Finder-like replace saw: the policy's detects, role skips and acts, and whether the list is as it was.
struct RolesFinderSeen {
    uint64_t detects = 0;
    uint64_t skips = 0;
    uint64_t acts = 0;
    bool same = false;
    bool undo = false;
};

// The playlist made active, then cleared and filled with its own tracks, as a Finder open replaces the active playlist.
void rolesFinderReplace(RolesRunPtr run, size_t playlist, void (^then)(RolesFinderSeen seen)) {
    auto manager = playlist_manager::get();
    if (playlist == SIZE_MAX) {
        then(RolesFinderSeen{});
        return;
    }
    const uint64_t detectsBefore = g_finderDetects.load(std::memory_order_relaxed);
    const uint64_t skipsBefore = g_finderRoleSkips.load(std::memory_order_relaxed);
    const uint64_t actsBefore = g_finderActs.load(std::memory_order_relaxed);
    const RouterList before = routerList(playlist);
    const GUID guid = rolesGuidAt(playlist).value_or(GUID{});
    manager->set_active_playlist(playlist);
    const bool undo = manager->playlist_is_undo_available(playlist);
    metadb_handle_list items;
    manager->playlist_get_all_items(playlist, items);
    manager->playlist_clear(playlist);
    manager->playlist_add_items(playlist, items, pfc::bit_array_false());
    afterMs(kRolesFinderWaitMs, ^{
        RolesFinderSeen seen;
        seen.detects = g_finderDetects.load(std::memory_order_relaxed) - detectsBefore;
        seen.skips = g_finderRoleSkips.load(std::memory_order_relaxed) - skipsBefore;
        seen.acts = g_finderActs.load(std::memory_order_relaxed) - actsBefore;
        seen.same = sameList(routerList(playlistByGuid(guid)), before);
        seen.undo = undo;
        then(seen);
    });
}

// K15: the Finder-open policy skips the role's owner, never a playlist that only carries the tag.
void rolesStepCopyFinder(RolesRunPtr run) {
    configOverlay().setOn(true);
    run->overlaySet = true;
    configOverlay().writeInt(simplaylist_config::kFinderOpenBehavior, 1);
    rolesFinderReplace(run, rolesIndex(run->copy2), ^(RolesFinderSeen copy) {
        rolesFinderReplace(run, rolesIndex(run->browser), ^(RolesFinderSeen owner) {
            configOverlay().remove(simplaylist_config::kFinderOpenBehavior);
            configOverlay().setOn(false);
            run->overlaySet = false;
            const bool copyRead = copy.detects >= 1 && copy.skips == 0;
            const bool ownerSkipped = owner.skips >= 1 && owner.detects == 0 && owner.acts == 0;
            const bool ok = copyRead && ownerSkipped && copy.same && owner.same;
            rolesDone(run, "copy_finder", ok, !copyRead ? "copy_skipped" : !ownerSkipped ? "owner_read" : "",
                      formatted("copy_detects=%llu copy_skips=%llu copy_acts=%llu copy_undo=%d copy_same=%d owner_detects=%llu "
                                "owner_skips=%llu owner_acts=%llu owner_same=%d",
                                (unsigned long long)copy.detects, (unsigned long long)copy.skips,
                                (unsigned long long)copy.acts, copy.undo ? 1 : 0, copy.same ? 1 : 0,
                                (unsigned long long)owner.detects, (unsigned long long)owner.skips,
                                (unsigned long long)owner.acts, owner.same ? 1 : 0));
        });
    });
}

// Whatever the steps before did or didn't, in part 2 on every way out: the overlay off, mode 0, the playlist active at the
// start active again, every playlist the trial knows of removed, the queue flushed. Counts what it removed.
size_t rolesPutBack(RolesRun &run) {
    if (run.overlaySet) {
        configOverlay().remove(simplaylist_config::kFinderOpenBehavior);
        configOverlay().setOn(false);
        run.overlaySet = false;
    }
    configOverlay().pinInt(jl_router::kModeKey, 0);
    simplaylist::browsingChanged();
    auto manager = playlist_manager::get();
    if (run.hadActive) {
        const size_t active = playlistByGuid(run.activeAtStart);
        if (active != SIZE_MAX) manager->set_active_playlist(active);
    }
    const size_t count = manager->get_playlist_count();
    pfc::bit_array_bittable mask(count);
    size_t removing = 0;
    for (const std::optional<GUID> &guid : {run.browser, run.nowPlaying, run.copy1, run.copy2, run.removedBrowser}) {
        const size_t at = rolesIndex(guid);
        if (at != SIZE_MAX && at < count && !mask.get(at)) {
            mask.set(at, true);
            removing++;
        }
    }
    if (removing > 0) manager->remove_playlists(mask);
    manager->queue_flush();
    return removing;
}

void rolesStepCleanup(RolesRunPtr run) {
    const size_t removed = rolesPutBack(*run);
    auto manager = playlist_manager::get();
    // At part 2's start the copy held part 1's Browser, Now Playing and copy; the steps added a copy and a Browser and
    // removed a Browser.
    const bool countBack = manager->get_playlist_count() + 3 == run->playlistsAtStart;
    const bool activeBack = !run->hadActive || manager->get_active_playlist() == playlistByGuid(run->activeAtStart);
    rolesDone(run, "cleanup", removed == 4 && countBack && activeBack, "",
              formatted("removed=%zu count=%zu count_back=%d active_back=%d queue=%zu", removed, manager->get_playlist_count(),
                        countBack ? 1 : 0, activeBack ? 1 : 0, manager->queue_get_count()));
}

const std::pair<const char *, void (*)(RolesRunPtr)> kRolesPart1[] = {
    {"start", rolesStepStart},         {"census", rolesStepCensus},   {"ensure", rolesStepEnsure},
    {"show1", rolesStepShow1},         {"duplicate", rolesStepDuplicate}, {"show2", rolesStepShow2},
    {"remove", rolesStepRemove},       {"restore", rolesStepRestore}, {"roles", rolesStepRoles},
};
const std::pair<const char *, void (*)(RolesRunPtr)> kRolesPart2[] = {
    {"start", rolesStepStart},   {"scan", rolesStepScan},        {"k3_off", rolesStepK3Off},
    {"k3_on", rolesStepK3On},    {"k3_show", rolesStepK3Show},   {"copy_finder", rolesStepCopyFinder},
    {"cleanup", rolesStepCleanup},
};

size_t rolesStepCount(const RolesRun &run) {
    return run.part == 1 ? sizeof(kRolesPart1) / sizeof(kRolesPart1[0]) : sizeof(kRolesPart2) / sizeof(kRolesPart2[0]);
}

void rolesFinish(const RolesRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=roles part=%d status=%s elapsed_ms=%llu steps=%zu passed=%u guard_stops=%u",
         (unsigned long)run->index, run->part, status, (nowNs() - run->startNs) / NSEC_PER_MSEC, run->step, run->passed,
         g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

void rolesRunStep(RolesRunPtr run) {
    if (run->step >= rolesStepCount(*run)) {
        rolesFinish(run, "done");
        return;
    }
    const auto &step = run->part == 1 ? kRolesPart1[run->step] : kRolesPart2[run->step];
    try {
        step.second(run);
    } catch (const std::exception &) {
        note("roles_step", "index=%lu part=%d step=%s ok=0 why=exception", (unsigned long)run->index, run->part, step.first);
        if (run->part == 2) rolesPutBack(*run);
        rolesFinish(run, "exception");
    }
}

void startRoles(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<RolesRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    run->lockInstallsAtStart = simplaylist::routerProbeCounts().lockInstalls;
    NSInteger part = 0;
    integerField(spec, @"part", &part);
    run->part = (int)part;
    auto manager = playlist_manager::get();
    std::string resolvedBy;
    const id f10kSpec = spec[@"f10k"];
    const id f50kSpec = spec[@"f50k"];
    const size_t f10k = [f10kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f10kSpec, &resolvedBy) : SIZE_MAX;
    const size_t f50k = [f50kSpec isKindOfClass:[NSDictionary class]] ? resolvePlaylist(f50kSpec, &resolvedBy) : SIZE_MAX;
    playlist_manager_v5::ptr manager5;
    const bool guids = playlist_manager_v5::tryGet(manager5);
    if (guids && f10k != SIZE_MAX) run->f10k = manager5->playlist_get_guid(f10k);
    if (guids && f50k != SIZE_MAX) run->f50k = manager5->playlist_get_guid(f50k);
    run->playlistsAtStart = manager->get_playlist_count();
    const size_t active = manager->get_active_playlist();
    run->hadActive = guids && active != SIZE_MAX;
    if (run->hadActive) run->activeAtStart = manager5->playlist_get_guid(active);
    note("trial_begin", "index=%lu kind=roles part=%d f10k=%d f50k=%d playlists=%zu mode=%lld lock_installs=%u",
         (unsigned long)index, run->part, f10k != SIZE_MAX ? 1 : 0, f50k != SIZE_MAX ? 1 : 0, run->playlistsAtStart,
         (long long)simplaylist::browsingModeRead(), run->lockInstallsAtStart);
    if (run->part != 1 && run->part != 2) {
        note("trial_error", "index=%lu reason=no_part", (unsigned long)index);
        rolesFinish(run, "error");
        return;
    }
    if (!guids || f10k == SIZE_MAX || f50k == SIZE_MAX) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, guids ? "no_fixtures" : "no_playlist_guids");
        rolesFinish(run, "error");
        return;
    }
    rolesRunStep(run);
}

void runRolesTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            startRoles(index, spec, next);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- The profile census in process (W1): docs/OPEN_PATH_PROBE.md, "Census". ---
//
// Each playlist's lock, whether it carries the play router's role and origin properties (W12), the store's jl.browsing
// keys, and from Z1 how many keys SimPlaylist's own domain lists, read and nothing written: the playlist manager's lock and property queries and configStore's listDomainValues. At the plan's end, before any quit, as a lock lasts only while its owner keeps it and an
// owner lets go at on_quit: endPlan, and quit_held's quit, which times nothing between its quit_requested and the gate.
// Not the in-flight trial's quit: from its quit_requested to the gate is what that trial measures, with the query still
// out, and a playlist walk, the lines' writes and listDomainValues on main would sit in it. That launch has no in-process
// census, which its verdict says (incomplete); the census after still holds its files. The real store, not the config
// overlay, so a pin (D183, D230) never shows here. A playlist is named by its GUID's hash as probe_sandbox.sh census names
// it, a lock by its name's hash. The files are the out-of-process census's, read with the process down.
void noteCensus() {
    const uint64_t startNs = nowNs();
    size_t playlists = 0;
    try {
        auto manager = playlist_manager::get();
        auto manager2 = playlist_manager_v2::get();
        playlist_manager_v5::ptr manager5;
        const bool guids = playlist_manager_v5::tryGet(manager5);
        playlists = manager->get_playlist_count();
        for (size_t i = 0; i < playlists; i++) {
            std::string gh = "-";
            if (guids) {
                const pfc::string8 text = pfc::print_guid(manager5->playlist_get_guid(i));
                gh = formatted("%016llx", (unsigned long long)censusGuidHash(text.c_str()));
            }
            const bool locked = manager->playlist_lock_is_present(i);
            const uint32_t mask = locked ? (uint32_t)manager->playlist_lock_get_filter_mask(i) : 0;
            std::string nameHash = "-";
            pfc::string8 name;
            if (locked && manager->playlist_lock_query_name(i, name)) {
                nameHash = formatted("%016llx", (unsigned long long)fnv1a(name.c_str(), name.length()));
            }
            // W12: whether it carries the play router's role and origin properties (shared/JLPlayRouter.h): two reads.
            const bool role = manager2->playlist_have_property(i, jl_router::kRoleProperty);
            const bool origin = manager2->playlist_have_property(i, jl_router::kOriginProperty);
            note("census_pl", "i=%zu gh=%s lock=%d mask=0x%x lockname_hash=%s role=%d origin=%d", i, gh.c_str(), locked ? 1 : 0,
                 mask, nameHash.c_str(), role ? 1 : 0, origin ? 1 : 0);
        }
    } catch (const std::exception &) {
        note("census_error", "reason=playlists_threw");
    }
    std::string browsing = "-";
    std::string splKeys = "-";
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            fb2k::arrayRef listed = store->listDomainValues("jl.browsing", true);
            browsing = std::to_string(listed.is_valid() ? listed->count() : 0);
            // Z1: SimPlaylist's own keys, the domain without kPrefix's trailing dot as listConfigKeys passes one (the SDK
            // lists "foo" as foo.*). A count, as the census before and after give the keys by name and value.
            fb2k::arrayRef own = store->listDomainValues("foo_simplaylist_mac", true);
            splKeys = std::to_string(own.is_valid() ? own->count() : 0);
        }
    } catch (const std::exception &) {
        note("census_error", "reason=store_threw");
    }
    note("census_cfg", "jl_browsing=%s spl_keys=%s playlists=%zu us=%llu", browsing.c_str(), splKeys.c_str(), playlists,
         (unsigned long long)((nowNs() - startNs) / NSEC_PER_USEC));
}

// --- The plan file's trials, one at a time, on the main queue. ---

void endPlan() {
    recordWindows();
    noteCensus();
    note("plan_done", "trials=%lu then=%s", (unsigned long)g_trials.count, g_then ? g_then.UTF8String : "none");
    flush(nullptr);
    if (![g_then isEqualToString:@"quit"]) return;
    // A clean main-queue turn: this may be running under a trial's callback.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}

// Settled only covers keys in view, so overscan can be out when the last trial ends, and a worker
// still in the host when quit gets to exit() is the crash at quit (D49). Nothing is measured from
// here on, so a launch that waited for art waits for the rest, then for its rechecks.
void waitForLoadsBack(uint64_t startNs, dispatch_block_t next) {
    const uint64_t waitedNs = nowNs() - startNs;
    const NSUInteger loadsOut = [[AlbumArtCache sharedCache] probeLoadsOutCount];
    if (loadsOut == 0 || waitedNs >= kTrialTimeoutNs) {
        note("loads_wait", "status=%s out=%lu waited_ms=%llu", loadsOut == 0 ? "back" : "timeout", (unsigned long)loadsOut,
             waitedNs / NSEC_PER_MSEC);
        next();
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForLoadsBack(startNs, next);
    });
}

// A launch on a primed store has rechecks queued, so a settled panel usually has one in the host, which is
// the same crash. Quit would cancel what's queued and abort what's running in a moment anyway, so this does
// that, and it costs no recheck that would have run. What it adds is waiting for the running one.
void waitForRechecksBack(uint64_t startNs, dispatch_block_t next) {
    const uint64_t waitedNs = nowNs() - startNs;
    const NSUInteger out = [[AlbumArtCache sharedCache] probeStopRechecks];
    if (out == 0 || waitedNs >= kRecheckWaitNs) {
        note("recheck_wait", "status=%s out=%lu waited_ms=%llu", out == 0 ? "back" : "timeout", (unsigned long)out,
             waitedNs / NSEC_PER_MSEC);
        next();
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForRechecksBack(startNs, next);
    });
}

// --- Trial kind "inflight": a quit with a worker inside queryMultiParallel. ---
//
// docs/OPEN_PATH_PROBE.md, "In-flight shutdown". The plan's own quit only comes after settled, when detection has
// finished. So this one doesn't wait: it opens its playlist, and each queryMultiParallel's first answer, on one of the
// host's threads, sends main here. What's left of the trial's own events reach the file at on_quit.

// Set while the trial waits for a query it can quit in.
std::atomic<bool> g_inflightWaiting{false};
// Which reads it quits in, by query_called's b: 1, a detection worker's queryMultiParallel, or with "reads": "builder",
// 2, the background builder's queryMulti (N1).
std::atomic<int32_t> g_inflightKind{1};
// The last of each back. One worker at a time of each, as a sandbox has one panel and the builder one thread, so they
// come back in order.
std::atomic<int32_t> g_queryBack{0};
std::atomic<int32_t> g_builderQueryBack{0};
NSUInteger g_inflightIndex = 0;
uint64_t g_inflightStartNs = 0;
// On main, as the hops and the timeout are.
InflightHops g_inflightHops;

void quitInQuery(int32_t query) {
    SPL_MARK(quit_requested, query, g_inflightKind.load(std::memory_order_acquire));
    note("trial_end", "index=%lu kind=inflight status=quit_requested elapsed_ms=%llu query=%d", (unsigned long)g_inflightIndex,
         (nowNs() - g_inflightStartNs) / NSEC_PER_MSEC, query);
    // No noteCensus() here: this is inside the gap the trial times (above noteCensus).
    note("plan_done", "trials=%lu then=quit", (unsigned long)g_trials.count);
    flush(nullptr);
    [NSApp terminate:nil];
}

// A chunk's read is a few ms, and main is busy with the open as the first ones go by. Each has its hop, and the first
// that gets here with its query still out quits, which leaves the most of the list unread when the gate closes.
int32_t lastInflightQueryBack() {
    return g_inflightKind.load(std::memory_order_acquire) == 2 ? g_builderQueryBack.load(std::memory_order_acquire)
                                                                : g_queryBack.load(std::memory_order_acquire);
}

void quitIfStillInQuery(int32_t query) {
    if (!g_inflightHops.stillOut(query, lastInflightQueryBack())) return;
    if (!g_inflightWaiting.exchange(false, std::memory_order_acq_rel)) return;
    quitInQuery(query);
}

// "reads": "builder": nothing is opened. The background builder, which the plan turns on, starts by its own rules,
// and the first hop from one of its reads with that read still out quits.
void startInflightInBuilder(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    TimedTrial trial;
    trial.index = index;
    trial.spec = spec;
    if (!simplaylist::probeBackgroundBuilderState().enabled) {
        note("trial_error", "index=%lu reason=builder_off", (unsigned long)index);
        next();
        return;
    }
    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    g_inflightIndex = index;
    g_inflightStartNs = nowNs();
    writeTrialBegin(trial, g_inflightStartNs, load);
    g_inflightHops = InflightHops{};
    g_inflightKind.store(2, std::memory_order_release);
    g_inflightWaiting.store(true, std::memory_order_release);
    afterMs((int64_t)(kBuilderWaitNs / NSEC_PER_MSEC), ^{
        if (!g_inflightWaiting.exchange(false, std::memory_order_acq_rel)) return;
        if (g_inflightHops.lastBack != 0) {
            quitInQuery(g_inflightHops.lastBack);
            return;
        }
        note("trial_error", "index=%lu reason=no_query_in_flight", (unsigned long)index);
        next();
    });
}

void startInflight(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    if ([stringField(spec, @"reads") isEqualToString:@"builder"]) {
        startInflightInBuilder(index, spec, next);
        return;
    }
    TimedTrial trial;
    trial.index = index;
    trial.spec = spec;
    trial.target = resolvePlaylist(spec, &trial.resolvedBy);
    auto manager = playlist_manager::get();
    if (trial.target == SIZE_MAX || trial.target == manager->get_active_playlist()) {
        // Already active would open nothing, so no query would come. It's no use to skip this.
        note("trial_error", "index=%lu reason=%s label=%s", (unsigned long)index,
             trial.target == SIZE_MAX ? "playlist_not_found" : "already_active", tokenField(spec, @"label").c_str());
        next();
        return;
    }
    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    g_inflightIndex = index;
    g_inflightStartNs = nowNs();
    writeTrialBegin(trial, g_inflightStartNs, load);
    g_inflightHops = InflightHops{};
    g_inflightWaiting.store(true, std::memory_order_release);
    SPL_MARK(switch_req);
    manager->set_active_playlist(trial.target);
    SPL_MARK(switch_ret);
    afterMs((int64_t)(kTrialTimeoutNs / NSEC_PER_MSEC), ^{
        if (!g_inflightWaiting.exchange(false, std::memory_order_acq_rel)) return;
        // Every hop found its query back: no overlap, which the driver tries again. No hop at all is another matter.
        if (g_inflightHops.lastBack != 0) {
            quitInQuery(g_inflightHops.lastBack);
            return;
        }
        note("trial_error", "index=%lu reason=no_query_in_flight", (unsigned long)index);
        next();
    });
}

void runInflightTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        // A worker of the art cache's in the host at quit is the crash at quit (D49), and a crash here has to be
        // detection's. So they're all back first, and this waits for no draw of what it opens.
        waitForLoadsBack(nowNs(), ^{
            waitForRechecksBack(nowNs(), ^{
                // As in waitUntilSettled: libdispatch isn't exception-transparent.
                try {
                    startInflight(index, spec, next);
                } catch (const std::exception &e) {
                    note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                    next();
                }
            });
        });
    });
}

// --- Trial kind "estimated": a window held up, and what the estimated groups around it do. ---
//
// docs/OPEN_PATH_PROBE.md, "Estimated groups, held". What's only there until a correction lands is otherwise only seen by a
// hand fast enough. So detection's worker waits before its first query (DetectionHold), the window stays committed, and the
// trial goes to rows estimated above and below it, at each style in the plan. It looks at what a draw puts there, through
// the view's own draw, and clicks there with real NSEvents through the view's own mouseDown: and mouseUp:. Not through
// the window, which would bring it to the front. It lets go at the end, and reads what the correction held.
//
// Not a timing trial. What it writes goes straight to the file, and the PNGs next to the plan, as they show the library.
// The report judges: this only says what happened. With a plan's quit_held, it quits with the worker still held instead.

constexpr int64_t kEstimatedPollMs = 50;
// Long enough for a click's selection, its hop to the host and the host's echo, which are all main-queue hops.
constexpr int64_t kEstimatedHopMs = 50;
constexpr uint64_t kEstimatedStepWaitNs = 15 * NSEC_PER_SEC;
constexpr CGFloat kEstimatedLeadPt = 10;
// Past the art column, in the first column of a track.
constexpr CGFloat kEstimatedTrackX = 60;
// Of a row's top and bottom: what's next to it can reach a little over the line with no fault of the row's.
constexpr CGFloat kEstimatedBandInsetPt = 1;

struct EstimatedLook {
    unsigned headers = 0, headersBlank = 0;          // an estimated group's header row, all one colour
    unsigned padding = 0, paddingBlank = 0;          // its padding rows
    unsigned artColumns = 0, artColumnsBlank = 0;    // its part of the art column
    unsigned realHeaders = 0, realHeadersMarked = 0;  // a detected group's, with something drawn: what tells this can see
    unsigned realArt = 0, realArtMarked = 0;
    unsigned realBadges = 0;
    unsigned trackRows = 0, trackRowsDrawn = 0, trackRowsDecorated = 0;  // an estimated group's tracks
};

struct EstimatedRun {
    TimedTrial trial;
    dispatch_block_t next = nil;
    std::vector<long> styles;
    size_t nextStyle = 0;
    long style = 0;
    uint64_t rebuildsAtOpen = 0;
    uint64_t drawsAtStep = 0;
    uint64_t stepNs = 0;
    unsigned stepTimeouts = 0;
    NSInteger landedTop = -1;
    double landedOffset = 0;
    NSRange detected = NSMakeRange(0, 0);
    NSRange windowTracks = NSMakeRange(0, 0);
    NSInteger topBefore = -1;
    double offsetBefore = 0;
    std::vector<double> rowsBefore;  // of each track in the window, how far below the top of the view
    uint64_t completionsAtRelease = 0;
    NSInteger pressTrack = -1;
    NSInteger pressRow = -1;
    NSPoint pressInWindow = NSZeroPoint;
    NSInteger eventNumber = 0;
    bool finished = false;
};
using EstimatedRunPtr = std::shared_ptr<EstimatedRun>;

const char *estimatedPlaceName(bool above) {
    return above ? "above" : "below";
}

void endEstimated(const EstimatedRunPtr &run, const char *status, long topAfter = -1, double offsetAfter = 0,
                  unsigned windowMoved = 0, bool estimatedInView = false) {
    if (run->finished) return;
    run->finished = true;
    g_detectionHold.release();
    const EstimatedSpy spy = g_estimatedSpy;
    g_estimatedSpy.on = false;
    SimPlaylistController *controller = g_controller;
    const uint64_t endNs = nowNs();
    NSInteger seed = 0;
    const bool anchorOk = !integerField(run->trial.spec, @"anchor_seed", &seed) || seed == run->trial.anchorIndex;
    const bool activeOk = run->trial.target == playlist_manager::get()->get_active_playlist();
    const bool decorated = controller && controller.playlistView.decorationsEnabled;
    flush(nullptr);
    noteAt("trial_end", endNs,
           "index=%lu kind=estimated status=%s elapsed_ms=%llu draws=%llu rebuilds=%llu completions=%llu art_pending=%lu ordered_front=%d active_ok=%d anchor_ok=%d anchor_index=%ld anchor_offset=%.2f step_timeouts=%u top_before=%ld offset_before=%.2f top_after=%ld offset_after=%.2f window_tracks=%zu window_moved=%u estimated_in_view=%d art_estimated=%u art_real=%u badge_estimated=%u badge_real=%u prepare_estimated=%u prepare_real=%u decorated=%d decorate_calls=%llu decorate_group_calls=%llu",
           (unsigned long)run->trial.index, status, (endNs - run->trial.startNs) / NSEC_PER_MSEC, g_drawCount - run->trial.drawsAtStart,
           g_rebuildsBegun.load(std::memory_order_relaxed) - run->rebuildsAtOpen,
           g_completions.load(std::memory_order_relaxed) - run->trial.completionsAtStart,
           (unsigned long)[[AlbumArtCache sharedCache] probePendingLoadCount], g_orderedFront ? 1 : 0, activeOk ? 1 : 0, anchorOk ? 1 : 0,
           (long)run->trial.anchorIndex, run->trial.anchorOffset, run->stepTimeouts, (long)run->topBefore, run->offsetBefore, topAfter,
           offsetAfter, run->rowsBefore.size(), windowMoved, estimatedInView ? 1 : 0, spy.artEstimated, spy.artReal, spy.badgeEstimated, spy.badgeReal,
           spy.prepareEstimated, spy.prepareReal, decorated ? 1 : 0, g_decorateCalls.load(std::memory_order_relaxed),
           g_decorateGroupCalls.load(std::memory_order_relaxed));
    afterMs(kBetweenTrialsMs, run->next);
}

// As in returnStep: libdispatch isn't exception-transparent. A failure lets the worker go on its way out.
void estimatedStep(const EstimatedRunPtr &run, NS_NOESCAPE dispatch_block_t step) {
    if (run->finished) return;
    try {
        step();
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->trial.index, e.what());
        endEstimated(run, "error");
    }
}

// Whether a decoration a draw of what's in view shows is still unanswered: a track row's, a header row's group's, or in
// List's header style 3, which has no header rows, the group's of each detected group the rows in view meet, while a group
// column shows its badge under the cover (p9s-design G2).
bool estimatedDecorationsPending(SimPlaylistView *view) {
    if (!view.decorationsEnabled) return false;
    NSInteger first = 0;
    NSInteger last = 0;
    [view probeRowsInRect:view.visibleRect first:&first last:&last];
    const bool inlineHeaders = [view probeDisplayStyle] == simplaylist::kDisplayStyleList && view.headerDisplayStyle == 3 &&
                               view.groupColumnWidth > 0 && view.groupStarts.count > 0;
    NSInteger inlineGroup = -1;
    for (NSInteger row = first; row <= last; row++) {
        const NSInteger index = [view playlistIndexForRow:row];
        if (index >= 0 && ![view probeRowDecorationAt:index]) return true;
        if ([view isRowGroupHeader:row]) {
            const NSInteger group = [view groupIndexForRow:row];
            if ([view isGroupDetected:group] && ![view probeGroupDecorationAt:group]) return true;
        }
        if (inlineHeaders) {
            const NSInteger group = [view groupIndexForRow:row];
            if (group == inlineGroup) continue;
            inlineGroup = group;
            if ([view isGroupDetected:group] && ![view probeGroupDecorationAt:group]) return true;
        }
    }
    return false;
}

// done runs when what the last step set off has settled, or after the wait's end. From here to the end of the trial the
// run goes by value, as in returnStep's users.
void estimatedWaitForStep(EstimatedRunPtr run, dispatch_block_t done) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        const uint64_t now = nowNs();
        EstimatedStepProgress progress;
        progress.draws = g_drawCount - run->drawsAtStep;
        progress.sinceLastDrawNs = progress.draws > 0 ? now - g_lastDrawNs : 0;
        progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount] + ([controller probeArtPlanStale] ? 1 : 0);
        progress.artRedrawPending = artRedrawPending();
        progress.decorationsPending = estimatedDecorationsPending(controller.playlistView);
        if (isEstimatedStepSettled(progress)) {
            done();
        } else if (now - run->stepNs >= kEstimatedStepWaitNs) {
            run->stepTimeouts++;
            done();
        } else {
            afterMs(kEstimatedPollMs, ^{
                estimatedWaitForStep(run, done);
            });
        }
    });
}

void estimatedStartStep(const EstimatedRunPtr &run, SimPlaylistView *view) {
    run->drawsAtStep = g_drawCount;
    run->stepNs = nowNs();
    // A step that moves nothing still needs its draw.
    [view setNeedsDisplay:YES];
}

NSEvent *estimatedMouseEvent(const EstimatedRunPtr &run, SimPlaylistView *view, NSEventType type, NSPoint inWindow, NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type
                              location:inWindow
                         modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:view.window.windowNumber
                               context:nil
                           eventNumber:++run->eventNumber
                            clickCount:1
                              pressure:1.0];
}

void estimatedClick(const EstimatedRunPtr &run, SimPlaylistView *view, NSPoint point, NSEventModifierFlags flags) {
    const NSPoint inWindow = [view convertPoint:point toView:nil];
    [view mouseDown:estimatedMouseEvent(run, view, NSEventTypeLeftMouseDown, inWindow, flags)];
    [view mouseUp:estimatedMouseEvent(run, view, NSEventTypeLeftMouseUp, inWindow, flags)];
}

NSRange estimatedTracksOfGroup(SimPlaylistView *view, NSInteger group) {
    NSArray<NSNumber *> *starts = view.groupStarts;
    const NSInteger first = starts[(NSUInteger)group].integerValue;
    const NSInteger end = group + 1 < (NSInteger)starts.count ? starts[(NSUInteger)group + 1].integerValue : view.itemCount;
    return NSMakeRange((NSUInteger)first, (NSUInteger)(end - first));
}

CGFloat estimatedGroupTop(SimPlaylistView *view, NSInteger group) {
    return [view yOffsetForRow:[view rowForGroupHeader:group]];
}

// What a draw puts in view now, with no layer in between. As the shots render: a draw at the view's own scale, so the
// report's look is at what a draw does and the PNG at what's on the layer.
NSBitmapImageRep *estimatedRender(SimPlaylistView *view) {
    const NSRect visible = view.visibleRect;
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:visible];
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [view cacheDisplayInRect:visible toBitmapImageRep:rep];
    }];
    return rep;
}

// Whether a rect in the view has one colour in that render. False in *hasPixels with nothing of it to look at.
bool estimatedOneColour(NSBitmapImageRep *rep, NSRect visible, NSRect rect, bool *hasPixels) {
    const double scale = (double)rep.pixelsWide / NSWidth(visible);
    const PixelRect pixels = viewPixelsInside(NSMinX(rect), NSMinY(rect), NSWidth(rect), NSHeight(rect), NSMinX(visible), NSMinY(visible), scale,
                                              (int)rep.pixelsWide, (int)rep.pixelsHigh);
    *hasPixels = pixels.w > 0 && pixels.h > 0;
    return pixelsAreOneColour(rep.bitmapData, (size_t)rep.bytesPerRow, (size_t)rep.bitsPerPixel / 8, pixels);
}

EstimatedLook estimatedLook(SimPlaylistView *view) {
    EstimatedLook look;
    NSBitmapImageRep *rep = estimatedRender(view);
    const NSRect visible = view.visibleRect;
    const CGFloat column = view.groupColumnWidth;
    NSInteger firstRow = 0;
    NSInteger lastRow = 0;
    [view probeRowsInRect:visible first:&firstRow last:&lastRow];
    bool hasPixels = false;
    for (NSInteger row = firstRow; row <= lastRow; row++) {
        const NSInteger group = [view groupIndexForRow:row];
        const bool detected = [view isGroupDetected:group];
        const NSRect rect = NSIntersectionRect([view rectForRow:row], visible);
        const NSRect band = NSInsetRect(rect, 0, kEstimatedBandInsetPt);
        if ([view isRowGroupHeader:row]) {
            const bool blank = estimatedOneColour(rep, visible, band, &hasPixels);
            if (!hasPixels) continue;
            if (detected) {
                look.realHeaders++;
                if (!blank) look.realHeadersMarked++;
                if (view.decorationsEnabled && [view probeGroupDecorationAt:group]) look.realBadges++;
            } else {
                look.headers++;
                if (blank) look.headersBlank++;
            }
        } else if ([view probeIsRowPadding:row]) {
            if (detected) continue;
            const bool blank = estimatedOneColour(rep, visible, band, &hasPixels);
            if (!hasPixels) continue;
            look.padding++;
            if (blank) look.paddingBlank++;
        } else if (!detected && [view playlistIndexForRow:row] >= 0) {
            const NSRect content = NSMakeRect(column, NSMinY(band), NSWidth(band) - column, NSHeight(band));
            const bool blank = estimatedOneColour(rep, visible, content, &hasPixels);
            if (!hasPixels) continue;
            look.trackRows++;
            if (!blank) look.trackRowsDrawn++;
            if (view.decorationsEnabled && [view probeRowDecorationAt:[view playlistIndexForRow:row]]) {
                look.trackRowsDecorated++;
            }
        }
    }
    if (column > 0) {
        const NSInteger firstGroup = [view groupIndexForRow:firstRow];
        const NSInteger lastGroup = [view groupIndexForRow:lastRow];
        const NSInteger groups = (NSInteger)view.groupStarts.count;
        for (NSInteger group = firstGroup; group <= lastGroup && group < groups; group++) {
            const CGFloat top = estimatedGroupTop(view, group);
            const CGFloat bottom = group + 1 < groups ? estimatedGroupTop(view, group + 1) : NSHeight(view.bounds);
            const NSRect inView = NSIntersectionRect(NSMakeRect(0, top, column, bottom - top), visible);
            const bool blank = estimatedOneColour(rep, visible, NSInsetRect(inView, 0, kEstimatedBandInsetPt), &hasPixels);
            if (!hasPixels) continue;
            if ([view isGroupDetected:group]) {
                look.realArt++;
                if (!blank) look.realArtMarked++;
            } else {
                look.artColumns++;
                if (blank) look.artColumnsBlank++;
            }
        }
    }
    return look;
}

struct EstimatedClickCase {
    const char *what;
    const char *mod;
    NSPoint point;
    NSEventModifierFlags flags;
    NSPoint anchorPoint;  // a plain click here first, for a shift to extend from
    bool hasAnchor;
    NSInteger expectFirst;  // -1: nothing selected
    NSInteger expectLast;
    NSInteger group;
};

// In one estimated group: a click on its band and in the art column on its band and padding, which take no track, and in
// the art column and past it on a track, plain, cmd and shift. What's out of view isn't there to click on.
std::vector<EstimatedClickCase> estimatedClickCases(SimPlaylistView *view, NSInteger group) {
    std::vector<EstimatedClickCase> cases;
    const NSRange tracks = estimatedTracksOfGroup(view, group);
    if (tracks.length == 0) return cases;
    const NSInteger first = (NSInteger)tracks.location;
    const NSInteger second = tracks.length > 1 ? first + 1 : first;
    const NSInteger headerRow = [view rowForGroupHeader:group];
    const bool hasHeader = [view isRowGroupHeader:headerRow];
    const NSInteger lastTrackRow = [view rowForPlaylistIndex:(NSInteger)NSMaxRange(tracks) - 1];
    const bool hasPadding = lastTrackRow + 1 < [view rowCount] && [view probeIsRowPadding:lastTrackRow + 1];
    const CGFloat column = view.groupColumnWidth;
    const CGFloat trackX = column + kEstimatedTrackX;
    const CGFloat artX = column / 2;
    const CGFloat secondY = NSMidY([view rectForRow:[view rowForPlaylistIndex:second]]);
    const NSPoint anchorPoint = NSMakePoint(trackX, NSMidY([view rectForRow:[view rowForPlaylistIndex:first]]));
    const NSRect visible = view.visibleRect;
    struct Mod {
        const char *name;
        NSEventModifierFlags flags;
        bool shift;
    };
    const Mod mods[] = {{"plain", 0, false}, {"cmd", NSEventModifierFlagCommand, false}, {"shift", NSEventModifierFlagShift, true}};
    for (const Mod &mod : mods) {
        const auto add = [&](const char *what, NSPoint point, bool takesTrack) {
            if (!NSPointInRect(point, visible)) return;
            EstimatedClickCase c{what, mod.name, point, mod.flags, anchorPoint, takesTrack && mod.shift, -1, -1, group};
            if (takesTrack) {
                c.expectFirst = mod.shift ? first : second;
                c.expectLast = second;
            }
            cases.push_back(c);
        };
        if (hasHeader) {
            const CGFloat headerY = NSMidY([view rectForRow:headerRow]);
            add("band", NSMakePoint(trackX, headerY), false);
            if (column > 0) add("art_band", NSMakePoint(artX, headerY), false);
        }
        if (hasPadding && column > 0) add("art_padding", NSMakePoint(artX, NSMidY([view rectForRow:lastTrackRow + 1])), false);
        if (column > 0) add("art_track", NSMakePoint(artX, secondY), true);
        add("track", NSMakePoint(trackX, secondY), true);
    }
    return cases;
}

// Whether the host's selection on the active playlist is the view's, index for index, by its selection mask. Read once a
// click's hops are done, when its push has been through the host and back, so 0 is a push that went missing or elsewhere.
bool hostSelectionIsView(SimPlaylistView *view) {
    auto manager = playlist_manager::get();
    const size_t playlist = manager->get_active_playlist();
    if (playlist == SIZE_MAX) return false;
    const size_t count = manager->playlist_get_item_count(playlist);
    NSIndexSet *selected = view.selectedIndices;
    if (selected.count > 0 && selected.lastIndex >= count) return false;
    pfc::bit_array_bittable mask(count);
    manager->playlist_get_selection_mask(playlist, mask);
    NSUInteger hostSelected = 0;
    for (size_t i = 0; i < count; i++) {
        if (!mask.get(i)) continue;
        hostSelected++;
        if (![selected containsIndex:i]) return false;
    }
    return hostSelected == selected.count;
}

void estimatedNoteClick(const EstimatedRunPtr &run, SimPlaylistView *view, const EstimatedClickCase &c, const char *place, double scrollAtStart) {
    SimPlaylistController *controller = g_controller;
    NSIndexSet *selected = view.selectedIndices;
    const NSRange tracks = estimatedTracksOfGroup(view, c.group);
    const bool scrolled = controller && [controller probeScrollY] != scrollAtStart;
    note("estimated_click",
         "style=%ld place=%s what=%s mod=%s row=%ld group=%ld detected=%d selected=%lu first=%ld last=%ld group_first=%lu group_last=%lu group_selected=%d expect_first=%ld expect_last=%ld scrolled=%d host_same=%d",
         run->style, place, c.what, c.mod, (long)[view rowAtPoint:c.point], (long)c.group, [view isGroupDetected:c.group] ? 1 : 0,
         (unsigned long)selected.count, selected.count ? (long)selected.firstIndex : -1L, selected.count ? (long)selected.lastIndex : -1L,
         (unsigned long)tracks.location, (unsigned long)NSMaxRange(tracks) - 1, [selected containsIndexesInRange:tracks] ? 1 : 0,
         (long)c.expectFirst, (long)c.expectLast, scrolled ? 1 : 0, hostSelectionIsView(view) ? 1 : 0);
}

using EstimatedCasesPtr = std::shared_ptr<std::vector<EstimatedClickCase>>;

// One click per few hops: what it finds has been through the host and back.
void estimatedRunClicks(EstimatedRunPtr run, EstimatedCasesPtr cases, size_t index, const char *place, double scrollAtStart, dispatch_block_t done) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        if (index >= cases->size()) {
            [view deselectAll];
            afterMs(kEstimatedHopMs, done);
            return;
        }
        // A shift goes from an anchor, which clearing the selection leaves where it is.
        const EstimatedClickCase &c = (*cases)[index];
        if (c.hasAnchor) estimatedClick(run, view, c.anchorPoint, 0);
        [view deselectAll];
        afterMs(kEstimatedHopMs, ^{
            estimatedStep(run, ^{
                SimPlaylistController *clicking = g_controller;
                if (!clicking) {
                    endEstimated(run, "no_panel");
                    return;
                }
                estimatedClick(run, clicking.playlistView, (*cases)[index].point, (*cases)[index].flags);
                afterMs(kEstimatedHopMs, ^{
                    estimatedStep(run, ^{
                        SimPlaylistController *reading = g_controller;
                        if (!reading) {
                            endEstimated(run, "no_panel");
                            return;
                        }
                        estimatedNoteClick(run, reading.playlistView, (*cases)[index], place, scrollAtStart);
                        estimatedRunClicks(run, cases, index + 1, place, scrollAtStart, done);
                    });
                });
            });
        });
    });
}

void estimatedNotePlace(const EstimatedRunPtr &run, SimPlaylistView *view, const char *place, NSInteger group, const EstimatedLook &look) {
    NSInteger firstRow = 0;
    NSInteger lastRow = 0;
    const NSRect visible = view.visibleRect;
    [view probeRowsInRect:visible first:&firstRow last:&lastRow];
    const bool inView = group >= 0 && [view groupIndexForRow:firstRow] <= group && group <= [view groupIndexForRow:lastRow];
    note("estimated_place",
         "style=%ld place=%s group=%ld in_view=%d estimated_in_view=%d first_group=%ld last_group=%ld column=%.1f headers=%u headers_blank=%u padding=%u padding_blank=%u art_columns=%u art_columns_blank=%u real_headers=%u real_headers_marked=%u real_art=%u real_art_marked=%u real_badges=%u track_rows=%u track_rows_drawn=%u track_rows_decorated=%u",
         run->style, place, (long)group, inView ? 1 : 0, [view probeEstimatedGroupInView] ? 1 : 0, (long)[view groupIndexForRow:firstRow],
         (long)[view groupIndexForRow:lastRow], view.groupColumnWidth, look.headers, look.headersBlank, look.padding, look.paddingBlank, look.artColumns,
         look.artColumnsBlank, look.realHeaders, look.realHeadersMarked, look.realArt, look.realArtMarked, look.realBadges, look.trackRows, look.trackRowsDrawn,
         look.trackRowsDecorated);
}

std::string estimatedPngName(const EstimatedRunPtr &run, const char *what) {
    char name[96];
    snprintf(name, sizeof(name), "estimated-%lu-%s.png", (unsigned long)run->trial.index, what);
    return name;
}

void estimatedNextStyle(EstimatedRunPtr run);

void estimatedGoToPlace(EstimatedRunPtr run, bool above);

void estimatedAtPlace(EstimatedRunPtr run, bool above, NSInteger group) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        const char *place = estimatedPlaceName(above);
        estimatedNotePlace(run, view, place, group, estimatedLook(view));
        char what[48];
        snprintf(what, sizeof(what), "style%ld-%s", run->style, place);
        writeWindowPng(controller, estimatedPngName(run, what).c_str(), "estimated_png");
        flush(nullptr);
        auto cases = std::make_shared<std::vector<EstimatedClickCase>>(estimatedClickCases(view, group));
        estimatedRunClicks(run, cases, 0, place, [controller probeScrollY], ^{
            if (above) {
                estimatedGoToPlace(run, false);
            } else {
                estimatedNextStyle(run);
            }
        });
    });
}

// Above: the last estimated group before the window, at the top of the view, with what's real after it below that. Below:
// the first after it, in the middle of the view, with the window's end above it.
void estimatedGoToPlace(EstimatedRunPtr run, bool above) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        [view deselectAll];
        const NSInteger group = above ? (NSInteger)run->detected.location - 1 : (NSInteger)NSMaxRange(run->detected);
        const CGFloat top = estimatedGroupTop(view, group);
        const CGFloat target = above ? top - kEstimatedLeadPt : top - NSHeight(view.visibleRect) / 2;
        [controller probeScrollBy:target - [controller probeScrollY]];
        estimatedStartStep(run, view);
        estimatedWaitForStep(run, ^{
            estimatedAtPlace(run, above, group);
        });
    });
}

// Each is a plain setting through the config overlay, as a shot's is, with what's held and K as they are.
void estimatedApplyStyle(EstimatedRunPtr run, long style, dispatch_block_t done) {
    run->style = style;
    writeShotSettings(@{}, @{@"header_display_style" : @(style)});
    const LayoutMark mark = markLayoutStart();
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    waitForShotLayout(mark, [run, done](bool settled) {
        estimatedStep(run, ^{
            if (settled) {
                done();
            } else {
                endEstimated(run, "layout_timeout");
            }
        });
    });
}

void estimatedRelease(EstimatedRunPtr run);

void estimatedNextStyle(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        if (run->nextStyle >= run->styles.size()) {
            estimatedRelease(run);
            return;
        }
        estimatedApplyStyle(run, run->styles[run->nextStyle++], ^{
            estimatedGoToPlace(run, true);
        });
    });
}

// How far below the top of the view each of these tracks is, whichever rows it has. Those it can't find aren't compared.
// The view's top is the same pixel either side of a correction, or these all move. The knob trial's too.
std::vector<double> windowRowsBelowTop(SimPlaylistController *controller, NSRange tracks) {
    SimPlaylistView *view = controller.playlistView;
    const double scrollY = [controller probeScrollY];
    std::vector<double> rows;
    rows.reserve(tracks.length);
    for (NSUInteger i = tracks.location; i < NSMaxRange(tracks); i++) {
        const NSInteger row = [view rowForPlaylistIndex:(NSInteger)i];
        rows.push_back(row < 0 ? NAN : [view yOffsetForRow:row] - scrollY);
    }
    return rows;
}

std::vector<double> estimatedWindowRows(const EstimatedRunPtr &run, SimPlaylistController *controller) {
    return windowRowsBelowTop(controller, run->windowTracks);
}

// The correction has landed, and the press from before it comes up.
void estimatedAfterCorrection(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        const NSInteger rowAtRelease = [view rowForPlaylistIndex:run->pressTrack];
        if (run->pressTrack >= 0) {
            [view mouseUp:estimatedMouseEvent(run, view, NSEventTypeLeftMouseUp, run->pressInWindow, 0)];
        }
        afterMs(kEstimatedHopMs, ^{
            estimatedStep(run, ^{
                SimPlaylistController *settling = g_controller;
                if (!settling) {
                    endEstimated(run, "no_panel");
                    return;
                }
                SimPlaylistView *settled = settling.playlistView;
                NSIndexSet *selected = settled.selectedIndices;
                note("estimated_straddle", "track=%ld row_at_press=%ld row_at_release=%ld selected=%lu first=%ld last=%ld host_same=%d",
                     (long)run->pressTrack, (long)run->pressRow, (long)rowAtRelease, (unsigned long)selected.count,
                     selected.count ? (long)selected.firstIndex : -1L, selected.count ? (long)selected.lastIndex : -1L,
                     hostSelectionIsView(settled) ? 1 : 0);
                [settled deselectAll];
                estimatedStartStep(run, settled);
                estimatedWaitForStep(run, ^{
                    estimatedStep(run, ^{
                        SimPlaylistController *last = g_controller;
                        if (!last) {
                            endEstimated(run, "no_panel");
                            return;
                        }
                        NSInteger topAfter = -1;
                        double offsetAfter = 0;
                        [last probeAnchorIndex:&topAfter offset:&offsetAfter];
                        const std::vector<double> rowsAfter = estimatedWindowRows(run, last);
                        unsigned moved = 0;
                        for (size_t i = 0; i < rowsAfter.size() && i < run->rowsBefore.size(); i++) {
                            if (!(fabs(rowsAfter[i] - run->rowsBefore[i]) < kAnchorHeldPt)) moved++;
                        }
                        const bool estimatedInView = [last.playlistView probeEstimatedGroupInView];
                        writeWindowPng(last, estimatedPngName(run, "after").c_str(), "estimated_png");
                        endEstimated(run, "ok", (long)topAfter, offsetAfter, moved, estimatedInView);
                    });
                });
            });
        });
    });
}

void estimatedWaitForCorrection(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        if (g_completions.load(std::memory_order_relaxed) != run->completionsAtRelease) {
            estimatedStartStep(run, g_controller.playlistView);
            estimatedWaitForStep(run, ^{
                estimatedAfterCorrection(run);
            });
        } else if (nowNs() - run->stepNs >= kTrialTimeoutNs) {
            endEstimated(run, "no_correction");
        } else {
            afterMs(kEstimatedPollMs, ^{
                estimatedWaitForCorrection(run);
            });
        }
    });
}

// A press on a track in a multi-selection, with the mouse down over what comes next. So the trial's one click across a
// correction, as nothing else can have one come at a known moment.
void estimatedPressAndLetGo(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        const NSRect visible = view.visibleRect;
        const NSInteger first = run->landedTop;
        const CGFloat trackX = view.groupColumnWidth + kEstimatedTrackX;
        const auto midOf = [&](NSInteger track) { return NSMakePoint(trackX, NSMidY([view rectForRow:[view rowForPlaylistIndex:track]])); };
        if (first >= 0 && first + 2 < view.itemCount && NSPointInRect(midOf(first), visible) && NSPointInRect(midOf(first + 2), visible)) {
            estimatedClick(run, view, midOf(first), 0);
            estimatedClick(run, view, midOf(first + 2), NSEventModifierFlagShift);
            run->pressTrack = first + 1;
            run->pressRow = [view rowForPlaylistIndex:run->pressTrack];
            run->pressInWindow = [view convertPoint:midOf(run->pressTrack) toView:nil];
            [view mouseDown:estimatedMouseEvent(run, view, NSEventTypeLeftMouseDown, run->pressInWindow, 0)];
        }
        run->completionsAtRelease = g_completions.load(std::memory_order_relaxed);
        run->stepNs = nowNs();
        g_detectionHold.release();
        estimatedWaitForCorrection(run);
    });
}

// Back where it landed, at the first style, as it was before any of this.
void estimatedRelease(EstimatedRunPtr run) {
    estimatedApplyStyle(run, run->styles.front(), ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        [view deselectAll];
        [controller probeScrollToPlaylistIndex:run->landedTop offset:run->landedOffset];
        estimatedStartStep(run, view);
        estimatedWaitForStep(run, ^{
            estimatedStep(run, ^{
                SimPlaylistController *panel = g_controller;
                if (!panel) {
                    endEstimated(run, "no_panel");
                    return;
                }
                [panel probeAnchorIndex:&run->topBefore offset:&run->offsetBefore];
                run->rowsBefore = estimatedWindowRows(run, panel);
                writeWindowPng(panel, estimatedPngName(run, "before").c_str(), "estimated_png");
                flush(nullptr);
                afterMs(kEstimatedHopMs, ^{
                    estimatedPressAndLetGo(run);
                });
            });
        });
    });
}

// A click on a real group's band and art column first: what shows a group click can be seen at all. A window's first real
// group is as good as any, and a click finds its row whether that's in view or not.
void estimatedControlClicks(EstimatedRunPtr run, dispatch_block_t done) {
    SimPlaylistController *controller = g_controller;
    SimPlaylistView *view = controller.playlistView;
    auto cases = std::make_shared<std::vector<EstimatedClickCase>>();
    const CGFloat column = view.groupColumnWidth;
    const NSInteger group = (NSInteger)run->detected.location;
    const NSInteger headerRow = [view rowForGroupHeader:group];
    const NSRange tracks = estimatedTracksOfGroup(view, group);
    const NSInteger first = (NSInteger)tracks.location;
    const NSInteger last = (NSInteger)NSMaxRange(tracks) - 1;
    const NSPoint band = NSMakePoint(column + kEstimatedTrackX, NSMidY([view rectForRow:headerRow]));
    cases->push_back(EstimatedClickCase{"control_band", "plain", band, 0, band, false, first, last, group});
    if (column > 0) {
        const NSPoint art = NSMakePoint(column / 2, NSMidY([view rectForRow:[view rowForPlaylistIndex:first]]));
        cases->push_back(EstimatedClickCase{"control_art", "plain", art, 0, art, false, first, last, group});
    }
    estimatedRunClicks(run, cases, 0, "landed", [controller probeScrollY], done);
}

// With the worker held and the window up. In a quit_held plan that's all it asked for.
void estimatedAtWindow(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endEstimated(run, "no_panel");
            return;
        }
        if ([run->trial.spec[@"quit_held"] isEqual:@YES]) {
            run->finished = true;
            SPL_MARK(quit_requested, 0);
            note("trial_end", "index=%lu kind=estimated status=quit_requested elapsed_ms=%llu held=%d", (unsigned long)run->trial.index,
                 (nowNs() - run->trial.startNs) / NSEC_PER_MSEC, g_detectionHold.workerIsHeld() ? 1 : 0);
            noteCensus();
            note("plan_done", "trials=%lu then=quit", (unsigned long)g_trials.count);
            flush(nullptr);
            [NSApp terminate:nil];
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        [controller probeAnchorIndex:&run->landedTop offset:&run->landedOffset];
        run->detected = view.detectedGroupRange;
        const NSUInteger groups = view.groupStarts.count;
        if (run->detected.location == 0 || NSMaxRange(run->detected) >= groups) {
            note("trial_error", "index=%lu reason=nothing_estimated_on_both_sides", (unsigned long)run->trial.index);
            endEstimated(run, "error");
            return;
        }
        const NSRange firstReal = estimatedTracksOfGroup(view, (NSInteger)run->detected.location);
        const NSRange lastReal = estimatedTracksOfGroup(view, (NSInteger)NSMaxRange(run->detected) - 1);
        run->windowTracks = NSMakeRange(firstReal.location, NSMaxRange(lastReal) - firstReal.location);
        note("estimated_landed", "top=%ld offset=%.2f groups=%lu detected_first=%lu detected_end=%lu window_tracks=%lu estimated_k=%lu column=%.1f decorated=%d",
             (long)run->landedTop, run->landedOffset, (unsigned long)groups, (unsigned long)run->detected.location,
             (unsigned long)NSMaxRange(run->detected), (unsigned long)run->windowTracks.length,
             (unsigned long)estimatedTracksOfGroup(view, 0).length, view.groupColumnWidth, view.decorationsEnabled ? 1 : 0);
        estimatedNotePlace(run, view, "landed", -1, estimatedLook(view));
        estimatedControlClicks(run, ^{
            estimatedNextStyle(run);
        });
    });
}

void estimatedWaitForWindow(EstimatedRunPtr run) {
    estimatedStep(run, ^{
        const uint64_t now = nowNs();
        const uint64_t rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed) - run->rebuildsAtOpen;
        SimPlaylistController *controller = g_controller;
        if (rebuilds > 0 && g_detectionHold.workerIsHeld() && controller) {
            estimatedStartStep(run, controller.playlistView);
            estimatedWaitForStep(run, ^{
                estimatedAtWindow(run);
            });
        } else if (now - run->trial.startNs >= kTrialTimeoutNs) {
            note("trial_error", "index=%lu reason=no_worker_at_the_hold", (unsigned long)run->trial.index);
            endEstimated(run, "error");
        } else {
            afterMs(kEstimatedPollMs, ^{
                estimatedWaitForWindow(run);
            });
        }
    });
}

void estimatedOpen(EstimatedRunPtr run) {
    g_detectionHold.arm();
    g_estimatedSpy = EstimatedSpy();
    g_estimatedSpy.on = true;
    run->rebuildsAtOpen = g_rebuildsBegun.load(std::memory_order_relaxed);
    run->trial.completionsAtStart = g_completions.load(std::memory_order_relaxed);
    run->trial.drawsAtStart = g_drawCount;
    run->trial.startNs = nowNs();
    SPL_MARK(switch_req);
    playlist_manager::get()->set_active_playlist(run->trial.target);
    SPL_MARK(switch_ret);
    estimatedWaitForWindow(run);
}

void startEstimated(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<EstimatedRun>();
    run->trial.index = index;
    run->trial.spec = spec;
    run->next = next;
    run->trial.target = resolvePlaylist(spec, &run->trial.resolvedBy);
    if (run->trial.target == SIZE_MAX || run->trial.target == playlist_manager::get()->get_active_playlist()) {
        // Already active would open nothing, so no window.
        note("trial_error", "index=%lu reason=%s label=%s", (unsigned long)index, run->trial.target == SIZE_MAX ? "playlist_not_found" : "already_active",
             tokenField(spec, @"label").c_str());
        next();
        return;
    }
    id styles = spec[@"styles"];
    if ([styles isKindOfClass:[NSArray class]]) {
        for (id style in (NSArray *)styles) {
            if ([style isKindOfClass:[NSNumber class]]) run->styles.push_back([(NSNumber *)style longValue]);
        }
    }
    if (run->styles.empty()) run->styles.push_back(0);
    readSavedAnchor(run->trial.target, &run->trial.anchorIndex, &run->trial.anchorOffset);

    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    run->trial.startNs = nowNs();
    writeTrialBegin(run->trial, run->trial.startNs, load);

    // Before it opens: what's up now changes, and what's opened lands in it.
    configOverlay().setOn(true);
    id settings = spec[@"settings"];
    if ([settings isKindOfClass:[NSDictionary class]]) writeShotSettings(@{}, settings);
    estimatedApplyStyle(run, run->styles.front(), ^{
        estimatedOpen(run);
    });
}

void runEstimatedTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        // A crash at quit here has to be detection's, as in the in-flight trial.
        waitForLoadsBack(nowNs(), ^{
            waitForRechecksBack(nowNs(), ^{
                try {
                    startEstimated(index, spec, next);
                } catch (const std::exception &e) {
                    note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                    next();
                }
            });
        });
    });
}

// --- Trial kind "knob": a correction that comes back while the scroller's knob is held waits for its release (S23). ---
//
// docs/OPEN_PATH_PROBE.md, "Knob held". A real NSScroller drag can't be made without bringing the sandbox window to the front
// and taking the mouse, so the controller's knob test is told the knob is held (-probeSetKnobHeld:), and let go of the way
// NSScrollViewDidEndLiveScrollNotification lets go of it. What this tries is the session's half: what it holds back while
// the knob is held, and what it takes at the release. As in the estimated trial, the window goes up with detection's worker
// held; then the knob is held and the worker let go, so the correction comes back while it's held. It looks at what's on
// screen while held, lets go, and looks again. Not a timing trial: the report judges.

constexpr int64_t kKnobPollMs = 50;
// How long it stays held once the answer waits, with a draw asked for at the start: what would land while held has had
// its turns on main.
constexpr int64_t kKnobHeldOnMs = 500;

struct KnobRun {
    TimedTrial trial;
    dispatch_block_t next = nil;
    uint64_t rebuildsAtOpen = 0;
    uint64_t drawsAtStep = 0;
    uint64_t stepNs = 0;
    unsigned stepTimeouts = 0;
    NSRange detected = NSMakeRange(0, 0);
    NSRange windowTracks = NSMakeRange(0, 0);
    NSInteger topBefore = -1;
    double offsetBefore = 0;
    std::vector<double> rowsBefore;  // of each track in the window, how far below the top of the view, as it's held
    uint64_t completionsAtHold = 0;
    uint64_t heldNs = 0;
    uint64_t waitingNs = 0;  // when the answer was first seen waiting
    bool held = false;
    bool finished = false;
};
using KnobRunPtr = std::shared_ptr<KnobRun>;

// What's on screen against what it was when the knob was held.
struct KnobLook {
    NSInteger top = -1;
    double offset = 0;
    unsigned moved = 0;         // of the window's tracks, those whose place below the view's top changed
    bool estimatedInView = false;
    bool windowUp = false;      // the groups detected are the window's still
    bool waiting = false;       // an answer waits for the knob
    uint64_t completions = 0;   // groups_complete since the knob was held
};

KnobLook knobLook(const KnobRunPtr &run, SimPlaylistController *controller) {
    KnobLook look;
    [controller probeAnchorIndex:&look.top offset:&look.offset];
    const std::vector<double> rows = windowRowsBelowTop(controller, run->windowTracks);
    for (size_t i = 0; i < rows.size() && i < run->rowsBefore.size(); i++) {
        if (!(fabs(rows[i] - run->rowsBefore[i]) < kAnchorHeldPt)) look.moved++;
    }
    look.estimatedInView = [controller.playlistView probeEstimatedGroupInView];
    look.windowUp = NSEqualRanges(controller.playlistView.detectedGroupRange, run->detected);
    look.waiting = [controller probeKnobWaiting];
    look.completions = g_completions.load(std::memory_order_relaxed) - run->completionsAtHold;
    return look;
}

void noteKnobLook(const char *when, uint64_t t, const KnobLook &look) {
    noteAt("knob_look", t, "when=%s top=%ld offset=%.2f moved=%u estimated_in_view=%d window_up=%d waiting=%d completions=%llu", when,
           (long)look.top, look.offset, look.moved, look.estimatedInView ? 1 : 0, look.windowUp ? 1 : 0, look.waiting ? 1 : 0,
           look.completions);
}

void endKnob(const KnobRunPtr &run, const char *status) {
    if (run->finished) return;
    run->finished = true;
    g_detectionHold.release();
    SimPlaylistController *controller = g_controller;
    // Never left held for what comes next: what waits is taken, as at a live scroll's end.
    if (run->held && controller) [controller probeSetKnobHeld:NO];
    run->held = false;
    const uint64_t endNs = nowNs();
    NSInteger seed = 0;
    const bool anchorOk = !integerField(run->trial.spec, @"anchor_seed", &seed) || seed == run->trial.anchorIndex;
    const bool activeOk = run->trial.target == playlist_manager::get()->get_active_playlist();
    flush(nullptr);
    noteAt("trial_end", endNs,
           "index=%lu kind=knob status=%s elapsed_ms=%llu draws=%llu rebuilds=%llu completions=%llu art_pending=%lu ordered_front=%d active_ok=%d anchor_ok=%d anchor_index=%ld anchor_offset=%.2f step_timeouts=%u top_before=%ld offset_before=%.2f window_tracks=%zu waited_ms=%llu",
           (unsigned long)run->trial.index, status, (endNs - run->trial.startNs) / NSEC_PER_MSEC, g_drawCount - run->trial.drawsAtStart,
           g_rebuildsBegun.load(std::memory_order_relaxed) - run->rebuildsAtOpen,
           g_completions.load(std::memory_order_relaxed) - run->trial.completionsAtStart,
           (unsigned long)[[AlbumArtCache sharedCache] probePendingLoadCount], g_orderedFront ? 1 : 0, activeOk ? 1 : 0, anchorOk ? 1 : 0,
           (long)run->trial.anchorIndex, run->trial.anchorOffset, run->stepTimeouts, (long)run->topBefore, run->offsetBefore,
           run->rowsBefore.size(), run->waitingNs > run->heldNs ? (run->waitingNs - run->heldNs) / NSEC_PER_MSEC : 0);
    afterMs(kBetweenTrialsMs, run->next);
}

// As estimatedStep.
void knobStep(const KnobRunPtr &run, NS_NOESCAPE dispatch_block_t step) {
    if (run->finished) return;
    try {
        step();
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->trial.index, e.what());
        endKnob(run, "error");
    }
}

void knobStartStep(const KnobRunPtr &run, SimPlaylistView *view) {
    run->drawsAtStep = g_drawCount;
    run->stepNs = nowNs();
    [view setNeedsDisplay:YES];
}

// As the estimated trial's, with no provider to wait for.
void knobWaitForStep(KnobRunPtr run, dispatch_block_t done) {
    knobStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endKnob(run, "no_panel");
            return;
        }
        const uint64_t now = nowNs();
        EstimatedStepProgress progress;
        progress.draws = g_drawCount - run->drawsAtStep;
        progress.sinceLastDrawNs = progress.draws > 0 ? now - g_lastDrawNs : 0;
        progress.artPending = [[AlbumArtCache sharedCache] probePendingLoadCount] + ([controller probeArtPlanStale] ? 1 : 0);
        progress.artRedrawPending = artRedrawPending();
        if (isEstimatedStepSettled(progress)) {
            done();
        } else if (now - run->stepNs >= kEstimatedStepWaitNs) {
            run->stepTimeouts++;
            done();
        } else {
            afterMs(kKnobPollMs, ^{
                knobWaitForStep(run, done);
            });
        }
    });
}

// The release has settled: one more look, and the end.
void knobAfterRelease(KnobRunPtr run) {
    knobStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endKnob(run, "no_panel");
            return;
        }
        noteKnobLook("settled", nowNs(), knobLook(run, controller));
        endKnob(run, "ok");
    });
}

// Held a while with the answer waiting: a look, then the knob let go, which takes the answer before it returns, and a look
// right after, in the same turn, before any draw.
void knobLetGo(KnobRunPtr run) {
    knobStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endKnob(run, "no_panel");
            return;
        }
        noteKnobLook("held", nowNs(), knobLook(run, controller));
        const uint64_t releaseNs = nowNs();
        [controller probeSetKnobHeld:NO];
        run->held = false;
        const KnobLook released = knobLook(run, controller);
        noteAt("knob_released", releaseNs, "waited_ms=%llu", (releaseNs - run->waitingNs) / NSEC_PER_MSEC);
        noteKnobLook("released", nowNs(), released);
        knobStartStep(run, controller.playlistView);
        knobWaitForStep(run, ^{
            knobAfterRelease(run);
        });
    });
}

// The worker has been let go with the knob held: its answer comes back to wait, or lands, which is the failure this is for.
void knobWaitForAnswer(KnobRunPtr run) {
    knobStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endKnob(run, "no_panel");
            return;
        }
        const bool waiting = [controller probeKnobWaiting];
        const bool landed = g_completions.load(std::memory_order_relaxed) != run->completionsAtHold;
        if (waiting || landed) {
            run->waitingNs = nowNs();
            // A draw while held, so a commit that shouldn't have happened would show in one.
            [controller.playlistView setNeedsDisplay:YES];
            afterMs(kKnobHeldOnMs, ^{
                knobLetGo(run);
            });
        } else if (nowNs() - run->heldNs >= kTrialTimeoutNs) {
            endKnob(run, "no_answer");
        } else {
            afterMs(kKnobPollMs, ^{
                knobWaitForAnswer(run);
            });
        }
    });
}

// The window is up and settled, with the worker held: what it's at, then the knob held and the worker let go.
void knobAtWindow(KnobRunPtr run) {
    knobStep(run, ^{
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            endKnob(run, "no_panel");
            return;
        }
        SimPlaylistView *view = controller.playlistView;
        [controller probeAnchorIndex:&run->topBefore offset:&run->offsetBefore];
        run->detected = view.detectedGroupRange;
        const NSUInteger groups = view.groupStarts.count;
        if (run->detected.length == 0 || (run->detected.location == 0 && NSMaxRange(run->detected) >= groups)) {
            note("trial_error", "index=%lu reason=nothing_estimated", (unsigned long)run->trial.index);
            endKnob(run, "error");
            return;
        }
        const NSRange firstReal = estimatedTracksOfGroup(view, (NSInteger)run->detected.location);
        const NSRange lastReal = estimatedTracksOfGroup(view, (NSInteger)NSMaxRange(run->detected) - 1);
        run->windowTracks = NSMakeRange(firstReal.location, NSMaxRange(lastReal) - firstReal.location);
        run->rowsBefore = windowRowsBelowTop(controller, run->windowTracks);
        note("knob_landed", "top=%ld offset=%.2f groups=%lu detected_first=%lu detected_end=%lu window_tracks=%lu estimated_k=%lu",
             (long)run->topBefore, run->offsetBefore, (unsigned long)groups, (unsigned long)run->detected.location,
             (unsigned long)NSMaxRange(run->detected), (unsigned long)run->windowTracks.length,
             (unsigned long)estimatedTracksOfGroup(view, 0).length);
        run->completionsAtHold = g_completions.load(std::memory_order_relaxed);
        [controller probeSetKnobHeld:YES];
        run->held = true;
        run->heldNs = nowNs();
        noteAt("knob_held", run->heldNs, "top=%ld offset=%.2f", (long)run->topBefore, run->offsetBefore);
        flush(nullptr);
        g_detectionHold.release();
        knobWaitForAnswer(run);
    });
}

void knobWaitForWindow(KnobRunPtr run) {
    knobStep(run, ^{
        const uint64_t rebuilds = g_rebuildsBegun.load(std::memory_order_relaxed) - run->rebuildsAtOpen;
        SimPlaylistController *controller = g_controller;
        if (rebuilds > 0 && g_detectionHold.workerIsHeld() && controller) {
            knobStartStep(run, controller.playlistView);
            knobWaitForStep(run, ^{
                knobAtWindow(run);
            });
        } else if (nowNs() - run->trial.startNs >= kTrialTimeoutNs) {
            note("trial_error", "index=%lu reason=no_worker_at_the_hold", (unsigned long)run->trial.index);
            endKnob(run, "error");
        } else {
            afterMs(kKnobPollMs, ^{
                knobWaitForWindow(run);
            });
        }
    });
}

void startKnob(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<KnobRun>();
    run->trial.index = index;
    run->trial.spec = spec;
    run->next = next;
    run->trial.target = resolvePlaylist(spec, &run->trial.resolvedBy);
    if (run->trial.target == SIZE_MAX || run->trial.target == playlist_manager::get()->get_active_playlist()) {
        // Already active would open nothing, so no window.
        note("trial_error", "index=%lu reason=%s label=%s", (unsigned long)index, run->trial.target == SIZE_MAX ? "playlist_not_found" : "already_active",
             tokenField(spec, @"label").c_str());
        next();
        return;
    }
    readSavedAnchor(run->trial.target, &run->trial.anchorIndex, &run->trial.anchorOffset);
    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    run->trial.startNs = nowNs();
    writeTrialBegin(run->trial, run->trial.startNs, load);

    g_detectionHold.arm();
    run->rebuildsAtOpen = g_rebuildsBegun.load(std::memory_order_relaxed);
    run->trial.completionsAtStart = g_completions.load(std::memory_order_relaxed);
    run->trial.drawsAtStart = g_drawCount;
    SPL_MARK(switch_req);
    playlist_manager::get()->set_active_playlist(run->trial.target);
    SPL_MARK(switch_ret);
    knobWaitForWindow(run);
}

void runKnobTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        waitForLoadsBack(nowNs(), ^{
            waitForRechecksBack(nowNs(), ^{
                try {
                    startKnob(index, spec, next);
                } catch (const std::exception &e) {
                    note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                    next();
                }
            });
        });
    });
}

// --- Trial kind "listops": list operations through the panel's own entry points, compared label to label (BT3). ---
//
// docs/OPEN_PATH_PROBE.md, "List operations". No list operation, drag build or drop had been measured in the app, and the
// reference shots see none of them. So three scratch playlists are made in the run copy from the 10k fixture's first
// tracks' handles: A (40 tracks), B (the 20 after them) and C (A's tracks again), and A is made active. C is filled from
// A again just before the tabs step, as A has been edited by then (BT3f). Each step goes through what a hand reaches:
// clicks and keys as real NSEvents to the view's own mouseDown:, mouseUp:, keyDown: and, with the view first responder,
// performKeyEquivalent:; drags through the drag start -mouseDragged: builds (-probeBeginDrag:), with no session, dropped
// through the view's NSDraggingDestination methods with a hand-made NSDraggingInfo. A host call stands for what isn't the
// panel's: a tab clicked, a tab moved, an edit from elsewhere, a playlist removed.
//
// Once a step has settled (ListopsSettle: looks on the main queue until no note waits for its flush and nothing of the
// panel's is out, with no timeout), "# listops_step" says what the host and the view hold: per scratch playlist its count,
// an order hash over its tracks' locations, a hash of its selection's runs, its focus, undo and redo; the queue's count;
// the view's count, selection and focus; how many cross-playlist Moves read their insert back and found the tracks, or
// didn't (move_readback). "# listops_console" is each SimPlaylist line the step printed on main, with no path, and none
// printed inside an SPL_CONSOLE_ASIDE(), and "# listops_drag" what each drag start built. Nothing in them is a time, so
// two labels compare field for field (probe_report.py --compare). A step the probe can't drive does nothing and says
// driven=0 and why. A step that doesn't settle in kTrialTimeoutNs, or the Finder-open policy acting, is a trial error.
//
// On every way out the playlist active before is made active again, the three are removed and the queue cleared. Not a
// timing trial: its notes go straight to the file. No media file is touched, and the guard keeps playback off.

constexpr size_t kListopsTracksA = 40;
constexpr size_t kListopsTracksB = 20;
constexpr size_t kListopsLocations = 3;
constexpr int64_t kListopsPollMs = 5;
const char *const kListopsNames[3] = {"spl listops A", "spl listops B", "spl listops C"};
const char kListopsPrefixes[3] = {'a', 'b', 'c'};
enum ListopsList : int { listopsA = 0, listopsB = 1, listopsC = 2 };
// foobar2000's own drag type for a list of [path, subsong] pairs, as the album list writes it.
NSString *const kListopsLocationsType = @"com.foobar2000.locations";

// SimPlaylist's lines while a step runs, as the record keeps them. Only main's are taken, which is where every list
// operation prints, so a worker's line can't land in one label's step and not another's. Nor one printed inside an
// SPL_CONSOLE_ASIDE() (BT3f): a timer's, the background builder's, a background write's failure, a notification from
// outside, a draw. Those come when they come, not when a step does, so they'd make two runs of one build differ. Main
// thread only past the check.
std::atomic<bool> g_consoleTaking{false};
std::vector<std::string> g_consoleLines;
int g_consoleAside = 0;  // main thread: SPL_CONSOLE_ASIDE()'s open scopes

void noteConsoleLine(const char *message, size_t length) {
    if (!g_consoleTaking.load(std::memory_order_acquire) || !pthread_main_np() || g_consoleAside > 0) return;
    std::string line = listopsConsoleLine(message, length);
    if (!line.empty()) g_consoleLines.push_back(std::move(line));
}

// console::print asks every receiver at once, on the thread that prints. In the chain only in an armed probe build, from
// the constructor, and it keeps nothing unless a step is running.
class probe_console_receiver : public console_receiver {
public:
    void print(const char *message, t_size length) override { noteConsoleLine(message, length); }
};

}  // namespace

namespace spl_probe {

// A scope opens and closes on one thread, so counting only on main keeps the count right.
void consoleAsideEnter() {
    if (pthread_main_np()) g_consoleAside++;
}

void consoleAsideLeave() {
    if (pthread_main_np()) g_consoleAside--;
}

}  // namespace spl_probe

// What a drop reads of a drag, for the drops the list-operations trial drives: a source, a point in the window and a
// pasteboard of the trial's own. Nothing reads the rest.
@interface SplListopsDraggingInfo : NSObject <NSDraggingInfo>
@property (nonatomic) NSPoint location;
@property (nonatomic, strong) NSPasteboard *pasteboard;
@property (nonatomic, weak) id source;
@property (nonatomic, weak) NSWindow *window;
@end

@implementation SplListopsDraggingInfo
@synthesize draggingFormation = _draggingFormation;
@synthesize animatesToDestination = _animatesToDestination;
@synthesize numberOfValidItemsForDrop = _numberOfValidItemsForDrop;

- (NSWindow *)draggingDestinationWindow {
    return _window;
}
- (NSDragOperation)draggingSourceOperationMask {
    return NSDragOperationCopy | NSDragOperationMove;
}
- (NSPoint)draggingLocation {
    return _location;
}
- (NSPoint)draggedImageLocation {
    return _location;
}
- (NSPasteboard *)draggingPasteboard {
    return _pasteboard;
}
- (id)draggingSource {
    return _source;
}
- (NSInteger)draggingSequenceNumber {
    return 1;
}
- (void)slideDraggedImageTo:(NSPoint)screenPoint {
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
- (NSImage *)draggedImage {
    return nil;
}
- (NSArray<NSString *> *)namesOfPromisedFilesDroppedAtDestination:(NSURL *)dropDestination {
    return nil;
}
#pragma clang diagnostic pop
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)enumOpts
                                  forView:(NSView *)view
                                  classes:(NSArray<Class> *)classArray
                            searchOptions:(NSDictionary<NSPasteboardReadingOptionKey, id> *)searchOptions
                               usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {
}
- (NSSpringLoadingHighlight)springLoadingHighlight {
    return NSSpringLoadingHighlightNone;
}
- (void)resetSpringLoading {
}
@end

namespace {

using namespace spl_probe;

struct ListopsRun;

struct ListopsStep {
    const char *name;
    // Empty once it has done what it does, or why it couldn't, and then it has done nothing.
    std::function<std::string(ListopsRun &, SimPlaylistView *)> run;
};

struct ListopsRun {
    TimedTrial trial;
    dispatch_block_t next = nil;
    std::vector<ListopsStep> steps;
    size_t step = 0;
    GUID lists[3] = {};
    bool made[3] = {false, false, false};
    GUID start = {};
    bool hasStart = false;
    metadb_handle_list tracks;  // the fixture's first kListopsTracksA + kListopsTracksB
    NSResponder *responderBefore = nil;
    bool responderTaken = false;
    SimPlaylistDragStart *dragStart = nil;  // a probe drag is installed while this is set
    NSInteger eventNumber = 0;
    std::string why;
    const char *op = "-";  // what the view said a drop in this step would do
    unsigned driven = 0;
    unsigned notDriven = 0;
    unsigned noted = 0;
    uint64_t stepNs = 0;
    uint64_t finderActsAtStep = 0;
    uint64_t readbacksFoundAtStep = 0;
    uint64_t readbacksMissingAtStep = 0;
    ListopsSettle settle;
    bool finished = false;
};
using ListopsRunPtr = std::shared_ptr<ListopsRun>;

// Where a scratch playlist is now, by its GUID: tabs move. SIZE_MAX once it's gone, or before it was made.
size_t listopsIndexOf(const ListopsRun &run, int list) {
    playlist_manager_v5::ptr manager;
    if (!run.made[list] || !playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    return manager->find_playlist_by_guid(run.lists[list]);
}

size_t listopsStartIndex(const ListopsRun &run) {
    playlist_manager_v5::ptr manager;
    if (!run.hasStart || !playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    return manager->find_playlist_by_guid(run.start);
}

// What a tab click does: the host makes it active, and the panel hears of it.
std::string listopsActivate(const ListopsRun &run, int list) {
    const size_t at = listopsIndexOf(run, list);
    if (at == SIZE_MAX) return "no_playlist";
    playlist_manager::get()->set_active_playlist(at);
    return "";
}

NSEvent *listopsMouseEvent(ListopsRun &run, SimPlaylistView *view, NSEventType type, NSPoint inWindow, NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type
                              location:inWindow
                         modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:view.window.windowNumber
                               context:nil
                           eventNumber:++run.eventNumber
                            clickCount:1
                              pressure:1.0];
}

NSEvent *listopsKeyEvent(SimPlaylistView *view, NSString *characters, unsigned short keyCode, NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:NSProcessInfo.processInfo.systemUptime
                        windowNumber:view.window.windowNumber
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

// A point in the window on the row of the track at this index, past the art column, as the estimated trial clicks: its
// middle for a click, near its top edge for a drop, which then goes before it.
std::string listopsTrackPoint(SimPlaylistView *view, NSInteger playlistIndex, bool top, NSPoint *outInWindow) {
    if (!view.window) return "no_window";
    if (playlistIndex < 0 || playlistIndex >= view.itemCount) return "no_row";
    const NSInteger row = [view rowForPlaylistIndex:playlistIndex];
    if (row < 0) return "no_row";
    const NSRect rect = [view rectForRow:row];
    const NSPoint point = NSMakePoint(view.groupColumnWidth + kEstimatedTrackX, top ? NSMinY(rect) + 2 : NSMidY(rect));
    *outInWindow = [view convertPoint:point toView:nil];
    return "";
}

// A click on a track's row, as real NSEvents through the view's own mouseDown: and mouseUp:. Not through the window,
// which would bring it to the front.
std::string listopsClick(ListopsRun &run, SimPlaylistView *view, NSInteger playlistIndex, NSEventModifierFlags flags) {
    NSPoint inWindow = NSZeroPoint;
    const std::string why = listopsTrackPoint(view, playlistIndex, false, &inWindow);
    if (!why.empty()) return why;
    [view mouseDown:listopsMouseEvent(run, view, NSEventTypeLeftMouseDown, inWindow, flags)];
    [view mouseUp:listopsMouseEvent(run, view, NSEventTypeLeftMouseUp, inWindow, flags)];
    return "";
}

// A plain click on the first and a shift-click on the last. Both rows are checked first, so it's both or neither.
std::string listopsSelectRange(ListopsRun &run, SimPlaylistView *view, NSInteger first, NSInteger last) {
    NSPoint unused = NSZeroPoint;
    std::string why = listopsTrackPoint(view, first, false, &unused);
    if (why.empty()) why = listopsTrackPoint(view, last, false, &unused);
    if (!why.empty()) return why;
    listopsClick(run, view, first, 0);
    return listopsClick(run, view, last, NSEventModifierFlagShift);
}

std::string listopsSelectEach(ListopsRun &run, SimPlaylistView *view, std::initializer_list<NSInteger> indices) {
    NSPoint unused = NSZeroPoint;
    for (NSInteger index : indices) {
        const std::string why = listopsTrackPoint(view, index, false, &unused);
        if (!why.empty()) return why;
    }
    bool first = true;
    for (NSInteger index : indices) {
        listopsClick(run, view, index, first ? 0 : NSEventModifierFlagCommand);
        first = false;
    }
    return "";
}

// A key through the view's own keyDown:, as the window would send it with the view first responder.
std::string listopsKey(SimPlaylistView *view, NSString *characters, unsigned short keyCode) {
    if (!view.window) return "no_window";
    [view keyDown:listopsKeyEvent(view, characters, keyCode, 0)];
    return "";
}

// Cmd+Z or Cmd+Shift+Z through performKeyEquivalent:, which takes it only from the window's first responder. Whatever
// held that before goes back at the end.
std::string listopsUndo(ListopsRun &run, SimPlaylistView *view, bool redo) {
    NSWindow *window = view.window;
    if (!window) return "no_window";
    if (!run.responderTaken) {
        run.responderBefore = window.firstResponder;
        run.responderTaken = true;
    }
    if (window.firstResponder != view) [window makeFirstResponder:view];
    if (window.firstResponder != view) return "not_first_responder";
    NSEvent *event = listopsKeyEvent(view, redo ? @"Z" : @"z", 6, NSEventModifierFlagCommand | (redo ? NSEventModifierFlagShift : 0));
    return [view performKeyEquivalent:event] ? "" : "key_not_taken";
}

// The keys of a payload, each with what it holds: number, string, array<...> of what's in it, or the class.
const char *listopsTypeName(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return "number";
    if ([value isKindOfClass:[NSString class]]) return "string";
    if ([value isKindOfClass:[NSDictionary class]]) return "dictionary";
    if ([value isKindOfClass:[NSArray class]]) return "array";
    return "other";
}

std::string listopsKeyTypes(NSDictionary *payload) {
    std::string out;
    for (NSString *key in [payload.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (![key isKindOfClass:[NSString class]]) return "bad_key";
        id value = payload[key];
        std::string type = listopsTypeName(value);
        if ([value isKindOfClass:[NSArray class]]) {
            std::set<std::string> inside;
            for (id item in (NSArray *)value) inside.insert(listopsTypeName(item));
            type += "<";
            for (const std::string &name : inside) type += (type.back() == '<' ? "" : "|") + name;
            type += ">";
        }
        if (!out.empty()) out += ",";
        out += (key.UTF8String ?: "-") + std::string(":") + type;
    }
    return out.empty() ? "empty" : out;
}

// The internal data a drag carries for other readers, from its one pasteboard writer: what a drop with no capture reads.
NSData *listopsInternalData(SimPlaylistDragStart *start) {
    id first = start.firstItem;
    if ([first isKindOfClass:[SimPlaylistDragItem class]]) return ((SimPlaylistDragItem *)first).internalData;
    if ([first isKindOfClass:[NSPasteboardItem class]]) return [(NSPasteboardItem *)first dataForType:SimPlaylistPasteboardType];
    return nil;
}

// What a drag start built, with no path: its writers, the first one's kind, the internal data by key and type and whether
// it reads back as the payload, and whether the payload names the playlist on screen by the host's number for it and the
// indices it was given.
void listopsNoteDrag(const ListopsRun &run, NSIndexSet *indices, SimPlaylistDragStart *start) {
    unsigned long urls = 0, promises = 0, others = 0;
    for (id writer in start.fileWriters) {
        if ([writer isKindOfClass:[NSURL class]]) {
            urls++;
        } else if ([writer isKindOfClass:[SimPlaylistDragItem class]]) {
            promises++;
        } else {
            others++;
        }
    }
    id first = start.firstItem;
    const char *firstKind = "none";
    if ([first isKindOfClass:[SimPlaylistDragItem class]]) {
        firstKind = ((SimPlaylistDragItem *)first).promisesFileURL ? "item_promise" : "item_url";
    } else if ([first isKindOfClass:[NSPasteboardItem class]]) {
        firstKind = "pasteboard_item";
    }
    NSData *internal = listopsInternalData(start);
    id unarchived = internal ? [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class],
                                                                                                   [NSNumber class], [NSString class], nil]
                                                                    fromData:internal
                                                                       error:nil]
                             : nil;
    NSDictionary *payload = start.dragData;
    const std::string types = [unarchived isKindOfClass:[NSDictionary class]] ? listopsKeyTypes(unarchived) : "none";
    const size_t active = playlist_manager::get()->get_active_playlist();
    id source = payload[@"sourcePlaylist"];
    const bool sourceSame = [source isKindOfClass:[NSNumber class]] && active != SIZE_MAX && [source integerValue] == (NSInteger)active;
    NSMutableArray<NSNumber *> *given = [NSMutableArray array];
    [indices enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *) {
        [given addObject:@(index)];
    }];
    id paths = payload[@"paths"];
    note("listops_drag",
         "index=%lu step=%lu name=%s tracks=%lu writers=%lu urls=%lu promises=%lu other=%lu promised=%d first=%s internal=%s internal_same=%d snapshot=%d source_same=%d indices_same=%d paths=%lu",
         (unsigned long)run.trial.index, (unsigned long)run.step, run.steps[run.step].name, (unsigned long)indices.count,
         (unsigned long)start.fileWriters.count, urls, promises, others, start.promised ? 1 : 0, firstKind, types.c_str(),
         [unarchived isEqual:payload] ? 1 : 0, start.snapshot ? 1 : 0, sourceSame ? 1 : 0, [payload[@"indices"] isEqual:given] ? 1 : 0,
         [paths isKindOfClass:[NSArray class]] ? (unsigned long)[(NSArray *)paths count] : 0UL);
    // The JL entity list on the drag's one item (W10), read back as another component's drop reads it, on its own line so
    // the record above compares field for field with a label from before it: n read back, against the tracks dragged and
    // the capture's tracks, place by place.
    const DragEntitiesBack back = readBackDragEntities(start.firstItem, start.snapshot);
    note("drag_entities", "index=%lu step=%lu name=%s n=%zu tracks=%lu captured=%zu same=%zu local=%d first=%s",
         (unsigned long)run.trial.index, (unsigned long)run.step, run.steps[run.step].name, back.read,
         (unsigned long)indices.count, back.captured, back.same, back.allLocal ? 1 : 0, back.first);
}

// A drag of what's selected in the view, begun as -mouseDragged: begins one, with no session.
std::string listopsBeginDrag(ListopsRun &run, SimPlaylistView *view) {
    if (run.dragStart) return "already_dragging";
    NSIndexSet *indices = [view.selectedIndices copy];
    SimPlaylistDragStart *start = [view probeBeginDrag:indices];
    if (!start) return "no_drag_start";
    run.dragStart = start;
    listopsNoteDrag(run, indices, start);
    return "";
}

void listopsEndDrag(ListopsRun &run, SimPlaylistView *view) {
    if (!run.dragStart) return;
    [view probeEndDrag];
    run.dragStart = nil;
}

const char *listopsOperationName(NSDragOperation operation) {
    if (operation == NSDragOperationMove) return "move";
    if (operation == NSDragOperationCopy) return "copy";
    if (operation == NSDragOperationNone) return "none";
    return "other";
}

// A drop as AppKit makes one on the view: entered, updated, prepare, perform and conclude, with a pasteboard of its own,
// released after.
BOOL listopsDeliverDrop(ListopsRun &run, SimPlaylistView *view, SplListopsDraggingInfo *info) {
    [view draggingEntered:info];
    run.op = listopsOperationName([view draggingUpdated:info]);
    BOOL taken = [view prepareForDragOperation:info] && [view performDragOperation:info];
    if (taken) [view concludeDragOperation:info];
    [info.pasteboard releaseGlobally];
    return taken;
}

// The drag under way dropped before the track at this index of the playlist on screen, with Option held or not, and
// the drag's end. Its pasteboard holds what a drag's does for another process: the internal data.
std::string listopsDrop(ListopsRun &run, SimPlaylistView *view, NSInteger before, bool option) {
    if (!run.dragStart) return "no_drag";
    NSPoint inWindow = NSZeroPoint;
    const std::string why = listopsTrackPoint(view, before, true, &inWindow);
    if (!why.empty()) {
        listopsEndDrag(run, view);
        return why;
    }
    SplListopsDraggingInfo *info = [[SplListopsDraggingInfo alloc] init];
    info.source = view;
    info.location = inWindow;
    info.window = view.window;
    info.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [info.pasteboard declareTypes:@[SimPlaylistPasteboardType] owner:nil];
    NSData *internal = listopsInternalData(run.dragStart);
    if (internal) [info.pasteboard setData:internal forType:SimPlaylistPasteboardType];
    [view probeSetOptionHeld:option];
    const BOOL taken = listopsDeliverDrop(run, view, info);
    listopsEndDrag(run, view);
    return taken ? "" : "drop_not_taken";
}

// What the album list drops: foobar2000 locations, here the fixture's first tracks', from no view of this process. The
// paths are only on the trial's own pasteboard, which goes when it's done.
std::string listopsLocationsDrop(ListopsRun &run, SimPlaylistView *view, NSInteger before) {
    NSPoint inWindow = NSZeroPoint;
    const std::string why = listopsTrackPoint(view, before, true, &inWindow);
    if (!why.empty()) return why;
    NSMutableArray *entries = [NSMutableArray array];
    for (size_t i = 0; i < kListopsLocations && i < run.tracks.get_count(); i++) {
        const playable_location &location = run.tracks[i]->get_location();
        NSString *path = [NSString stringWithUTF8String:location.get_path()];
        if (!path) return "no_path";
        [entries addObject:@[path, @(location.get_subsong())]];
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:entries format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data) return "no_locations";
    SplListopsDraggingInfo *info = [[SplListopsDraggingInfo alloc] init];
    info.location = inWindow;
    info.window = view.window;
    info.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [info.pasteboard declareTypes:@[kListopsLocationsType] owner:nil];
    [info.pasteboard setData:data forType:kListopsLocationsType];
    return listopsDeliverDrop(run, view, info) ? "" : "drop_not_taken";
}

// The tabs as they are, with C moved to just ahead of A.
std::string listopsMoveCAheadOfA(const ListopsRun &run) {
    auto manager = playlist_manager::get();
    const size_t a = listopsIndexOf(run, listopsA);
    const size_t c = listopsIndexOf(run, listopsC);
    const size_t count = manager->get_playlist_count();
    if (a >= count || c >= count) return "no_playlist";
    std::vector<size_t> order(count);
    std::iota(order.begin(), order.end(), 0);
    order.erase(order.begin() + (std::ptrdiff_t)c);
    order.insert(order.begin() + (std::ptrdiff_t)(c < a ? a - 1 : a), c);
    static_assert(sizeof(t_size) == sizeof(size_t), "the order is passed as t_size");
    return manager->reorder(order.data(), count) ? "" : "reorder_refused";
}

// C made to hold A's tracks as they are now, in their order, through the host as listopsMake filled it: no undo point,
// nothing selected. So when the tabs step captures, C has A's tracks at the indices it drags, which is the case it's for
// (M5): a source found by its number after the tab move would be C, and would pass a check of the tracks at those
// indices. A isn't touched, and stays the playlist on screen.
std::string listopsCSameAsA(const ListopsRun &run) {
    auto manager = playlist_manager::get();
    const size_t a = listopsIndexOf(run, listopsA);
    const size_t c = listopsIndexOf(run, listopsC);
    if (a == SIZE_MAX || c == SIZE_MAX) return "no_playlist";
    metadb_handle_list items;
    manager->playlist_get_all_items(a, items);
    manager->playlist_clear(c);
    manager->playlist_add_items(c, items, pfc::bit_array_false());
    return "";
}

// An edit from elsewhere: B's first track put at the top of A, through the host, with no undo point.
std::string listopsEditA(const ListopsRun &run) {
    const size_t a = listopsIndexOf(run, listopsA);
    if (a == SIZE_MAX || run.tracks.get_count() <= kListopsTracksA) return "no_playlist";
    playlist_manager::get()->playlist_insert_items(a, 0, pfc::list_single_ref_t<metadb_handle_ptr>(run.tracks[kListopsTracksA]),
                                                   pfc::bit_array_false());
    return "";
}

std::string listopsRemove(const ListopsRun &run, int list) {
    const size_t at = listopsIndexOf(run, list);
    if (at == SIZE_MAX) return "no_playlist";
    return playlist_manager::get()->remove_playlist(at) ? "" : "remove_refused";
}

// A drag begun, then what's done before its drop: each part only if the one before it was.
std::string listopsCapture(ListopsRun &run, SimPlaylistView *view, const std::function<std::string()> &then) {
    const std::string why = listopsBeginDrag(run, view);
    return why.empty() ? then() : why;
}

// The way back, on every way out: no drag left installed, the playlist active before active again, the three gone, the
// queue empty, and the first responder what it was.
std::string listopsCleanup(ListopsRun &run, SimPlaylistView *view) {
    if (view) listopsEndDrag(run, view);
    auto manager = playlist_manager::get();
    const size_t start = listopsStartIndex(run);
    if (start != SIZE_MAX) manager->set_active_playlist(start);
    const size_t count = manager->get_playlist_count();
    pfc::bit_array_bittable mask(count);
    bool any = false;
    for (int list = 0; list < 3; list++) {
        const size_t at = listopsIndexOf(run, list);
        if (at < count) {
            mask.set(at, true);
            any = true;
        }
    }
    if (any) manager->remove_playlists(mask);
    manager->queue_flush();
    if (run.responderTaken) {
        NSWindow *window = view.window;
        if (window) [window makeFirstResponder:run.responderBefore];
        run.responderTaken = false;
        run.responderBefore = nil;
    }
    return "";
}

std::vector<ListopsStep> listopsSteps() {
    using R = ListopsRun;
    using V = SimPlaylistView;
    const NSEventModifierFlags cmd = NSEventModifierFlagCommand;
    const NSEventModifierFlags shift = NSEventModifierFlagShift;
    return {
        {"setup", [](R &r, V *) { return listopsActivate(r, listopsA); }},
        {"click", [](R &r, V *v) { return listopsClick(r, v, 2, 0); }},
        {"cmd_click", [cmd](R &r, V *v) { return listopsClick(r, v, 5, cmd); }},
        {"shift_click", [shift](R &r, V *v) { return listopsClick(r, v, 8, shift); }},
        {"queue", [](R &, V *v) { return listopsKey(v, @"q", 12); }},
        {"delete", [](R &, V *v) { return listopsKey(v, [NSString stringWithFormat:@"%C", (unichar)NSDeleteCharacter], 51); }},
        {"undo", [](R &r, V *v) { return listopsUndo(r, v, false); }},
        {"redo", [](R &r, V *v) { return listopsUndo(r, v, true); }},
        {"undo_again", [](R &r, V *v) { return listopsUndo(r, v, false); }},
        {"build_select", [](R &r, V *v) { return listopsSelectEach(r, v, {1, 3, 4, 10}); }},
        {"drag_build", [](R &r, V *v) {
             const std::string why = listopsBeginDrag(r, v);
             listopsEndDrag(r, v);
             return why;
         }},
        {"move", [](R &r, V *v) { return listopsCapture(r, v, [&r, v] { return listopsDrop(r, v, 20, false); }); }},
        {"copy_select", [](R &r, V *v) { return listopsSelectRange(r, v, 20, 22); }},
        {"option_copy", [](R &r, V *v) { return listopsCapture(r, v, [&r, v] { return listopsDrop(r, v, 0, true); }); }},
        {"edited_select", [](R &r, V *v) { return listopsSelectRange(r, v, 5, 7); }},
        {"edited_capture", [](R &r, V *v) { return listopsCapture(r, v, [&r] { return listopsEditA(r); }); }},
        {"edited_move", [](R &r, V *v) { return listopsDrop(r, v, 30, false); }},
        {"cross_select", [](R &r, V *v) { return listopsSelectRange(r, v, 10, 12); }},
        {"cross_capture", [](R &r, V *v) { return listopsCapture(r, v, [&r] { return listopsActivate(r, listopsB); }); }},
        {"cross_move", [](R &r, V *v) { return listopsDrop(r, v, 5, false); }},
        {"cross_undo_dest", [](R &r, V *v) { return listopsUndo(r, v, false); }},
        {"cross_back", [](R &r, V *) { return listopsActivate(r, listopsA); }},
        {"cross_undo_source", [](R &r, V *v) { return listopsUndo(r, v, false); }},
        {"tabs_same", [](R &r, V *) { return listopsCSameAsA(r); }},
        {"tabs_select", [](R &r, V *v) { return listopsSelectRange(r, v, 2, 4); }},
        {"tabs_capture", [](R &r, V *v) {
             return listopsCapture(r, v, [&r] {
                 const std::string why = listopsMoveCAheadOfA(r);
                 return why.empty() ? listopsActivate(r, listopsB) : why;
             });
         }},
        {"tabs_move", [](R &r, V *v) { return listopsDrop(r, v, 0, false); }},
        {"removed_open", [](R &r, V *) { return listopsActivate(r, listopsC); }},
        {"removed_select", [](R &r, V *v) { return listopsSelectRange(r, v, 0, 3); }},
        {"removed_capture", [](R &r, V *v) {
             return listopsCapture(r, v, [&r] {
                 const std::string why = listopsActivate(r, listopsB);
                 return why.empty() ? listopsRemove(r, listopsC) : why;
             });
         }},
        {"removed_move", [](R &r, V *v) { return listopsDrop(r, v, 1, false); }},
        {"locations", [](R &r, V *v) { return listopsLocationsDrop(r, v, 2); }},
        {"cleanup", [](R &r, V *v) { return listopsCleanup(r, v); }},
    };
}

// One scratch playlist's part of a step's record, or that it's gone.
std::string listopsListFields(char prefix, size_t playlist) {
    if (playlist == SIZE_MAX) return formatted("%c_count=gone", prefix);
    auto manager = playlist_manager::get();
    metadb_handle_list items;
    manager->playlist_get_all_items(playlist, items);
    const size_t count = items.get_count();
    std::vector<uint64_t> locations;
    locations.reserve(count);
    for (size_t i = 0; i < count; i++) {
        const playable_location &location = items[i]->get_location();
        locations.push_back(locationHash(location.get_path(), location.get_subsong()));
    }
    pfc::bit_array_bittable mask(count);
    manager->playlist_get_selection_mask(playlist, mask);
    std::vector<bool> selected(count);
    for (size_t i = 0; i < count; i++) selected[i] = mask.get(i);
    const size_t focus = manager->playlist_get_focus_item(playlist);
    return formatted("%c_count=%lu %c_order=%016llx %c_sel=%016llx %c_focus=%ld %c_undo=%d %c_redo=%d", prefix,
                     (unsigned long)count, prefix, (unsigned long long)orderHash(locations), prefix,
                     (unsigned long long)runsHash(runsOf(selected)), prefix, focus == SIZE_MAX ? -1L : (long)focus, prefix,
                     manager->playlist_is_undo_available(playlist) ? 1 : 0, prefix,
                     manager->playlist_is_redo_available(playlist) ? 1 : 0);
}

// The step's record, then its console lines.
void listopsNoteStep(ListopsRun &run, SimPlaylistView *view) {
    auto manager = playlist_manager::get();
    const size_t active = manager->get_active_playlist();
    std::string lists;
    const char *activeName = active == SIZE_MAX ? "none" : "other";
    for (int list = 0; list < 3; list++) {
        const size_t at = listopsIndexOf(run, list);
        if (at != SIZE_MAX && at == active) activeName = list == listopsA ? "A" : list == listopsB ? "B" : "C";
        lists += " " + listopsListFields(kListopsPrefixes[list], at);
    }
    if (active != SIZE_MAX && active == listopsStartIndex(run)) activeName = "start";
    __block std::vector<SelectionRun> viewRuns;
    [view.selectedIndices enumerateRangesUsingBlock:^(NSRange range, BOOL *) {
        viewRuns.push_back({range.location, NSMaxRange(range)});
    }];
    const uint64_t readbacksFound = g_readbacksFound.load(std::memory_order_relaxed) - run.readbacksFoundAtStep;
    const uint64_t readbacksMissing = g_readbacksMissing.load(std::memory_order_relaxed) - run.readbacksMissingAtStep;
    note("listops_step", "index=%lu step=%lu name=%s driven=%d why=%s op=%s readback_found=%llu readback_missing=%llu active=%s%s queue=%lu view_count=%ld view_sel=%016llx view_focus=%ld console=%lu",
         (unsigned long)run.trial.index, (unsigned long)run.step, run.steps[run.step].name, run.why.empty() ? 1 : 0,
         run.why.empty() ? "-" : run.why.c_str(), run.op, (unsigned long long)readbacksFound,
         (unsigned long long)readbacksMissing, activeName, lists.c_str(), (unsigned long)manager->queue_get_count(),
         (long)view.itemCount, (unsigned long long)runsHash(viewRuns), (long)view.focusIndex, (unsigned long)g_consoleLines.size());
    for (size_t i = 0; i < g_consoleLines.size(); i++) {
        note("listops_console", "index=%lu step=%lu line=%lu text=%s", (unsigned long)run.trial.index, (unsigned long)run.step,
             (unsigned long)i, g_consoleLines[i].c_str());
    }
    g_consoleLines.clear();
    run.noted++;
}

void listopsEnd(const ListopsRunPtr &run, const char *status) {
    if (run->finished) return;
    run->finished = true;
    g_consoleTaking.store(false, std::memory_order_release);
    g_consoleLines.clear();
    const uint64_t endNs = nowNs();
    unsigned left = 0;
    for (int list = 0; list < 3; list++) {
        if (listopsIndexOf(*run, list) != SIZE_MAX) left++;
    }
    const size_t start = listopsStartIndex(*run);
    const bool activeOk = start != SIZE_MAX && start == playlist_manager::get()->get_active_playlist();
    flush(nullptr);
    noteAt("trial_end", endNs, "index=%lu kind=listops status=%s elapsed_ms=%llu steps=%u driven=%u not_driven=%u left=%u active_ok=%d",
           (unsigned long)run->trial.index, status, (endNs - run->trial.startNs) / NSEC_PER_MSEC, run->noted, run->driven,
           run->notDriven, left, activeOk ? 1 : 0);
    afterMs(kBetweenTrialsMs, run->next);
}

// A trial error, then the way back at once, unsettled, and the end.
void listopsAbort(const ListopsRunPtr &run, const char *reason) {
    if (run->finished) return;
    const char *name = run->step < run->steps.size() ? run->steps[run->step].name : "-";
    note("trial_error", "index=%lu reason=%s step=%lu name=%s", (unsigned long)run->trial.index, reason, (unsigned long)run->step, name);
    g_consoleTaking.store(false, std::memory_order_release);
    try {
        SimPlaylistController *controller = g_controller;
        listopsCleanup(*run, controller.playlistView);
    } catch (const std::exception &) {
        note("trial_error", "index=%lu reason=cleanup_failed", (unsigned long)run->trial.index);
    }
    listopsEnd(run, "error");
}

void listopsRunStep(ListopsRunPtr run);

// Looks until the step has settled: a look posted after the step has run, then again on the main queue while it finds
// nothing out, and spaced by the poll while it finds something. No time decides it; kTrialTimeoutNs only stops a step
// that never settles, as an error.
void listopsWaitForStep(ListopsRunPtr run) {
    if (run->finished) return;
    try {
        SimPlaylistController *controller = g_controller;
        if (!controller) {
            listopsAbort(run, "no_panel");
            return;
        }
        if (g_finderActs.load(std::memory_order_relaxed) != run->finderActsAtStep) {
            listopsAbort(run, "finder_acted");
            return;
        }
        if (run->settle.look(SimPlaylistCallbackManager::instance().changesPending(), [controller probeEditWorkPending])) {
            g_consoleTaking.store(false, std::memory_order_release);
            listopsNoteStep(*run, controller.playlistView);
            run->step++;
            dispatch_async(dispatch_get_main_queue(), ^{
                listopsRunStep(run);
            });
            return;
        }
        if (nowNs() - run->stepNs >= kTrialTimeoutNs) {
            listopsAbort(run, "not_settled");
            return;
        }
        if (run->settle.quietInARow > 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                listopsWaitForStep(run);
            });
        } else {
            afterMs(kListopsPollMs, ^{
                listopsWaitForStep(run);
            });
        }
    } catch (const std::exception &) {
        listopsAbort(run, "exception");
    }
}

void listopsRunStep(ListopsRunPtr run) {
    if (run->finished) return;
    if (run->step >= run->steps.size()) {
        listopsEnd(run, "ok");
        return;
    }
    SimPlaylistController *controller = g_controller;
    if (!controller) {
        listopsAbort(run, "no_panel");
        return;
    }
    g_consoleLines.clear();
    g_consoleTaking.store(true, std::memory_order_release);
    run->finderActsAtStep = g_finderActs.load(std::memory_order_relaxed);
    run->readbacksFoundAtStep = g_readbacksFound.load(std::memory_order_relaxed);
    run->readbacksMissingAtStep = g_readbacksMissing.load(std::memory_order_relaxed);
    run->stepNs = nowNs();
    run->settle = ListopsSettle();
    run->op = "-";
    try {
        run->why = run->steps[run->step].run(*run, controller.playlistView);
    } catch (const std::exception &) {
        listopsAbort(run, "exception");
        return;
    }
    if (run->why.empty()) {
        run->driven++;
    } else {
        run->notDriven++;
    }
    // The first look, posted after everything the step has posted.
    dispatch_async(dispatch_get_main_queue(), ^{
        listopsWaitForStep(run);
    });
}

// The three scratch playlists, from the fixture the spec names. Nothing is made active here: that's the first step.
std::string listopsMake(ListopsRun &run) {
    auto manager = playlist_manager::get();
    playlist_manager_v5::ptr manager5;
    if (!playlist_manager_v5::tryGet(manager5)) return "no_playlist_guids";
    const size_t source = run.trial.target;
    if (source == SIZE_MAX) return "no_fixture";
    const size_t want = kListopsTracksA + kListopsTracksB;
    if (manager->playlist_get_item_count(source) < want) return "fixture_too_short";
    for (size_t i = 0; i < want; i++) {
        metadb_handle_ptr handle;
        if (!manager->playlist_get_item_handle(handle, source, i)) return "no_track";
        run.tracks.add_item(handle);
    }
    const size_t active = manager->get_active_playlist();
    if (active != SIZE_MAX) {
        run.start = manager5->playlist_get_guid(active);
        run.hasStart = true;
    }
    const size_t parts[3][2] = {{0, kListopsTracksA}, {kListopsTracksA, want}, {0, kListopsTracksA}};
    for (int list = 0; list < 3; list++) {
        metadb_handle_list part;
        for (size_t i = parts[list][0]; i < parts[list][1]; i++) part.add_item(run.tracks[i]);
        const size_t made = manager->create_playlist(kListopsNames[list], pfc_infinite, pfc_infinite);
        if (made == SIZE_MAX) return "create_failed";
        run.lists[list] = manager5->playlist_get_guid(made);
        run.made[list] = true;
        manager->playlist_add_items(made, part, pfc::bit_array_false());
    }
    return "";
}

void startListops(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<ListopsRun>();
    run->trial.index = index;
    run->trial.spec = spec;
    run->next = next;
    run->steps = listopsSteps();
    try {
        run->trial.target = resolvePlaylist(spec, &run->trial.resolvedBy);
        double load[3] = {};
        getloadavg(load, 3);
        flush(nullptr);
        run->trial.startNs = nowNs();
        writeTrialBegin(run->trial, run->trial.startNs, load);
        if (!g_controller) {
            listopsAbort(run, "no_panel");
            return;
        }
        const std::string why = listopsMake(*run);
        if (!why.empty()) {
            listopsAbort(run, why.c_str());
            return;
        }
    } catch (const std::exception &) {
        listopsAbort(run, "exception");
        return;
    }
    listopsRunStep(run);
}

void runListopsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        startListops(index, spec, next);
    });
}

// --- Trial kind "welcome" (Z6): the welcome sheet driven in the sandbox, with no playback. ---
//
// docs/OPEN_PATH_PROBE.md, "Welcome trial"; p8-design section 6 Z6 with L1-L5 and L8; p9-design P9-2 (the look only). The
// plan unpins welcome_seen on a copy prepare-run --unanswered made, so the coordinator shows the sheet 1 s after the first
// panel lands. From the first draw:
//   1. the real store read past the pins and the overlay (welcome_seen, the Browsing switch jl.browsing.enabled, the style
//      and both sizes), then up to 10 s for the sheet (simplaylist::probeWelcomeSheet), else the end with no_sheet;
//   2. half a second for it to settle, then its content drawn into welcome-<action>.png in the launch's folder (fixed texts,
//      no playlist data);
//   3. the controls set as clicks set them, each by its pick (keep, or a value other than the real one, L4). When that moves
//      a control from what the sheet preselected, the live preview (D310): up to 10 s for every shown panel to preview the
//      sheet's look and draw the chosen style and size, then quiet for 300 ms, with the writes the hooks kept since the
//      sheet showed (none expected); then the answer: Return or Escape as key-downs through the sheet's window (via key),
//      or a click on Done or Skip (via button).
//      On a window that isn't key, Return first takes the step AppKit takes for the default button when the window
//      becomes key, giving back the Return it parks while the window isn't (D303); it reads whether Done is what Return
//      presses (its key equivalent Return, the window's default button) and, when the event didn't end the sheet and it
//      was, clicks Done itself as a key; welcome_return says what it saw (D292).
//      With action quit it stays up, and the plan's quit ends it as Closed;
//   4. up to 5 s for its end, then the real store read again, the switch with it (the verdict wants it as it was), and the
//      router's mode as it applied it;
//   5. with applied, up to 10 s for every shown panel to draw what the answer leaves, with no preview under way, and go
//      quiet for 300 ms: Done the chosen style and size (kept from the preview, D310), Skip what the sheet preselected
//      (the preview reverted).
// The coordinator's own lines (welcome_check, welcome_shown, welcome_end, welcome_writes) come at the next flush with their
// times, and probe_report.py --welcome-verdict matches them by t_ns. Nothing here starts playback or makes a playlist call
// beyond the count below; the sheet's answer writes what the coordinator writes. The trial's lines:
//
//   # trial_begin         index= kind=welcome action= via= style= size= playlists= real_seen= real_mode= real_style= real_size= real_tile=
//   # welcome_png         status=ok file=welcome-<action>.png | status=failed reason=no_render
//   # welcome_choice      index= style= size= pre_style= pre_row= pre_tile= set=0|1
//   # welcome_preview     index= settle=ok|timeout waited_ms= style= want_style= size= want_size= panels= previewing= matching= writes=<keys>|- draws=
//   # welcome_answer      index= action= via=
//   # welcome_return      index= key_window=0|1 unparked=0|1 event=0|1 default_before=done|none|other default_after= key_before=return|none|other key_after= enabled=0|1 pressed=0|1 ended=0|1
//   # welcome_keys        index= welcome_seen= jl_browsing_mode= display_style= display_size= grid_tile_size= router_on=0|1
//   # welcome_applied     index= settle=ok|timeout waited_ms= style= want_style= size= want_size= panels= previewing= matching= draws=
//   # trial_end           index= kind=welcome status=ok|no_sheet|timeout|ended_early|error elapsed_ms= guard_stops=
//
// A real value is "-" for a missing key; real_mode and jl_browsing_mode are jl.browsing.enabled's. playlists is a count.
// welcome_preview comes only when the choice moved a control (D310): style and size are the first-drawn shown panel's (the
// size its style's size pop-up names: the tile size in Grid, else the row size as drawn), want_* the choice's, panels the
// shown panels, previewing those with the sheet's preview session under way, matching those drawing the wanted style and
// size, writes what the hooks kept since the sheet showed. welcome_answer comes right before the answer, which is where
// the verdict's after-the-answer window opens. welcome_applied's fields are welcome_preview's for what the answer leaves.
// welcome_return comes only for Done by key, right after the answer: key_window=1 when the sheet's window was key,
// unparked=1 when AppKit's key step gave Done its Return back, event=1 when the key event ended the sheet, the window's
// default button and Done's key equivalent before the event (after the key step) and after the answer, Done enabled,
// pressed=1 when the probe clicked Done, ended=1 when the sheet has ended.

constexpr uint64_t kWelcomeSheetWaitNs = 10ull * NSEC_PER_SEC;
constexpr int64_t kWelcomeShownSettleMs = 500;
constexpr uint64_t kWelcomeEndWaitNs = 5ull * NSEC_PER_SEC;
constexpr uint64_t kWelcomeSettleWaitNs = 10ull * NSEC_PER_SEC;
constexpr uint64_t kWelcomeQuietNs = 300ull * NSEC_PER_MSEC;
constexpr int64_t kWelcomePollMs = 50;

struct WelcomeRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    std::string action;  // skip, done or quit
    std::string via;     // key or button
    WelcomePick style = WelcomePick::Keep;
    WelcomePick size = WelcomePick::Keep;
    bool applied = false;
    WelcomeRealValues real;
    size_t playlistsAtStart = 0;
    SimPlaylistWelcomeSheet *sheet = nil;
    WelcomeTrialChoice choice;
    // What the sheet preselected: the style, and the size its size pop-up showed (welcomeSizeValue).
    long preStyle = 0;
    long preSize = 1;
    // The choice moved a control, so the panels preview it (D310); when the controls were set, and the draws then.
    bool changed = false;
    uint64_t changeNs = 0;
    uint64_t drawsAtChange = 0;
    uint64_t endedNs = 0;
    uint64_t drawsAtEnd = 0;
};
using WelcomeRunPtr = std::shared_ptr<WelcomeRun>;

// A config int as the run copy's store holds it, past the probe's pins and overlay: two reads whose defaults are the ends of
// the range, so a missing key reads as none. Reads only.
std::optional<int64_t> welcomeRealInt(const std::string &fullKey) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return std::nullopt;
        const int64_t low = store->getConfigInt(fullKey.c_str(), INT64_MIN);
        const int64_t high = store->getConfigInt(fullKey.c_str(), INT64_MAX);
        if (low == INT64_MIN && high == INT64_MAX) return std::nullopt;
        return low == INT64_MIN ? high : low;
    } catch (const std::exception &) {
        return std::nullopt;
    }
}

std::string welcomeIntText(const std::optional<int64_t> &value) {
    return value ? std::to_string(*value) : std::string("-");
}

std::optional<int64_t> welcomeRealSpl(const char *key) {
    return welcomeRealInt(simplaylist_config::getFullKey(key));
}

// The panel the style is read from: the first to draw, if it's shown, else the first shown.
SimPlaylistController *welcomePanel() {
    SimPlaylistController *known = g_controller;
    if (known && !panelHidden(known)) return known;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (!panelHidden(controller)) return controller;
    }
    return nil;
}

void welcomeFinish(const WelcomeRunPtr &run, const char *status) {
    run->sheet = nil;
    note("trial_end", "index=%lu kind=welcome status=%s elapsed_ms=%llu guard_stops=%u", (unsigned long)run->index, status,
         (nowNs() - run->startNs) / NSEC_PER_MSEC, g_guardStops);
    // The coordinator's held lines, now rather than at the next trial's flush.
    flush(nullptr);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

void welcomeError(const WelcomeRunPtr &run, const char *reason) {
    note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, reason);
    welcomeFinish(run, "error");
}

// The shown panels (panelHidden's) as the welcome trial reads them (D310): how many, how many with the sheet's preview
// session under way, how many draw the wanted style and size (the size the style's size pop-up names), and the first-drawn
// shown panel's style and size (welcomePanel), -1 with none.
struct WelcomePanelLooks {
    int shown = 0;
    int previewing = 0;
    int matching = 0;
    long style = -1;
    long size = -1;
};

WelcomePanelLooks welcomePanelLooks(long wantStyle, long wantSize) {
    WelcomePanelLooks looks;
    SimPlaylistController *reference = welcomePanel();
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (panelHidden(controller)) continue;
        NSDictionary<NSString *, NSNumber *> *look = [controller probeAppliedLook];
        const long style = look[@"style"].longValue;
        const long size = look[@"size"].longValue;
        looks.shown++;
        if (look[@"welcome"].intValue == 1) looks.previewing++;
        if (style == wantStyle && size == wantSize) looks.matching++;
        if (controller == reference) {
            looks.style = style;
            looks.size = size;
        }
    }
    return looks;
}

// What the answer leaves (D310): Done the choice, kept from the preview; Skip what the sheet preselected, the preview
// reverted. Every shown panel draws it with no preview session left, then 300 ms quiet, from the end or its last draw.
void welcomeAppliedWait(WelcomeRunPtr run) {
    const bool done = run->action == "done";
    const long wantStyle = done ? run->choice.style : run->preStyle;
    const long wantSize = done ? run->choice.size : run->preSize;
    const WelcomePanelLooks looks = welcomePanelLooks(wantStyle, wantSize);
    const uint64_t now = nowNs();
    const bool quiet = now - std::max(g_lastDrawNs, run->endedNs) >= kWelcomeQuietNs;
    const bool ready = looks.shown > 0 && looks.matching == looks.shown && looks.previewing == 0 && quiet;
    const uint64_t waited = now - run->endedNs;
    if (!ready && waited < kWelcomeSettleWaitNs) {
        afterMs(kWelcomePollMs, ^{
            welcomeAppliedWait(run);
        });
        return;
    }
    note("welcome_applied",
         "index=%lu settle=%s waited_ms=%llu style=%ld want_style=%ld size=%ld want_size=%ld panels=%d previewing=%d "
         "matching=%d draws=%llu",
         (unsigned long)run->index, ready ? "ok" : "timeout", waited / NSEC_PER_MSEC, looks.style, wantStyle, looks.size,
         wantSize, looks.shown, looks.previewing, looks.matching, (unsigned long long)(g_drawCount - run->drawsAtEnd));
    welcomeFinish(run, "ok");
}

void welcomeEnded(WelcomeRunPtr run) {
    run->endedNs = nowNs();
    run->drawsAtEnd = g_drawCount;
    run->sheet = nil;
    note("welcome_keys",
         "index=%lu welcome_seen=%s jl_browsing_mode=%s display_style=%s display_size=%s grid_tile_size=%s router_on=%d",
         (unsigned long)run->index, welcomeIntText(welcomeRealSpl(simplaylist_config::kWelcomeSeen)).c_str(),
         welcomeIntText(welcomeRealInt(jl_router::kModeKey)).c_str(),
         welcomeIntText(welcomeRealSpl(simplaylist_config::kDisplayStyle)).c_str(),
         welcomeIntText(welcomeRealSpl(simplaylist_config::kDisplaySize)).c_str(),
         welcomeIntText(welcomeRealSpl(simplaylist_config::kGridTileSize)).c_str(), simplaylist::browsingOn() ? 1 : 0);
    if (run->applied) {
        welcomeAppliedWait(run);
    } else {
        welcomeFinish(run, "ok");
    }
}

void welcomeWaitEnd(WelcomeRunPtr run, uint64_t sinceNs) {
    if (run->sheet.ended && simplaylist::probeWelcomeSheet() != run->sheet) {
        welcomeEnded(run);
        return;
    }
    if (nowNs() - sinceNs >= kWelcomeEndWaitNs) {
        welcomeFinish(run, "timeout");
        return;
    }
    afterMs(kWelcomePollMs, ^{
        welcomeWaitEnd(run, sinceNs);
    });
}

void welcomeAnswer(WelcomeRunPtr run);

// The live preview (D310): every shown panel previewing the sheet's look and drawing the chosen style and size, then 300 ms
// quiet, up to 10 s; then the answer, or with action quit the trial's end, the sheet left up.
void welcomePreviewWait(WelcomeRunPtr run) {
    SimPlaylistWelcomeSheet *sheet = run->sheet;
    if (sheet.ended || simplaylist::probeWelcomeSheet() != sheet) {
        welcomeFinish(run, "ended_early");
        return;
    }
    const WelcomePanelLooks looks = welcomePanelLooks(run->choice.style, run->choice.size);
    const uint64_t now = nowNs();
    const bool quiet = now - std::max(g_lastDrawNs, run->changeNs) >= kWelcomeQuietNs;
    const bool ready = looks.shown > 0 && looks.matching == looks.shown && looks.previewing == looks.shown && quiet;
    const uint64_t waited = now - run->changeNs;
    if (!ready && waited < kWelcomeSettleWaitNs) {
        afterMs(kWelcomePollMs, ^{
            welcomePreviewWait(run);
        });
        return;
    }
    note("welcome_preview",
         "index=%lu settle=%s waited_ms=%llu style=%ld want_style=%ld size=%ld want_size=%ld panels=%d previewing=%d "
         "matching=%d writes=%s draws=%llu",
         (unsigned long)run->index, ready ? "ok" : "timeout", waited / NSEC_PER_MSEC, looks.style, run->choice.style,
         looks.size, run->choice.size, looks.shown, looks.previewing, looks.matching, welcomeWritesSoFar().c_str(),
         (unsigned long long)(g_drawCount - run->drawsAtChange));
    if (run->action == "quit") {
        welcomeFinish(run, "ok");
        return;
    }
    welcomeAnswer(run);
}

void welcomeDrive(WelcomeRunPtr run) {
    SimPlaylistWelcomeSheet *sheet = run->sheet;
    if (sheet.ended || simplaylist::probeWelcomeSheet() != sheet) {
        welcomeFinish(run, "ended_early");
        return;
    }
    const std::string png = "welcome-" + run->action + ".png";
    if ([sheet probeRenderPNG:@((directoryOf(g_planPath) + "/" + png).c_str())]) {
        note("welcome_png", "status=ok file=%s", png.c_str());
    } else {
        note("welcome_png", "status=failed reason=no_render");
    }
    const simplaylist::WelcomeValues pre = sheet.values;
    run->choice = welcomeTrialChoice(run->style, run->size, run->real, pre.style, pre.rowSize, pre.tileSize);
    run->preStyle = pre.style;
    run->preSize = simplaylist::welcomeSizeValue(pre);
    const long preShownSize = run->choice.style == simplaylist::kDisplayStyleGrid ? pre.tileSize : pre.rowSize;
    run->changed = run->choice.style != pre.style || run->choice.size != preShownSize;
    run->changeNs = nowNs();
    run->drawsAtChange = g_drawCount;
    const BOOL set = [sheet probeChooseStyle:run->choice.style size:run->choice.size];
    note("welcome_choice", "index=%lu style=%ld size=%ld pre_style=%ld pre_row=%ld pre_tile=%ld set=%d",
         (unsigned long)run->index, run->choice.style, run->choice.size, pre.style, pre.rowSize, pre.tileSize, set ? 1 : 0);
    if (run->changed) {
        welcomePreviewWait(run);
        return;
    }
    if (run->action == "quit") {
        welcomeFinish(run, "ok");
        return;
    }
    welcomeAnswer(run);
}

// The answer, noted first: the verdict's window for what it leaves opens here (D306, D310).
void welcomeAnswer(WelcomeRunPtr run) {
    SimPlaylistWelcomeSheet *sheet = run->sheet;
    if (sheet.ended || simplaylist::probeWelcomeSheet() != sheet) {
        welcomeFinish(run, "ended_early");
        return;
    }
    note("welcome_answer", "index=%lu action=%s via=%s", (unsigned long)run->index, run->action.c_str(), run->via.c_str());
    const uint64_t answeredNs = nowNs();
    if (run->action == "done") {
        if (run->via == "key") {
            NSString *found = [sheet probePressReturn];
            note("welcome_return", "index=%lu %s", (unsigned long)run->index, found.UTF8String ?: "-");
        } else {
            [sheet.doneButton performClick:nil];
        }
    } else if (run->via == "key") {
        [sheet probePressEscape];
    } else {
        [sheet.skipButton performClick:nil];
    }
    welcomeWaitEnd(run, answeredNs);
}

void welcomeWaitSheet(WelcomeRunPtr run) {
    SimPlaylistWelcomeSheet *sheet = simplaylist::probeWelcomeSheet();
    if (sheet) {
        run->sheet = sheet;
        afterMs(kWelcomeShownSettleMs, ^{
            welcomeDrive(run);
        });
        return;
    }
    if (nowNs() - run->startNs >= kWelcomeSheetWaitNs) {
        welcomeFinish(run, "no_sheet");
        return;
    }
    afterMs(kWelcomePollMs, ^{
        welcomeWaitSheet(run);
    });
}

// A pick from the plan: absent keeps, a string goes by welcomePick, anything else is refused.
WelcomePick welcomePickField(NSDictionary *spec, NSString *key) {
    id value = spec[key];
    if (!value) return WelcomePick::Keep;
    return [value isKindOfClass:[NSString class]] ? welcomePick([(NSString *)value UTF8String]) : WelcomePick::Bad;
}

void startWelcome(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<WelcomeRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    NSString *action = stringField(spec, @"action");
    NSString *via = stringField(spec, @"via");
    run->action = action.UTF8String ?: "";
    run->via = via.UTF8String ?: (run->action == "quit" ? "key" : "");
    run->style = welcomePickField(spec, @"style");
    run->size = welcomePickField(spec, @"size");
    NSInteger flag = 0;
    run->applied = integerField(spec, @"applied", &flag) && flag == 1;
    const std::optional<int64_t> seen = welcomeRealSpl(simplaylist_config::kWelcomeSeen);
    const std::optional<int64_t> mode = welcomeRealInt(jl_router::kModeKey);
    const std::optional<int64_t> style = welcomeRealSpl(simplaylist_config::kDisplayStyle);
    const std::optional<int64_t> rowSize = welcomeRealSpl(simplaylist_config::kDisplaySize);
    const std::optional<int64_t> tileSize = welcomeRealSpl(simplaylist_config::kGridTileSize);
    run->real.style = style.value_or(simplaylist_config::kDefaultDisplayStyle);
    run->real.rowSize = rowSize.value_or(simplaylist_config::kDefaultDisplaySize);
    run->real.tileSize = tileSize.value_or(simplaylist_config::kDefaultGridTileSize);
    run->playlistsAtStart = playlist_manager::get()->get_playlist_count();
    auto pickWord = [](WelcomePick pick) {
        return pick == WelcomePick::Keep ? "keep" : pick == WelcomePick::Other ? "other" : "bad";
    };
    // Plans hold words, not names; tokenField keeps a bad one from breaking the line. quit's via defaults to key.
    const std::string viaText = via ? tokenField(spec, @"via") : run->via.empty() ? std::string("-") : run->via;
    note("trial_begin",
         "index=%lu kind=welcome action=%s via=%s style=%s size=%s playlists=%zu real_seen=%s real_mode=%s real_style=%s "
         "real_size=%s real_tile=%s",
         (unsigned long)index, tokenField(spec, @"action").c_str(), viaText.c_str(), pickWord(run->style),
         pickWord(run->size), run->playlistsAtStart,
         welcomeIntText(seen).c_str(), welcomeIntText(mode).c_str(), welcomeIntText(style).c_str(),
         welcomeIntText(rowSize).c_str(), welcomeIntText(tileSize).c_str());
    const bool actionOk = run->action == "skip" || run->action == "done" || run->action == "quit";
    const bool viaOk = run->via == "key" || run->via == "button";
    if (!actionOk || !viaOk || run->style == WelcomePick::Bad || run->size == WelcomePick::Bad) {
        welcomeError(run, "bad_spec");
        return;
    }
    welcomeWaitSheet(run);
}

void runWelcomeTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            startWelcome(index, spec, next);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- Trial kind "browsing_hidden" (p9-design P9-1 with N11 and N16): Browsing can't be turned on. ---
//
// docs/OPEN_PATH_PROBE.md, "Browsing hidden". measure_open_path.sh --browsing-hidden runs it on a fresh copy that
// prepare-run seeded with the switch, jl.browsing.enabled, at 1 (--seed-browsing) or with the old key, jl.browsing.mode,
// at 1 (--seed-legacy-browsing), with Scripts/layouts/browsing-hidden.txt (a plain panel beside role-pair's two) and the
// 10k fixture active. Its plan unpins the switch (pin_settings {"jl.browsing.enabled": null}), so nothing but the overlay
// could give a probe value, and the negative control adds browsing_offered (N11). From the first draw:
//   1. up to 10 s for the router's start hop (routerApplied), the plain panel showing the active playlist with its rows
//      laid out, and every role panel's band set to a state other than waiting;
//   2. the switch: stored, the real store's jl.browsing.enabled past the pins and the overlay (welcomeRealInt); legacy,
//      the real store's jl.browsing.mode; read, what the router reads (simplaylist::browsingModeRead); on, the router's
//      cached mode; applied, whether its start hop has run;
//   3. the role panels' bands by state name, and how many show a button; whether the plain panel's track menu would offer
//      Show in Browser (show_item, the menu's own read);
//   4. Option+Return through the plain panel's keyDown:, the panel first responder and its third track clicked: played
//      when K2's default-action recorder wrote one line and no Show reached the router, shown when SimPlaylist's own Show
//      did, none or more otherwise. Nothing starts playback.
// Then the counts: playlists at the trial's start and end, our locks, the router's lock installs and property writes since
// the process began, Shows, playing and guard stops. probe_report.py --browsing-hidden-verdict holds them to the plan's
// seed. The trial's lines:
//
//   # trial_begin      index= kind=browsing_hidden seeded=new|legacy|- value= offered=0|1 playlists=
//   # browsing_hidden  index= settle=ok|timeout waited_ms= stored= legacy= read= on= applied= role_panels= bands= band_buttons= show_item= opt_return=played|shown|none|more|<why> playlists_before= playlists_after= locks= lock_installs= props= shows= playing= guard_stops=
//   # trial_end        index= kind=browsing_hidden status=ok|no_panel|error elapsed_ms= guard_stops=
//
// stored and legacy are "-" for a missing key; bands is each role panel's state in the layout's order, "-" for none.

// The key the switch had before P9-1 renamed it (N16, D276): only ever read here, to show that it no longer counts.
constexpr const char *kLegacyModeKey = "jl.browsing.mode";
constexpr uint64_t kBrowsingHiddenWaitNs = 10ull * NSEC_PER_SEC;
constexpr int64_t kBrowsingHiddenPollMs = 50;
constexpr NSInteger kBrowsingHiddenTrack = 2;

struct BrowsingHiddenRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    size_t playlistsAtStart = 0;
    RouterRun keys;  // the Option+Return's first responder and click, through the router trial's helpers
};
using BrowsingHiddenRunPtr = std::shared_ptr<BrowsingHiddenRun>;

// The first shown panel that follows the active playlist, once it shows that playlist with tracks and the trial's track's
// row laid out; nil until then.
SimPlaylistController *browsingHiddenPlainPanel() {
    auto manager = playlist_manager::get();
    const size_t active = manager->get_active_playlist();
    if (active == SIZE_MAX) return nil;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (panelHidden(controller) || ![controller probeFollowsActive]) continue;
        if (!routerPanelShows(controller, active)) return nil;
        SimPlaylistView *view = controller.playlistView;
        const size_t count = manager->playlist_get_item_count(active);
        if (count <= (size_t)kBrowsingHiddenTrack || (size_t)view.itemCount != count ||
            [view rowForPlaylistIndex:kBrowsingHiddenTrack] < 0) {
            return nil;
        }
        return controller;
    }
    return nil;
}

// The role panels' bands, in the layout's order: their state names joined by commas ("-" for none), how many there are,
// how many show a button, and whether any is unset or still waiting.
struct BrowsingHiddenBands {
    std::string states;
    size_t panels = 0;
    size_t buttons = 0;
    bool settled = true;
};

BrowsingHiddenBands browsingHiddenBands() {
    BrowsingHiddenBands bands;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
        if (bindRole([summary[@"bind_text"] UTF8String] ?: "") == jl_router::Role::None) continue;
        bands.panels++;
        NSString *band = [summary[@"band"] isKindOfClass:[NSString class]] ? summary[@"band"] : @"-";
        const std::string state = band.UTF8String ?: "-";
        bands.states += (bands.states.empty() ? "" : ",") + state;
        if ([summary[@"band_button"] boolValue]) bands.buttons++;
        if (state == "-" || state == "waiting") bands.settled = false;
    }
    if (bands.states.empty()) bands.states = "-";
    return bands;
}

void browsingHiddenFinish(const BrowsingHiddenRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=browsing_hidden status=%s elapsed_ms=%llu guard_stops=%u", (unsigned long)run->index,
         status, (nowNs() - run->startNs) / NSEC_PER_MSEC, g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

void browsingHiddenMeasure(BrowsingHiddenRunPtr run, bool settled, uint64_t waited) {
    SimPlaylistController *panel = browsingHiddenPlainPanel();
    const BrowsingHiddenBands bands = browsingHiddenBands();
    const std::optional<int64_t> stored = welcomeRealInt(jl_router::kModeKey);
    const std::optional<int64_t> legacy = welcomeRealInt(kLegacyModeKey);
    const int64_t read = simplaylist::browsingModeRead();
    const bool on = simplaylist::browsingOn();
    const bool applied = simplaylist::routerApplied();
    const bool showItem = panel && [panel probeShowsShowInBrowser];
    const simplaylist::RouterProbeCounts at = simplaylist::routerProbeCounts();
    std::string optReturn = "no_panel";
    if (panel) {
        SimPlaylistView *view = panel.playlistView;
        const std::string why = routerFocusRow(run->keys, panel, kBrowsingHiddenTrack);
        if (!why.empty()) {
            optReturn = why;
        } else {
            const unsigned recordedBefore = g_defaultActionsRecorded;
            const unsigned showsBefore = simplaylist::routerProbeCounts().shows;
            [view keyDown:listopsKeyEvent(view, @"\r", 36, NSEventModifierFlagOption)];
            const unsigned recorded = g_defaultActionsRecorded - recordedBefore;
            const unsigned shows = simplaylist::routerProbeCounts().shows - showsBefore;
            optReturn = shows > 0 ? "shown" : recorded == 1 ? "played" : recorded == 0 ? "none" : "more";
        }
        routerRestoreResponder(run->keys);
    }
    const simplaylist::RouterProbeCounts counts = simplaylist::routerProbeCounts();
    note("browsing_hidden",
         "index=%lu settle=%s waited_ms=%llu stored=%s legacy=%s read=%lld on=%d applied=%d role_panels=%zu bands=%s "
         "band_buttons=%zu show_item=%d opt_return=%s playlists_before=%zu playlists_after=%zu locks=%zu lock_installs=%u "
         "props=%u shows=%u playing=%d guard_stops=%u",
         (unsigned long)run->index, settled ? "ok" : "timeout", waited / NSEC_PER_MSEC, welcomeIntText(stored).c_str(),
         welcomeIntText(legacy).c_str(), (long long)read, on ? 1 : 0, applied ? 1 : 0, bands.panels, bands.states.c_str(),
         bands.buttons, showItem ? 1 : 0, optReturn.c_str(), run->playlistsAtStart,
         playlist_manager::get()->get_playlist_count(), rolesOurLocks(), counts.lockInstalls, counts.propertyWrites,
         counts.shows - at.shows, routerPlaying() ? 1 : 0, g_guardStops);
    browsingHiddenFinish(run, panel ? "ok" : "no_panel");
}

void browsingHiddenWait(BrowsingHiddenRunPtr run) {
    try {
        const bool ready = simplaylist::routerApplied() && browsingHiddenPlainPanel() != nil && browsingHiddenBands().settled;
        const uint64_t waited = nowNs() - run->startNs;
        if (!ready && waited < kBrowsingHiddenWaitNs) {
            afterMs(kBrowsingHiddenPollMs, ^{
                browsingHiddenWait(run);
            });
            return;
        }
        browsingHiddenMeasure(run, ready, waited);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        browsingHiddenFinish(run, "error");
    }
}

void runBrowsingHiddenTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            auto run = std::make_shared<BrowsingHiddenRun>();
            run->index = index;
            run->next = next;
            run->startNs = nowNs();
            run->playlistsAtStart = playlist_manager::get()->get_playlist_count();
            NSInteger value = 0;
            const bool hasValue = integerField(spec, @"value", &value);
            note("trial_begin", "index=%lu kind=browsing_hidden seeded=%s value=%s offered=%d playlists=%zu",
                 (unsigned long)index, stringField(spec, @"seeded") ? tokenField(spec, @"seeded").c_str() : "-",
                 hasValue ? std::to_string((long long)value).c_str() : "-", spl_probe::browsingOfferedByPlan() ? 1 : 0,
                 run->playlistsAtStart);
            browsingHiddenWait(run);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
            next();
        }
    });
}

// --- Trial kind "prefs" (p9-design P9-4, P9-D7, P9-D8, N14): the Preferences pages in cards, opened offscreen. ---
//
// docs/OPEN_PATH_PROBE.md, "Preferences". measure_open_path.sh --prefs runs it in one launch on a fresh run copy with the
// 10k fixture active (so the pattern previews have a track). From the first draw:
//   0. The launch settles first (D309, P9-PQ): the panels' first opens end in a job whose answer saves the anchor, which
//      came inside the count on some builds. Up to the trial timeout, until spl_probe::isPrefsLaunchSettled: no panel's
//      work out, no host note waiting for its flush, the panel from the first draw settled as waitForPanelQuiet waits.
//      Then the count begins; nothing is left out of it.
//   1. Open, with the overlay off: SimPlaylist's page (SimPlaylistPreferencesController) and the Custom Columns page, each
//      in a borderless window far off screen at the page's size. The header pattern field is made first responder and let
//      go (makeFirstResponder:nil), its end of editing watched: the case P9-D8 is for, a field the window focuses by itself
//      ending its editing as the window closes. Then each page's layout report (UI/SimPlaylistPrefsPage.h) and its renders,
//      prefs-main-light.png, prefs-main-dark.png and prefs-columns-light.png next to the plan: they show the clone's
//      playlist names and a track preview, so they stay in the probe's out folder. 1 s after the field let go, past the
//      0.5 s debounced save, both controllers go, and every config write the hooks saw from the first creation on is the
//      open's (g_recordConfigWrites): it must be none, and the census untouched.
//   1b. Before the controllers go, Try JL Shell (p9-design P9-10's Sandbox part): the card as the page opened with it,
//      against the row and gate its own inputs give; then, a hop apart, laid out from each of OpenPathProbeCore.h's
//      kPrefsShellCases through the controller's probe override (every mode of the trial, LayoutChanged included, and the
//      notes this page's own switch or restore can leave, RecordNotRemoved included), each with the page's layout report,
//      the card against its row and gate, and the card rendered light and dark (prefs-shell-<case>-light.png and -dark.png,
//      cut from the page's render; they show the profile folder's path in the way back by hand, so they stay in the out
//      folder too); then the override off and the card again, which must be as it opened. All of it inside the open's
//      count, so laying the card out in every mode writes nothing either. jl_dependency's own footprint, which neither the
//      hooks nor the census see (its jl.dependency config keys, its .jl-install folder beside user-components), is read at
//      the trial's start and again at the count: the gate's refresh on open only reads.
//   1c. Then, in one turn and inside the count too, the columns (P10-2): the library sort field made first responder
//      (enabled for it, UI state only), and SimPlaylist's window widened past 3 and 4 columns' thresholds
//      (paneWidthForPageWidth of pageWidth(n) + kColumnHysteresis), narrowed a point short of 4 and back to 660, at its
//      height as it was. After each, the page's layout report (page=cols_<at>), the same views, the field's editor kept
//      with no end of editing, a page shorter than the window shown from its top; renders prefs-cols3-light.png and
//      prefs-cols4-light.png (they show the clone's playlist names: they stay in the out folder); back at 2 every view
//      where it was. The field's text is never changed, so letting it go saves and sorts nothing.
//   2. With "drive": true and the overlay on (nothing reaches config.sqlite), a new SimPlaylist page: each row of
//      Core/PrefsControls.h found by its id, set to another value and its action sent, the keys its handler wrote in that
//      call recorded against the row's (OpenPathProbeCore.h's prefsDriveExpectedKeys); then set back the same way and its
//      keys taken out of the overlay. sort_library_selection isn't driven: it sorts the library selection playlist.
//   2b. "Use different pattern for the group" (P9-6): its box clicked twice by its own action, from the state the page
//      shows to the other and back, so a tick and an untick. After each: the keys it wrote, the overlay's group_presets
//      read from its JSON (the active preset's grouping_pattern_enabled and grouping_pattern), and the panels' detection
//      again, waited for as a timed trial waits (a rebuild, groups_complete, the draw settled), up to the trial timeout.
//      group_presets leaves the overlay after the second. A box that can't be ticked (no header pattern) is logged.
//   3. The rule: Header display set to Inline must show Album spacing in the slot, and set back Group header spacing
//      (back to the item it held, or to the first other item when it held Inline, then to the item it held).
// Then the overlay off and SimPlaylistSettingsChangedNotification posted, so every panel reads the real settings again.
// The trial's lines:
//
//   # prefs_settle   index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1   (or status=error waited_ms=)
//   # trial_begin    index= kind=prefs drive=0|1
//   # prefs_layout   index= page=main|columns page_w= page_h= columns= cards= help= help_texts= overlaps= outside= cut=
//                    preview_cut=
//   # prefs_png      status=ok|failed file= w= h=     (one each: main light, main dark, columns light)
//   # prefs_shell    index= case=open mode= notice= resolves=0|1 version=0|1 card=0|1 gate=0|1 want_gate=0|1 lines=
//                    want_lines= texts=0|1 buttons= want_buttons= card_h=
//   # prefs_layout   index= page=shell_<case> ...        (then for each case, as above)
//   # prefs_shell    index= case=<case> ...               (as above)
//   # prefs_png      status=ok|failed file=prefs-shell-<case>-light.png w= h=      (and -dark.png)
//   # prefs_shell    index= case=back ...                 (the override off)
//   # prefs_layout   index= page=cols_<at> ...            (1c: for at 3, 4, 3down and 2, as above)
//   # prefs_columns  index= at=3|4|3down|2 want= window_w= clip_w= columns= page_w= page_h= views=0|1 editor=0|1 ended=
//                    top=0|1|- back=0|1|-
//   # prefs_png      status=ok|failed file=prefs-cols3-light.png w= h=          (and prefs-cols4-light.png)
//   # prefs_columns  index= at=end field=0|1 took=0|1 enabled=0|1 ended=
//   # prefs_dep      index= keys_before= keys_after= keys_h_before= keys_h_after= folder_before=none|present:<entries>|error
//                    folder_after= folder_h_before=<hash>|- folder_h_after=
//   # prefs_open     index= writes= keys= field=0|1 editor=0|1 ended= columns=0|1
//   # prefs_control  index= id= kind=popup|checkbox|slider found=0|1 keys= expect= ok=0|1 back=
//   # prefs_control  index= id= kind= skipped=acts_beyond_config
//   # prefs_click    index= control=group_pattern found=1 enabled=1 on=0|1 field_enabled=0|1 keys= in_overlay=0|1
//                    flag=0|1|- pattern_set=0|1 field_same=0|1 kept=0|1 prefilled=0|1 completions= settle=ok|timeout
//   # prefs_click    index= control=group_pattern found=0         (or found=1 enabled=0: no click)
//   # prefs_rule     index= header_display= spacing=album|group|both|none
//   # prefs_drive    index= rows= driven= skipped= ok=
//   # trial_end      index= kind=prefs status=ok|no_page|error elapsed_ms= guard_stops=
//
// prefs_settle is 0's last look: waited_ms since the first draw's wait ended, panels how many it looked at, work a panel's
// work out, changes a host note waiting, quiet the panel from the first draw settled; status=ok says none was out and it was.
// cut and preview_cut are the layout report's (UI/SimPlaylistPrefsPage.h): cut counts labels limited to their lines too
// (P9-Q), so the line under a pattern field that cuts its note or the library sort note counts; preview_cut counts the
// pattern lines whose preview, the focused track's text, is longer than the line, cut on purpose. An events file with no
// preview_cut comes from a build whose cut didn't ask a limited label. keys is "-" for none. editor says the field's
// editor took first responder; ended counts its end-of-editing notices. In prefs_click, on is the state the click set,
// field_enabled whether the group pattern's field then takes input, flag the stored flag (- for none), pattern_set a
// non-empty stored pattern, field_same the stored pattern the field's text, kept the stored pattern the field's text
// before the click (non-empty), prefilled an empty field before and PR #26's pattern stored after, completions the
// groups_complete since the click. No pattern text reaches the events file. In prefs_shell, mode is ShellTrial.h's
// shellTrialModeName and notice and buttons OpenPathProbeCore.h's words; version says the inputs carry the loaded shell's
// version (never the version itself, nor a path or a date); card that the card is on the page; gate the install gate shown,
// want_gate the gate the inputs ask for; lines and texts the row's labels, their count and each one's text, against the
// row Core/ShellTrialCard.h gives the inputs; buttons the row's buttons in order ("-" for none); card_h the card's height.
// In prefs_layout, columns is the columns the page showed (2 for Custom Columns; a line without it is from before P10-2).
// In prefs_columns, want is the columns the step must show and columns those shown; window_w the window's content width
// and clip_w the scroll view's visible width; views says the page holds the same views in the same order as before 1c;
// editor that the field's editor is the same first responder, an NSText inside the field with the field as its delegate;
// ended its end-of-editing notices so far; top, for a page shorter than the window, that it shows from its top (- when
// it isn't shorter); back, at 2 only, that every view is where it was before 1c. At end: field found, took first
// responder, enabled as it was before (set back), and ended counts the notices with the field let go.

constexpr int64_t kPrefsSettleMs = 1000;  // after the field lets go: past the 0.5 s debounced save and 0.4 s preview
constexpr int64_t kPrefsHopMs = 50;       // between driven controls, so the panels' work doesn't pile up

// jl_dependency's footprint (P9-10b; values and entries since P9-L): what its config domain holds (jl.dependency.*: the
// resume note an install leaves) and its work folder beside user-components as JLComponentInstaller finds it
// (user-components resolved, then .jl-install beside it). Reads only.
struct PrefsDepFootprint {
    std::string keys = "-";        // how many values the domain holds; "-" when the store can't be read
    std::string keysHash = "-";    // their names with their values (prefsDepValuesHash); "-" when unread
    std::string folder = "error";  // none, present:<entries at its top>, or error
    std::string folderHash = "-";  // every entry below it by path, kind and size (prefsDepEntriesHash); "-" unless present
};

struct PrefsRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    bool drive = false;
    uint64_t writesAtStart = 0;
    SimPlaylistPreferencesController *controller = nil;
    NSWindow *window = nil;
    SimPlaylistCustomColumnsController *columns = nil;
    NSWindow *columnsWindow = nil;
    id observer = nil;
    unsigned ended = 0;
    bool field = false;
    bool editor = false;
    bool overlaySet = false;
    size_t row = 0;
    unsigned driven = 0;
    unsigned skipped = 0;
    unsigned ok = 0;
    unsigned clicks = 0;  // of the group pattern's box (2b)
    size_t shellCase = 0;     // of kPrefsShellCases (1b)
    std::string shellProfile;  // the profile folder as the card shows it, for the cases' way back by hand
    std::string shellDate;     // a record's time as the card shows it
    PrefsDepFootprint depBefore;  // jl_dependency's footprint at the start
};
using PrefsRunPtr = std::shared_ptr<PrefsRun>;

// A borderless window far off screen holding the controller's view at the page's size; never ordered in.
NSWindow *prefsWindow(NSViewController *controller, CGFloat height) {
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(-30000, -30000, simplaylist::prefs_cards::pageWidth(2), std::max<CGFloat>(height, 100))
                  styleMask:NSWindowStyleMaskBorderless
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = controller.view;
    [window layoutIfNeeded];
    return window;
}

void prefsCloseWindow(NSWindow *__strong &window) {
    if (!window) return;
    [window makeFirstResponder:nil];
    [window close];
    window.contentView = nil;
    window = nil;
}

void notePrefsLayout(const PrefsRun &run, const char *page, const SimPlaylistPrefsLayoutReport &report) {
    note("prefs_layout",
         "index=%lu page=%s page_w=%.0f page_h=%.0f columns=%lu cards=%lu help=%lu help_texts=%lu overlaps=%lu outside=%lu "
         "cut=%lu preview_cut=%lu",
         (unsigned long)run.index, page, report.width, report.height, (unsigned long)report.columns,
         (unsigned long)report.cards, (unsigned long)report.help, (unsigned long)report.helpTexts,
         (unsigned long)report.overlaps, (unsigned long)report.outside, (unsigned long)report.cut,
         (unsigned long)report.previewsCut);
}

// The page as a window shows it, its background filled, under an appearance, written next to the plan. With a part (in the
// page's flipped points), only that part of the render: Try JL Shell's card (1b).
void writePrefsPng(NSView *page, NSAppearanceName appearance, const char *name, NSRect part = NSZeroRect) {
    page.appearance = [NSAppearance appearanceNamed:appearance];
    const NSRect bounds = page.bounds;
    NSBitmapImageRep *rep = NSIsEmptyRect(bounds) ? nil : [page bitmapImageRepForCachingDisplayInRect:bounds];
    NSGraphicsContext *context = rep ? [NSGraphicsContext graphicsContextWithBitmapImageRep:rep] : nil;
    if (!context) {
        page.appearance = nil;
        note("prefs_png", "status=failed reason=no_render file=%s", name);
        return;
    }
    [page.appearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
        [page displayRectIgnoringOpacity:bounds inContext:context];
    }];
    page.appearance = nil;
    CGImageRef image = rep.CGImage;
    if (!image) {
        note("prefs_png", "status=failed reason=no_image file=%s", name);
        return;
    }
    if (NSIsEmptyRect(part)) {
        writeImagePng(image, name, "prefs_png");
        return;
    }
    // The page is flipped, so its points from the top are the image's rows from the top, at the render's scale.
    const CGFloat scale = (CGFloat)CGImageGetWidth(image) / NSWidth(bounds);
    const NSRect clipped = NSIntersectionRect(part, bounds);
    CGImageRef cut = NSIsEmptyRect(clipped) ? nullptr
                                            : CGImageCreateWithImageInRect(
                                                  image, CGRectMake(std::floor(NSMinX(clipped) * scale), std::floor(NSMinY(clipped) * scale),
                                                                    std::ceil(NSWidth(clipped) * scale), std::ceil(NSHeight(clipped) * scale)));
    if (!cut) {
        note("prefs_png", "status=failed reason=no_part file=%s", name);
        return;
    }
    writeImagePng(cut, name, "prefs_png");
    CGImageRelease(cut);
}

NSView *prefsPageOf(NSViewController *controller) {
    NSScrollView *scroll = [controller.view isKindOfClass:[NSScrollView class]] ? (NSScrollView *)controller.view : nil;
    return scroll.documentView;
}

// --- 1b, Try JL Shell. ---

constexpr CGFloat kPrefsShellRenderPad = 8;  // around the card in its renders

// A record's time as the card shows it (SimPlaylistPreferences.mm's shellDateText: the date and the time in the user's
// format), for a fixed moment: only the renders show it.
std::string prefsShellSampleDate() {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSString *text = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:1795334400]];
    return text.UTF8String ?: "";
}

// The profile folder as the card shows it, the home folder as ~ (ShellTrialService's shellProfileForDisplay), ""
// when it isn't a local folder: only the renders show it.
std::string prefsShellProfile() {
    const std::string profile = simplaylist::shellTrialProfileDirectory();
    if (profile.empty()) return profile;
    NSString *path = [@(profile.c_str()) stringByAbbreviatingWithTildeInPath];
    return path.UTF8String ?: profile;
}

constexpr size_t kPrefsDepWalkLimit = 100000;  // entries under .jl-install past which the folder reads as error

// What a config name holds whatever its type: each typed read in turn, a type it doesn't have giving the read's default, so
// the text changes when the value does. A read that throws leaves a mark of its own.
std::string prefsDepValueText(const fb2k::configStore::ptr &store, const char *name) {
    std::string text;
    try {
        fb2k::stringRef string = store->getConfigString(name, nullptr);
        text += string.is_valid() ? "s" + std::to_string(strlen(string->c_str())) + ":" + string->c_str() : "s-";
    } catch (const std::exception &) {
        text += "s!";
    }
    try {
        text += formatted(";i%lld", (long long)store->getConfigInt(name, INT64_MIN));
    } catch (const std::exception &) {
        text += ";i!";
    }
    try {
        const double value = store->getConfigFloat(name, std::numeric_limits<double>::quiet_NaN());
        uint64_t bits = 0;
        memcpy(&bits, &value, sizeof(bits));
        text += formatted(";f%016llx", (unsigned long long)bits);
    } catch (const std::exception &) {
        text += ";f!";
    }
    try {
        fb2k::memBlockRef blob = store->getConfigBlob(name, fb2k::memBlock::empty());
        text += ";b";
        if (blob.is_valid()) {
            text += std::to_string(blob->size()) + ":";
            text.append((const char *)blob->data(), blob->size());
        }
    } catch (const std::exception &) {
        text += ";b!";
    }
    return text;
}

PrefsDepFootprint prefsDependencyFootprint() {
    PrefsDepFootprint footprint;
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            fb2k::arrayRef listed = store->listDomainValues("jl.dependency", true);
            std::vector<PrefsDepValue> values;
            const size_t count = listed.is_valid() ? listed->count() : 0;
            for (size_t i = 0; i < count; i++) {
                fb2k::stringRef name;
                // A listed item that isn't a name still counts, under a mark, as the count did before.
                if (!(name &= listed->itemAt(i)) || name->c_str() == nullptr) {
                    values.push_back({formatted("\x01item%zu", i), "?"});
                    continue;
                }
                values.push_back({name->c_str(), prefsDepValueText(store, name->c_str())});
            }
            footprint.keys = std::to_string(count);
            footprint.keysHash = prefsDepValuesHash(std::move(values));
        }
    } catch (const std::exception &) {
        footprint.keys = "-";
        footprint.keysHash = "-";
    }
    const std::string profile = simplaylist::shellTrialProfileDirectory();
    if (!profile.empty()) {
        NSString *components = [[@(profile.c_str()) stringByAppendingPathComponent:@"user-components"] stringByResolvingSymlinksInPath];
        NSString *work = [[components stringByDeletingLastPathComponent] stringByAppendingPathComponent:@".jl-install"];
        struct stat info = {};
        if (lstat(work.fileSystemRepresentation, &info) != 0) {
            footprint.folder = errno == ENOENT ? "none" : "error";
        } else if (S_ISDIR(info.st_mode)) {
            NSArray<NSString *> *top = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:work error:nil];
            // Every entry below, by lstat: a symbolic link is an entry, never followed.
            NSDirectoryEnumerator<NSString *> *walk = [[NSFileManager defaultManager] enumeratorAtPath:work];
            std::vector<PrefsDepEntry> entries;
            bool whole = top != nil && walk != nil;
            for (NSString *relative in walk) {
                if (entries.size() >= kPrefsDepWalkLimit) {
                    whole = false;
                    break;
                }
                NSString *type = walk.fileAttributes[NSFileType];
                PrefsDepEntry entry;
                entry.path = relative.UTF8String ?: "";
                entry.kind = [type isEqualToString:NSFileTypeDirectory]      ? 'd'
                             : [type isEqualToString:NSFileTypeRegular]      ? 'f'
                             : [type isEqualToString:NSFileTypeSymbolicLink] ? 'l'
                                                                             : 'o';
                entry.size = entry.kind == 'd' ? 0 : [walk.fileAttributes[NSFileSize] unsignedLongLongValue];
                entries.push_back(std::move(entry));
            }
            if (whole) {
                footprint.folder = "present:" + std::to_string(top.count);
                footprint.folderHash = prefsDepEntriesHash(std::move(entries));
            }
        }
    }
    return footprint;
}

// The card as laid out against the row and the gate its inputs give: one prefs_shell line. No text of the card reaches it.
void notePrefsShell(const PrefsRun &run, const char *name, SimPlaylistPrefsControls *controls,
                    const simplaylist::ShellCardInputs &inputs, bool wantGate) {
    using simplaylist::ShellCardButton;
    const simplaylist::ShellCardRow row = simplaylist::shellCardRow(inputs);
    NSArray<NSTextField *> *lines = controls.shellRowLines;
    bool texts = lines.count == row.lines.size();
    for (NSUInteger i = 0; texts && i < lines.count; i++) {
        texts = [lines[i].stringValue isEqualToString:(@(row.lines[i].text.c_str()) ?: @"")];
    }
    std::string buttons;
    for (NSButton *button in controls.shellButtons) {
        const char *word = "unknown";
        for (ShellCardButton kind : {ShellCardButton::Switch, ShellCardButton::Back, ShellCardButton::ShowSaved,
                                     ShellCardButton::ShowFolder, ShellCardButton::Restart}) {
            if ([controls shellButton:kind] == button) word = spl_probe::prefsShellButtonName(kind);
        }
        buttons += (buttons.empty() ? "" : ",") + std::string(word);
    }
    NSBox *card = controls.shellCard;
    const bool onPage = card && card.superview == controls.page && !card.hidden;
    note("prefs_shell",
         "index=%lu case=%s mode=%s notice=%s resolves=%d version=%d card=%d gate=%d want_gate=%d lines=%lu want_lines=%zu "
         "texts=%d buttons=%s want_buttons=%s card_h=%.0f",
         (unsigned long)run.index, name, simplaylist::shellTrialModeName(inputs.mode),
         spl_probe::prefsShellNoticeName(inputs.notice), inputs.shellResolves ? 1 : 0, inputs.shellVersion.empty() ? 0 : 1,
         onPage ? 1 : 0, controls.shellGate ? 1 : 0, wantGate ? 1 : 0, (unsigned long)lines.count, row.lines.size(),
         texts ? 1 : 0, buttons.empty() ? "-" : buttons.c_str(), spl_probe::prefsShellButtonsText(row.buttons).c_str(),
         onPage ? NSHeight(card.frame) : 0.0);
}

// The window follows the page's height after the card is laid out again, as the host's pane would scroll it, so the whole
// page draws.
void prefsShellFitWindow(const PrefsRunPtr &run, SimPlaylistPrefsControls *controls) {
    [run->window setContentSize:NSMakeSize(simplaylist::prefs_cards::pageWidth(2), std::max<CGFloat>(controls.pageHeight, 100))];
    [run->window layoutIfNeeded];
}

void prefsOpenClose(PrefsRunPtr run);
void prefsFinish(const PrefsRunPtr &run, const char *status);

// --- 1c (P10-2), the page in 3 and 4 columns and back to 2, a field being edited. ---

// A step of 1c: the window's width, from the page width it is for (past the scroller and the 16 pt band, or a point short
// of fitting), and the columns that must show.
struct PrefsColumnsStep {
    const char *at;
    int want;
};
constexpr PrefsColumnsStep kPrefsColumnsSteps[] = {{"3", 3}, {"4", 4}, {"3down", 3}, {"2", 2}};

CGFloat prefsColumnsWindowWidth(const PrefsColumnsStep &step) {
    using namespace simplaylist::prefs_cards;
    const std::string at = step.at;
    if (at == "3down") return [SimPlaylistPrefsPage paneWidthForPageWidth:pageWidth(4)] - 1;
    if (step.want == 2) return pageWidth(2);
    return [SimPlaylistPrefsPage paneWidthForPageWidth:pageWidth(step.want) + kColumnHysteresis];
}

// 1c, in one turn and inside the open's count: the library sort field made first responder (enabled for it, as UI state
// only, and set back after), then the window widened to 3 and 4 columns, narrowed to 3 and back to 2 at its height as it
// was; after each, the page's layout report, whether the page still holds the same views, whether the field still has its
// editor with no end of editing, and whether a page shorter than the window shows from its top; at 3 and 4 a light render;
// back at 2, whether every view is where it was. The field's text is never changed, so letting it go saves and sorts
// nothing (librarySortPatternEditingEnded). Then the rest of 1.
void prefsColumns(PrefsRunPtr run) {
    try {
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        NSView *page = prefsPageOf(run->controller);
        NSScrollView *scroll = page.enclosingScrollView;
        if (!controls || !page || !scroll || !run->window) {
            note("prefs_columns", "index=%lu at=end field=0 took=0 enabled=0 ended=0", (unsigned long)run->index);
            prefsOpenClose(run);
            return;
        }
        [page layoutSubtreeIfNeeded];
        const CGFloat height = std::max<CGFloat>(controls.pageHeight, 100);
        NSArray<NSView *> *views = [page.subviews copy];
        NSMutableArray<NSValue *> *frames = [NSMutableArray arrayWithCapacity:views.count];
        for (NSView *view in views) [frames addObject:[NSValue valueWithRect:view.frame]];

        NSTextField *field = (NSTextField *)[controls viewWithIdentifier:SimPlaylistPrefsLibrarySortPatternId];
        const bool haveField = [field isKindOfClass:[NSTextField class]];
        const BOOL wasEnabled = haveField && field.enabled;
        auto ended = std::make_shared<unsigned>(0);
        id observer = nil;
        BOOL took = NO;
        NSResponder *editor = nil;
        if (haveField) {
            field.enabled = YES;
            observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSControlTextDidEndEditingNotification
                                                                         object:field
                                                                          queue:nil
                                                                     usingBlock:^(NSNotification *) {
                                                                         (*ended)++;
                                                                     }];
            took = [run->window makeFirstResponder:field];
            editor = run->window.firstResponder;
        }

        for (const PrefsColumnsStep &step : kPrefsColumnsSteps) {
            const CGFloat width = prefsColumnsWindowWidth(step);
            [run->window setContentSize:NSMakeSize(width, height)];
            [run->window layoutIfNeeded];
            const std::string name = std::string("cols_") + step.at;
            notePrefsLayout(*run, name.c_str(), [controls layoutReport]);
            bool same = page.subviews.count == views.count;
            for (NSUInteger i = 0; same && i < views.count; i++) same = page.subviews[i] == views[i];
            const bool editing = took && run->window.firstResponder == editor && [editor isKindOfClass:[NSText class]] &&
                                 ((NSText *)editor).delegate == (id)field && [(NSView *)editor isDescendantOf:field];
            const NSRect clip = scroll.contentView.bounds;
            const bool shorter = NSHeight(page.frame) < NSHeight(clip) - 0.5;
            const char *top = !shorter ? "-" : std::fabs(NSMinY(scroll.documentVisibleRect)) < 0.5 ? "1" : "0";
            const char *back = "-";
            if (step.want == 2) {
                bool where = same;
                for (NSUInteger i = 0; where && i < views.count; i++) {
                    const NSRect a = views[i].frame, b = frames[i].rectValue;
                    where = std::fabs(NSMinX(a) - NSMinX(b)) < 0.01 && std::fabs(NSMinY(a) - NSMinY(b)) < 0.01 &&
                            std::fabs(NSWidth(a) - NSWidth(b)) < 0.01 && std::fabs(NSHeight(a) - NSHeight(b)) < 0.01;
                }
                back = where ? "1" : "0";
            }
            note("prefs_columns",
                 "index=%lu at=%s want=%d window_w=%.0f clip_w=%.0f columns=%ld page_w=%.0f page_h=%.0f views=%d editor=%d "
                 "ended=%u top=%s back=%s",
                 (unsigned long)run->index, step.at, step.want, NSWidth(run->window.contentView.frame),
                 NSWidth(clip), (long)controls.columns, NSWidth(page.frame), controls.pageHeight, same ? 1 : 0,
                 editing ? 1 : 0, *ended, top, back);
            if (std::string(step.at) == "3" || std::string(step.at) == "4") {
                const std::string png = "prefs-cols" + std::to_string(step.want) + "-light.png";
                writePrefsPng(page, NSAppearanceNameAqua, png.c_str());
            }
        }

        if (haveField) {
            [run->window makeFirstResponder:nil];
            field.enabled = wasEnabled;
        }
        if (observer) [[NSNotificationCenter defaultCenter] removeObserver:observer];
        note("prefs_columns", "index=%lu at=end field=%d took=%d enabled=%d ended=%u", (unsigned long)run->index,
             haveField ? 1 : 0, took ? 1 : 0, wasEnabled ? 1 : 0, *ended);
        prefsOpenClose(run);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

// 1b. One case a hop, then the override off and the card again; then 1c and the rest of 1.
void prefsShellCase(PrefsRunPtr run) {
    try {
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        if (run->shellCase >= spl_probe::kPrefsShellCaseCount) {
            [run->controller probeShowShellCardInputs:nullptr gate:-1];
            prefsShellFitWindow(run, controls);
            notePrefsShell(*run, "back", controls, [run->controller probeShellCardInputs], [run->controller probeShellGateWanted]);
            prefsColumns(run);
            return;
        }
        const spl_probe::PrefsShellCase &shellCase = spl_probe::kPrefsShellCases[run->shellCase++];
        const simplaylist::ShellCardInputs inputs =
            spl_probe::prefsShellCaseInputs(shellCase, run->shellProfile, run->shellDate);
        [run->controller probeShowShellCardInputs:&inputs gate:shellCase.gate ? 1 : 0];
        prefsShellFitWindow(run, controls);
        const std::string page = std::string("shell_") + shellCase.name;
        notePrefsLayout(*run, page.c_str(), [controls layoutReport]);
        notePrefsShell(*run, shellCase.name, controls, inputs, shellCase.gate);
        NSView *view = prefsPageOf(run->controller);
        if (view && controls.shellCard) {
            const NSRect part = NSInsetRect(controls.shellCard.frame, -kPrefsShellRenderPad, -kPrefsShellRenderPad);
            const std::string light = "prefs-shell-" + std::string(shellCase.name) + "-light.png";
            const std::string dark = "prefs-shell-" + std::string(shellCase.name) + "-dark.png";
            writePrefsPng(view, NSAppearanceNameAqua, light.c_str(), part);
            writePrefsPng(view, NSAppearanceNameDarkAqua, dark.c_str(), part);
        } else {
            note("prefs_png", "status=failed reason=no_card file=prefs-shell-%s-light.png", shellCase.name);
        }
        afterMs(kPrefsHopMs, ^{
            prefsShellCase(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

void prefsFinish(const PrefsRunPtr &run, const char *status) {
    if (run->observer) {
        [[NSNotificationCenter defaultCenter] removeObserver:run->observer];
        run->observer = nil;
    }
    prefsCloseWindow(run->window);
    prefsCloseWindow(run->columnsWindow);
    run->controller = nil;
    run->columns = nil;
    if (run->overlaySet) {
        configOverlay().setOn(false);
        run->overlaySet = false;
        // The panels took the drive's values from the overlay; they read the real settings again.
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    g_recordConfigWrites.store(false, std::memory_order_relaxed);
    clearConfigWriteKeys();
    note("trial_end", "index=%lu kind=prefs status=%s elapsed_ms=%llu guard_stops=%u", (unsigned long)run->index, status,
         (nowNs() - run->startNs) / NSEC_PER_MSEC, g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

// The control's value before the drive, to set back: a pop-up's item, a checkbox's state, a slider's value.
NSInteger prefsControlValue(NSControl *control, simplaylist::PrefsControl::Kind kind) {
    switch (kind) {
        case simplaylist::PrefsControl::Kind::Popup:
            return ((NSPopUpButton *)control).indexOfSelectedItem;
        case simplaylist::PrefsControl::Kind::Checkbox:
            return ((NSButton *)control).state;
        case simplaylist::PrefsControl::Kind::Slider:
            return control.integerValue;
    }
    return 0;
}

void prefsSetControlValue(NSControl *control, simplaylist::PrefsControl::Kind kind, NSInteger value) {
    switch (kind) {
        case simplaylist::PrefsControl::Kind::Popup:
            [(NSPopUpButton *)control selectItemAtIndex:value];
            break;
        case simplaylist::PrefsControl::Kind::Checkbox:
            ((NSButton *)control).state = value;
            break;
        case simplaylist::PrefsControl::Kind::Slider:
            control.integerValue = value;
            break;
    }
}

// Another value than the one shown: the next item, the other state, 40 px more (or less at the top).
NSInteger prefsOtherValue(NSControl *control, simplaylist::PrefsControl::Kind kind, NSInteger value) {
    switch (kind) {
        case simplaylist::PrefsControl::Kind::Popup: {
            const NSInteger count = ((NSPopUpButton *)control).numberOfItems;
            return count > 0 ? (std::max<NSInteger>(value, 0) + 1) % count : 0;
        }
        case simplaylist::PrefsControl::Kind::Checkbox:
            return value == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        case simplaylist::PrefsControl::Kind::Slider:
            return value + 40 <= (NSInteger)((NSSlider *)control).maxValue ? value + 40 : value - 40;
    }
    return value;
}

bool prefsKindMatches(NSView *view, simplaylist::PrefsControl::Kind kind) {
    switch (kind) {
        case simplaylist::PrefsControl::Kind::Popup:
            return [view isKindOfClass:[NSPopUpButton class]];
        case simplaylist::PrefsControl::Kind::Checkbox:
            return [view isKindOfClass:[NSButton class]] && ![view isKindOfClass:[NSPopUpButton class]];
        case simplaylist::PrefsControl::Kind::Slider:
            return [view isKindOfClass:[NSSlider class]];
    }
    return false;
}

const char *prefsKindName(simplaylist::PrefsControl::Kind kind) {
    switch (kind) {
        case simplaylist::PrefsControl::Kind::Popup:
            return "popup";
        case simplaylist::PrefsControl::Kind::Checkbox:
            return "checkbox";
        case simplaylist::PrefsControl::Kind::Slider:
            return "slider";
    }
    return "-";
}

// Takes each key of a comma list out of the overlay.
void prefsRemoveFromOverlay(const std::string &keys) {
    size_t start = 0;
    while (start < keys.size()) {
        const size_t comma = keys.find(',', start);
        const std::string key = keys.substr(start, comma == std::string::npos ? std::string::npos : comma - start);
        if (!key.empty() && key != "-") configOverlay().remove(key);
        if (comma == std::string::npos) break;
        start = comma + 1;
    }
}

// Exercise both states of Group header spacing while Album spacing stays available.
const char *prefsSpacingEnabled(SimPlaylistPrefsControls *controls) {
    NSPopUpButton *group = controls.groupHeaderSpacingPopup;
    NSPopUpButton *album = controls.inlineAlbumSpacingPopup;
    if (!album.enabled || album.hidden || !group || group.hidden) return "none";
    return group.enabled ? "both" : "album";
}

void prefsRule(PrefsRunPtr run) {
    SimPlaylistPrefsControls *controls = [run->controller probeControls];
    NSPopUpButton *header = (NSPopUpButton *)[controls viewWithIdentifier:@"header_display_style"];
    if ([header isKindOfClass:[NSPopUpButton class]] && header.numberOfItems > 2) {
        const NSInteger original = header.indexOfSelectedItem;
        [controls enableSettingsForDisplayStyle:simplaylist::kDisplayStyleList];
        const NSInteger back = (NSInteger)spl_probe::prefsRuleBackStyle(original, header.numberOfItems);
        [header selectItemAtIndex:2];
        [NSApp sendAction:header.action to:header.target from:header];
        note("prefs_rule", "index=%lu header_display=2 spacing=%s", (unsigned long)run->index, prefsSpacingEnabled(controls));
        [header selectItemAtIndex:back];
        [NSApp sendAction:header.action to:header.target from:header];
        note("prefs_rule", "index=%lu header_display=%ld spacing=%s", (unsigned long)run->index, (long)back,
             prefsSpacingEnabled(controls));
        if (original >= 0 && back != original) {
            [header selectItemAtIndex:original];
            [NSApp sendAction:header.action to:header.target from:header];
        }
        [controls enableSettingsForDisplayStyle:controls.displayStylePopup.indexOfSelectedItem];
        configOverlay().remove(simplaylist_config::kHeaderDisplayStyle);
    } else {
        note("prefs_rule", "index=%lu header_display=- spacing=none", (unsigned long)run->index);
    }
    note("prefs_drive", "index=%lu rows=%zu driven=%u skipped=%u ok=%u", (unsigned long)run->index,
         simplaylist::kPrefsControlCount, run->driven, run->skipped, run->ok);
    prefsFinish(run, "ok");
}

// 2b. The group pattern's box: a tick and an untick, in the order the page's state gives.
constexpr unsigned kPrefsGroupClicks = 2;

// The overlay's group_presets as the click left it: its active preset's grouping_pattern_enabled (1, 0, or -1 for none)
// and grouping_pattern ("" for none), from the JSON itself.
struct PrefsStoredGroupPattern {
    bool inOverlay = false;
    int flag = -1;
    std::string pattern;
};

PrefsStoredGroupPattern prefsStoredGroupPattern() {
    PrefsStoredGroupPattern stored;
    std::string json;
    stored.inOverlay = configOverlay().isOn() && configOverlay().readString(simplaylist_config::kGroupPresets, &json);
    if (!stored.inOverlay) return stored;
    NSData *data = [@(json.c_str()) dataUsingEncoding:NSUTF8StringEncoding];
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![root isKindOfClass:[NSDictionary class]]) return stored;
    NSArray *presets = ((NSDictionary *)root)[@"presets"];
    NSNumber *active = ((NSDictionary *)root)[@"active_index"];
    if (![presets isKindOfClass:[NSArray class]]) return stored;
    const NSInteger index = [active isKindOfClass:[NSNumber class]] ? active.integerValue : 0;
    if (index < 0 || index >= (NSInteger)presets.count) return stored;
    NSDictionary *preset = presets[(NSUInteger)index];
    if (![preset isKindOfClass:[NSDictionary class]]) return stored;
    NSNumber *flag = preset[@"grouping_pattern_enabled"];
    if ([flag isKindOfClass:[NSNumber class]]) stored.flag = flag.boolValue ? 1 : 0;
    NSString *pattern = preset[@"grouping_pattern"];
    if ([pattern isKindOfClass:[NSString class]]) stored.pattern = pattern.UTF8String ?: "";
    return stored;
}

// After a click: the panels' detection again, as a timed trial waits for it (isSettled: a rebuild and groups_complete since
// the click, the draw after it and quiet), or the trial timeout.
void prefsWaitDetection(TimedTrial watch, uint64_t startNs, void (^done)(bool settled, uint64_t completions)) {
    const uint64_t now = nowNs();
    const TrialProgress progress = progressOf(watch, now);
    const bool settled = isSettled(progress);
    if (settled || now - startNs >= kTrialTimeoutNs) {
        done(settled, progress.completions);
        return;
    }
    afterMs(kSettledPollMs, ^{
        prefsWaitDetection(watch, startNs, done);
    });
}

void prefsGroupClick(PrefsRunPtr run) {
    try {
        if (run->clicks >= kPrefsGroupClicks) {
            // The panels hold the state from before the clicks again; the real store's presets read through at the end.
            configOverlay().remove(simplaylist_config::kGroupPresets);
            prefsRule(run);
            return;
        }
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        NSButton *box = controls.groupPatternCheckbox;
        NSTextField *field = controls.groupPatternField;
        if (!box || !field || [controls viewWithIdentifier:SimPlaylistPrefsGroupPatternCheckboxId] != box) {
            note("prefs_click", "index=%lu control=group_pattern found=0", (unsigned long)run->index);
            prefsRule(run);
            return;
        }
        if (!box.enabled) {
            note("prefs_click", "index=%lu control=group_pattern found=1 enabled=0", (unsigned long)run->index);
            prefsRule(run);
            return;
        }
        const bool on = box.state != NSControlStateValueOn;
        const std::string before = field.stringValue.UTF8String ?: "";
        TimedTrial watch;
        watch.rebuildsAtStart = g_rebuildsBegun.load(std::memory_order_relaxed);
        watch.completionsAtStart = g_completions.load(std::memory_order_relaxed);
        watch.drawsAtStart = g_drawCount;
        const uint64_t clickNs = nowNs();
        clearConfigWriteKeys();
        box.state = on ? NSControlStateValueOn : NSControlStateValueOff;
        [NSApp sendAction:box.action to:box.target from:box];
        const std::string keys = configWriteKeysText();
        clearConfigWriteKeys();
        const PrefsStoredGroupPattern stored = prefsStoredGroupPattern();
        const std::string shown = field.stringValue.UTF8String ?: "";
        const bool fieldEnabled = field.enabled;
        const bool kept = !before.empty() && stored.pattern == before;
        const bool prefilled = before.empty() && stored.pattern == (GroupPresetDefaultGroupingPattern.UTF8String ?: "");
        run->clicks++;
        prefsWaitDetection(watch, clickNs, ^(bool settled, uint64_t completions) {
            note("prefs_click",
                 "index=%lu control=group_pattern found=1 enabled=1 on=%d field_enabled=%d keys=%s in_overlay=%d flag=%s "
                 "pattern_set=%d field_same=%d kept=%d prefilled=%d completions=%llu settle=%s",
                 (unsigned long)run->index, on ? 1 : 0, fieldEnabled ? 1 : 0, keys.c_str(), stored.inOverlay ? 1 : 0,
                 stored.flag < 0 ? "-" : stored.flag ? "1" : "0", stored.pattern.empty() ? 0 : 1,
                 stored.pattern == shown ? 1 : 0, kept ? 1 : 0, prefilled ? 1 : 0, (unsigned long long)completions,
                 settled ? "ok" : "timeout");
            afterMs(kPrefsHopMs, ^{
                prefsGroupClick(run);
            });
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

// 2. One row of the drive, then the next after a hop; after the last, the group pattern's box (2b).
void prefsDriveRow(PrefsRunPtr run) {
    try {
        if (run->row >= simplaylist::kPrefsControlCount) {
            prefsGroupClick(run);
            return;
        }
        const simplaylist::PrefsControl &row = simplaylist::kPrefsControls[run->row++];
        if (spl_probe::prefsDriveSkips(row)) {
            run->skipped++;
            note("prefs_control", "index=%lu id=%s kind=%s skipped=acts_beyond_config", (unsigned long)run->index, row.id,
                 prefsKindName(row.kind));
        } else {
            run->driven++;
            NSView *view = [[run->controller probeControls] viewWithIdentifier:@(row.id)];
            if (!view || !prefsKindMatches(view, row.kind)) {
                note("prefs_control", "index=%lu id=%s kind=%s found=0 keys=- expect=%s ok=0 back=-", (unsigned long)run->index,
                     row.id, prefsKindName(row.kind), row.key);
            } else {
                NSControl *control = (NSControl *)view;
                const NSInteger original = prefsControlValue(control, row.kind);
                const int64_t widthBefore = simplaylist_config::getConfigInt(simplaylist_config::kGroupColumnWidth,
                                                                             simplaylist_config::kDefaultGroupColumnWidth);
                clearConfigWriteKeys();
                prefsSetControlValue(control, row.kind, prefsOtherValue(control, row.kind, original));
                [NSApp sendAction:control.action to:control.target from:control];
                const std::string keys = configWriteKeysText();
                const int64_t widthAfter = simplaylist_config::getConfigInt(simplaylist_config::kGroupColumnWidth,
                                                                            simplaylist_config::kDefaultGroupColumnWidth);
                const std::string expect = spl_probe::prefsDriveExpectedKeys(row, widthAfter != widthBefore);
                const bool ok = spl_probe::prefsDriveKeysMatch(expect, keys);
                if (ok) run->ok++;
                clearConfigWriteKeys();
                prefsSetControlValue(control, row.kind, original);
                [NSApp sendAction:control.action to:control.target from:control];
                const std::string back = configWriteKeysText();
                clearConfigWriteKeys();
                prefsRemoveFromOverlay(keys);
                prefsRemoveFromOverlay(back);
                note("prefs_control", "index=%lu id=%s kind=%s found=1 keys=%s expect=%s ok=%d back=%s",
                     (unsigned long)run->index, row.id, prefsKindName(row.kind), keys.c_str(), expect.c_str(), ok ? 1 : 0,
                     back.c_str());
            }
        }
        afterMs(kPrefsHopMs, ^{
            prefsDriveRow(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

void prefsStartDrive(PrefsRunPtr run) {
    if (!run->drive) {
        prefsFinish(run, "ok");
        return;
    }
    configOverlay().setOn(true);
    run->overlaySet = true;
    run->controller = [[SimPlaylistPreferencesController alloc] init];
    (void)run->controller.view;
    run->window = prefsWindow(run->controller, [run->controller probeControls].pageHeight);
    clearConfigWriteKeys();
    prefsDriveRow(run);
}

// 1, after the settle: the reports, the renders, Try JL Shell (1b), then prefsOpenClose.
void prefsOpenEnd(PrefsRunPtr run) {
    try {
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        SimPlaylistCustomColumnsControls *columns = [run->columns probeControls];
        if (controls) notePrefsLayout(*run, "main", [controls layoutReport]);
        if (columns) notePrefsLayout(*run, "columns", [columns layoutReport]);
        if (NSView *page = prefsPageOf(run->controller)) {
            writePrefsPng(page, NSAppearanceNameAqua, "prefs-main-light.png");
            writePrefsPng(page, NSAppearanceNameDarkAqua, "prefs-main-dark.png");
        }
        if (NSView *page = prefsPageOf(run->columns)) writePrefsPng(page, NSAppearanceNameAqua, "prefs-columns-light.png");
        if (!controls) {
            prefsOpenClose(run);
            return;
        }
        notePrefsShell(*run, "open", controls, [run->controller probeShellCardInputs], [run->controller probeShellGateWanted]);
        run->shellProfile = prefsShellProfile();
        run->shellDate = prefsShellSampleDate();
        run->shellCase = 0;
        afterMs(kPrefsHopMs, ^{
            prefsShellCase(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

// The rest of 1: both controllers gone, and the writes since the first creation, with jl_dependency's footprint again.
void prefsOpenClose(PrefsRunPtr run) {
    try {
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        SimPlaylistCustomColumnsControls *columns = [run->columns probeControls];
        if (run->observer) {
            [[NSNotificationCenter defaultCenter] removeObserver:run->observer];
            run->observer = nil;
        }
        prefsCloseWindow(run->window);
        prefsCloseWindow(run->columnsWindow);
        run->controller = nil;
        run->columns = nil;
        // A hop, so whatever the controllers' release leaves on the run loop runs before the count.
        afterMs(kPrefsHopMs, ^{
            const uint64_t writes = g_componentConfigWrites.load(std::memory_order_relaxed) - run->writesAtStart;
            const PrefsDepFootprint depAfter = prefsDependencyFootprint();
            const PrefsDepFootprint &depBefore = run->depBefore;
            note("prefs_dep",
                 "index=%lu keys_before=%s keys_after=%s keys_h_before=%s keys_h_after=%s folder_before=%s folder_after=%s "
                 "folder_h_before=%s folder_h_after=%s",
                 (unsigned long)run->index, depBefore.keys.c_str(), depAfter.keys.c_str(), depBefore.keysHash.c_str(),
                 depAfter.keysHash.c_str(), depBefore.folder.c_str(), depAfter.folder.c_str(), depBefore.folderHash.c_str(),
                 depAfter.folderHash.c_str());
            note("prefs_open", "index=%lu writes=%llu keys=%s field=%d editor=%d ended=%u columns=%d",
                 (unsigned long)run->index, (unsigned long long)writes, configWriteKeysText().c_str(), run->field ? 1 : 0,
                 run->editor ? 1 : 0, run->ended, columns ? 1 : 0);
            if (!controls) {
                prefsFinish(run, "no_page");
                return;
            }
            prefsStartDrive(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        prefsFinish(run, "error");
    }
}

// 1. Both pages opened, with the overlay off, and the header pattern field focused and let go.
void startPrefs(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<PrefsRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    run->drive = [spec[@"drive"] isKindOfClass:[NSNumber class]] && [spec[@"drive"] boolValue];
    note("trial_begin", "index=%lu kind=prefs drive=%d", (unsigned long)index, run->drive ? 1 : 0);
    clearConfigWriteKeys();
    g_recordConfigWrites.store(true, std::memory_order_relaxed);
    run->writesAtStart = g_componentConfigWrites.load(std::memory_order_relaxed);
    run->depBefore = prefsDependencyFootprint();
    try {
        run->controller = [[SimPlaylistPreferencesController alloc] init];
        (void)run->controller.view;  // loadView and loadSettings
        SimPlaylistPrefsControls *controls = [run->controller probeControls];
        run->window = prefsWindow(run->controller, controls.pageHeight);
        NSTextField *field = (NSTextField *)[controls viewWithIdentifier:SimPlaylistPrefsHeaderPatternId];
        run->field = [field isKindOfClass:[NSTextField class]];
        if (run->field) {
            std::weak_ptr<PrefsRun> weak = run;
            run->observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSControlTextDidEndEditingNotification
                                                                              object:field
                                                                               queue:nil
                                                                          usingBlock:^(NSNotification *) {
                                                                              if (auto held = weak.lock()) held->ended++;
                                                                          }];
            const BOOL took = [run->window makeFirstResponder:field];
            NSResponder *responder = run->window.firstResponder;
            run->editor = took && [responder isKindOfClass:[NSText class]] && ((NSText *)responder).delegate == (id)field;
            [run->window makeFirstResponder:nil];
        }
        run->columns = [[SimPlaylistCustomColumnsController alloc] init];
        (void)run->columns.view;
        run->columnsWindow = prefsWindow(run->columns, [run->columns probeControls].pageHeight);
        afterMs(kPrefsSettleMs, ^{
            prefsOpenEnd(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
        prefsFinish(run, "error");
    }
}

// 0. Before anything opens or counts, the launch's own work (D309): spl_probe::isPrefsLaunchSettled, looked at every
// kSettledPollMs, up to kTrialTimeoutNs, then one prefs_settle line. A timeout or an error goes on to the count all the
// same: what the launch still writes then counts against the open, and the line says why. The status trial waits the same
// way before its show and its storm (p9s-design C8), with its own tag, status_settle.
void waitForLaunchSettled(NSUInteger index, uint64_t startNs, const char *tag, dispatch_block_t then) {
    bool done = false;
    // As in waitUntilSettled: libdispatch isn't exception-transparent.
    try {
        NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
        const uint64_t now = nowNs();
        spl_probe::PrefsLaunchSettle settle;
        settle.changesPending = SimPlaylistCallbackManager::instance().changesPending();
        for (SimPlaylistController *controller in panels) {
            if ([controller probeEditWorkPending]) settle.workPending = true;
        }
        settle.panelSettled = isSettled(progressOf(TimedTrial(), now));
        const bool settled = spl_probe::isPrefsLaunchSettled(settle);
        if (settled || now - startNs >= kTrialTimeoutNs) {
            note(tag, "index=%lu status=%s waited_ms=%llu panels=%lu work=%d changes=%d quiet=%d",
                 (unsigned long)index, settled ? "ok" : "timeout", (now - startNs) / NSEC_PER_MSEC,
                 (unsigned long)panels.count, settle.workPending ? 1 : 0, settle.changesPending ? 1 : 0,
                 settle.panelSettled ? 1 : 0);
            done = true;
        }
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
        note(tag, "index=%lu status=error waited_ms=%llu", (unsigned long)index, (nowNs() - startNs) / NSEC_PER_MSEC);
        done = true;
    }
    if (done) {
        then();
        return;
    }
    afterMs(kSettledPollMs, ^{
        waitForLaunchSettled(index, startNs, tag, then);
    });
}

void runPrefsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        waitForLaunchSettled(index, nowNs(), "prefs_settle", ^{
            startPrefs(index, spec, next);
        });
    });
}

// --- Trial kind "group_pattern" (p9-design P9-5, N6, P9-D9, P9-D10): a group pattern decides where groups break. ---
//
// docs/OPEN_PATH_PROBE.md, "Group pattern". measure_open_path.sh --group-pattern runs it in its first launch on a fresh run
// copy with the 10k fixture active, and Scripts/fixtures/make_group_fixture.py makes the fixture outside the repo, under the
// probe root: one silent WAV and three cue sheets on it, with no personal data. Settings go through the config overlay, so
// nothing reaches config.sqlite: [GroupPreset savePresets:activeIndex:] goes through it, then
// SimPlaylistSettingsChangedNotification as Preferences posts it.
//   1. The fixture's cues, split, next, tagged (N6), through process_locations_async into a scratch playlist made active,
//      and a self-check of their tags. With other than 15 items or other than three artists on split's tracks, the
//      fixture is unsupported and the trial goes on to 3.
//   2. The trial's own preset (OpenPathProbeCore.h's kGroupTrialHeader, no subgroups) with the option off, then on
//      (kGroupTrialPattern), each in List, Rows and Grid: the panel's starts once it's quiet, group 0's header against
//      track 0's formatted with the header, the spec key's hash. Then back to the playlist active before, the scratch
//      playlist removed.
//   3. The invariant on the 10k and 50k fixtures, through detection itself: spec A (kInvariantHeader) and B (A's header
//      and " | %title%", grouped by A's header) give the same window and the same full layout, and each sampled B header
//      is its first track's; B with the option off has at least A's groups.
//   4. B through the overlay, and the 10k then the 50k fixture opened under it until quiet, so their layout files are
//      written under B's key for the next launch's hit (its plan's group_preset). The overlay stays on with B to the quit:
//      putting A back would make the panel write A's file over B's.
// Counts and hashes only: no tag text or path reaches the events file.
//
//   # trial_begin     index= kind=group_pattern fixture=given|none
//   # group_fixture   index= items= split_artists= split_album_artists= tagged_album_artist=0|1 fixture=ok|unsupported
//                     reason=-|missing|aborted|timeout|no_playlist
//   # group_pattern   index= on=0|1 style=list|rows|grid settle=ok|timeout shown=0|1 starts= groups= header0_ok=0|1
//                     spec_hash= gate=0|1
//   # group_invariant index= target=10k|50k status=ok|not_found|failed items= window_a= window_b= window_same=0|1 full_a=
//                     full_b= full_same=0|1 sampled= headers_ok= off_groups= off_ge=0|1 spec_a= spec_b=
//   # group_b_open    index= target=10k|50k settle=ok|timeout|not_found shown=0|1 groups= spec_hash=
//   # trial_end       index= kind=group_pattern status=ok|error fixture=ok|unsupported elapsed_ms= guard_stops=

constexpr int64_t kGroupLoadTimeoutMs = 20000;
constexpr const char *kGroupScratchName = "spl group fixture";

struct GroupRun {
    NSUInteger index = 0;
    NSDictionary *spec = nil;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    size_t previousActive = SIZE_MAX;
    size_t scratch = SIZE_MAX;
    metadb_handle_list items;
    bool loaded = false;
    bool supported = false;
    bool overlaySet = false;
    size_t step = 0;    // of the panel steps: on 0 then 1, each in List, Rows, Grid
    size_t target = 0;  // of the invariant's and B's targets: f10k, f50k
    simplaylist::TrackListPtr invariantTracks;  // the target's, while its full detections run
};
using GroupRunPtr = std::shared_ptr<GroupRun>;

// The run while the invariant's full detections are off main: their blocks capture no host object, and find it here. Main
// thread.
GroupRunPtr g_groupRun;

const char *const kGroupStyleNames[] = {"list", "rows", "grid"};
const long kGroupStyles[] = {simplaylist::kDisplayStyleList, simplaylist::kDisplayStyleRows, simplaylist::kDisplayStyleGrid};
constexpr size_t kGroupPanelSteps = 6;
NSString *const kGroupTargets[] = {@"f10k", @"f50k"};
const char *const kGroupTargetNames[] = {"10k", "50k"};

void groupInvariant(GroupRunPtr run);
void groupOpenB(GroupRunPtr run);

std::string groupFormat(const metadb_handle_ptr &track, const char *pattern) {
    titleformat_object::ptr script = simplaylist::TitleFormatHelper::compileWithFallback(pattern, nullptr);
    pfc::string8 text;
    track->format_title(nullptr, text, script, nullptr);
    return text.c_str();
}

std::vector<size_t> groupStartsOf(NSArray<NSNumber *> *starts) {
    std::vector<size_t> out;
    out.reserve(starts.count);
    for (NSNumber *start in starts) out.push_back((size_t)start.integerValue);
    return out;
}

// waitForPanelQuiet, with what it came to.
void groupWaitQuiet(uint64_t startNs, void (^done)(bool quiet)) {
    const uint64_t now = nowNs();
    const bool quiet = isSettled(progressOf(TimedTrial(), now));
    if (quiet || now - startNs >= kTrialTimeoutNs) {
        afterMs(kBetweenTrialsMs, ^{
            done(quiet);
        });
        return;
    }
    afterMs(kSettledPollMs, ^{
        groupWaitQuiet(startNs, done);
    });
}

// The trial's preset through the overlay, as Preferences saves one, and the panels told.
void groupInstallPreset(GroupRunPtr run, GroupPreset *preset) {
    if (!run->overlaySet) {
        configOverlay().setOn(true);
        run->overlaySet = true;
    }
    if (![GroupPreset savePresets:@[preset] activeIndex:0]) note("trial_error", "index=%lu reason=preset_not_saved", (unsigned long)run->index);
}

GroupPreset *groupTrialPreset(bool on) {
    GroupPreset *preset = [GroupPreset presetWithName:@"probe group pattern"];
    preset.headerPattern = @(spl_probe::kGroupTrialHeader);
    preset.groupingPattern = @(spl_probe::kGroupTrialPattern);
    preset.groupingPatternEnabled = on;
    return preset;
}

// The invariant's B as a preset: what the trial installs in its step 4 and a plan's group_preset pins.
GroupPreset *groupInvariantPresetB() {
    GroupPreset *preset = [GroupPreset presetWithName:@"probe invariant B"];
    preset.headerPattern = @(spl_probe::invariantHeaderB().c_str());
    preset.groupingPattern = @(spl_probe::kInvariantHeader);
    preset.groupingPatternEnabled = YES;
    preset.groupColumnPattern = @"[%album%]";
    preset.subgroups = @[[SubgroupDefinition subgroupWithPattern:@(spl_probe::kInvariantSubgroup) displayType:GroupDisplayTypeText]];
    return preset;
}

std::string groupSpecHash() {
    return formatted("%016llx", (unsigned long long)spl_probe::textHash(simplaylist::groupSpec(simplaylist::loadSettings()).key()));
}

void groupFinish(const GroupRunPtr &run, const char *status) {
    // The overlay stays on with what it holds (B, after step 4): see step 4. Only the panel steps' style goes, which a
    // trial that ended in its panel steps still has to tell the panels.
    configOverlay().remove(simplaylist_config::kDisplayStyle);
    if (run->overlaySet) [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    note("trial_end", "index=%lu kind=group_pattern status=%s fixture=%s elapsed_ms=%llu guard_stops=%u",
         (unsigned long)run->index, status, run->supported ? "ok" : "unsupported", (nowNs() - run->startNs) / NSEC_PER_MSEC,
         g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

// Back to the playlist active before, and the scratch playlist gone, if it's still the trial's.
void groupRemoveScratch(const GroupRunPtr &run) {
    auto manager = playlist_manager::get();
    if (run->previousActive != SIZE_MAX && run->previousActive < manager->get_playlist_count()) {
        manager->set_active_playlist(run->previousActive);
    }
    if (run->scratch != SIZE_MAX && run->scratch < manager->get_playlist_count()) {
        pfc::string8 name;
        manager->playlist_get_name(run->scratch, name);
        if (strcmp(name.c_str(), kGroupScratchName) == 0) manager->remove_playlist(run->scratch);
    }
    run->scratch = SIZE_MAX;
}

void groupPanelStep(GroupRunPtr run) {
    try {
        if (run->step >= kGroupPanelSteps) {
            configOverlay().remove(simplaylist_config::kDisplayStyle);
            groupRemoveScratch(run);
            afterMs(kFirstSettledPollMs, ^{
                groupInvariant(run);
            });
            return;
        }
        const bool on = run->step >= kGroupPanelSteps / 2;
        const size_t style = run->step % (kGroupPanelSteps / 2);
        groupInstallPreset(run, groupTrialPreset(on));
        configOverlay().writeInt(simplaylist_config::kDisplayStyle, kGroupStyles[style]);
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        afterMs(kFirstSettledPollMs, ^{
            groupWaitQuiet(nowNs(), ^(bool quiet) {
                try {
                    SimPlaylistController *controller = g_controller;
                    SimPlaylistView *view = controller.playlistView;
                    const std::vector<size_t> starts = groupStartsOf(view.groupStarts);
                    NSString *first = view.groupHeaders.firstObject;
                    const bool shown = controller && (size_t)[controller probeShownPlaylistIndex] == run->scratch;
                    bool headerOk = false;
                    if (first && run->items.get_count() > 0) {
                        headerOk = spl_probe::textHash(first.UTF8String ?: "") ==
                                   spl_probe::textHash(groupFormat(run->items[0], spl_probe::kGroupTrialHeader));
                    }
                    note("group_pattern", "index=%lu on=%d style=%s settle=%s shown=%d starts=%s groups=%zu header0_ok=%d spec_hash=%s gate=%d",
                         (unsigned long)run->index, on ? 1 : 0, kGroupStyleNames[style], quiet ? "ok" : "timeout", shown ? 1 : 0,
                         spl_probe::joinStarts(starts).c_str(), starts.size(), headerOk ? 1 : 0, groupSpecHash().c_str(),
                         spl_probe::groupFixtureGatePasses(starts, on) ? 1 : 0);
                    run->step++;
                    groupPanelStep(run);
                } catch (const std::exception &e) {
                    note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
                    groupRemoveScratch(run);
                    groupFinish(run, "error");
                }
            });
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        groupRemoveScratch(run);
        groupFinish(run, "error");
    }
}

void groupNoteFixture(const GroupRunPtr &run, size_t splitArtists, size_t splitAlbumArtists, bool taggedAlbumArtist,
                      const char *reason) {
    note("group_fixture", "index=%lu items=%zu split_artists=%zu split_album_artists=%zu tagged_album_artist=%d fixture=%s reason=%s",
         (unsigned long)run->index, run->items.get_count(), splitArtists, splitAlbumArtists, taggedAlbumArtist ? 1 : 0,
         run->supported ? "ok" : "unsupported", reason);
}

// 1's end: the items in, or nothing. Main thread.
void groupLoaded(GroupRunPtr run, const char *reason) {
    if (run->loaded) return;
    run->loaded = true;
    try {
        const size_t count = run->items.get_count();
        std::set<std::string> artists;
        std::set<std::string> albumArtists;
        bool taggedAlbumArtist = false;
        if (count >= spl_probe::kGroupFixtureSplitTracks) {
            for (size_t i = 0; i < spl_probe::kGroupFixtureSplitTracks; i++) {
                artists.insert(groupFormat(run->items[i], "%artist%"));
                const std::string albumArtist = groupFormat(run->items[i], "$meta(album artist)");
                if (!albumArtist.empty()) albumArtists.insert(albumArtist);
            }
        }
        if (count > spl_probe::kGroupFixtureGateEnd) {
            taggedAlbumArtist = !groupFormat(run->items[spl_probe::kGroupFixtureGateEnd], "$meta(album artist)").empty();
        }
        run->supported = strcmp(reason, "-") == 0 && spl_probe::groupFixtureSupported(count, artists.size());
        if (!run->supported) {
            groupNoteFixture(run, artists.size(), albumArtists.size(), taggedAlbumArtist, strcmp(reason, "-") == 0 ? "tags" : reason);
            groupInvariant(run);
            return;
        }
        auto manager = playlist_manager::get();
        run->scratch = manager->create_playlist(kGroupScratchName, pfc_infinite, pfc_infinite);
        if (run->scratch == SIZE_MAX) {
            run->supported = false;
            groupNoteFixture(run, artists.size(), albumArtists.size(), taggedAlbumArtist, "no_playlist");
            groupInvariant(run);
            return;
        }
        manager->playlist_add_items(run->scratch, run->items, pfc::bit_array_false());
        manager->set_active_playlist(run->scratch);
        groupNoteFixture(run, artists.size(), albumArtists.size(), taggedAlbumArtist, "-");
        afterMs(kFirstSettledPollMs, ^{
            groupWaitQuiet(nowNs(), ^(bool) {
                groupPanelStep(run);
            });
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        groupRemoveScratch(run);
        groupFinish(run, "error");
    }
}

class GroupFixtureNotify : public process_locations_notify {
public:
    explicit GroupFixtureNotify(GroupRunPtr run) : m_run(std::move(run)) {}
    void on_completion(metadb_handle_list_cref items) override {
        GroupRunPtr run = m_run;
        metadb_handle_list copy(items);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (run->loaded) return;
            run->items = copy;
            groupLoaded(run, "-");
        });
    }
    void on_aborted() override {
        GroupRunPtr run = m_run;
        dispatch_async(dispatch_get_main_queue(), ^{
            groupLoaded(run, "aborted");
        });
    }

private:
    GroupRunPtr m_run;
};

void startGroupPattern(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<GroupRun>();
    run->index = index;
    run->spec = spec;
    run->next = next;
    run->startNs = nowNs();
    NSString *fixture = stringField(spec, @"fixture");
    note("trial_begin", "index=%lu kind=group_pattern fixture=%s", (unsigned long)index, fixture.length > 0 ? "given" : "none");
    try {
        auto manager = playlist_manager::get();
        run->previousActive = manager->get_active_playlist();
        NSArray<NSString *> *names = @[@"split.cue", @"next.cue", @"tagged.cue"];
        pfc::string_list_impl paths;
        bool present = fixture.length > 0;
        for (NSString *name in names) {
            NSString *path = [fixture stringByAppendingPathComponent:name];
            if (!present || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
                present = false;
                break;
            }
            paths.add_item(path.fileSystemRepresentation);
        }
        if (!present) {
            groupLoaded(run, "missing");
            return;
        }
        pfc::list_t<const char *> pointers;
        for (t_size i = 0; i < paths.get_count(); i++) pointers.add_item(paths[i]);
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            pointers, playlist_incoming_item_filter_v2::op_flag_no_filter | playlist_incoming_item_filter_v2::op_flag_delay_ui,
            nullptr, nullptr, nullptr, fb2k::service_new<GroupFixtureNotify>(run));
        afterMs(kGroupLoadTimeoutMs, ^{
            groupLoaded(run, "timeout");
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
        groupFinish(run, "error");
    }
}

// 3: what detection makes of a fixture under A, B and B with its option off. Built on main, read off main in a place in
// the gate, as the background builder's reads are.
struct GroupInvariantWork {
    std::unique_ptr<simplaylist::BackgroundDetection> a;
    std::unique_ptr<simplaylist::BackgroundDetection> b;
    std::unique_ptr<simplaylist::BackgroundDetection> off;

    GroupInvariantWork(const simplaylist::TrackListPtr &tracks, const simplaylist::GroupSpec &specA,
                       const simplaylist::GroupSpec &specB, const simplaylist::GroupSpec &specOff)
        : a(std::make_unique<simplaylist::BackgroundDetection>(tracks, specA)),
          b(std::make_unique<simplaylist::BackgroundDetection>(tracks, specB)),
          off(std::make_unique<simplaylist::BackgroundDetection>(tracks, specOff)) {}
};

void groupInvariant(GroupRunPtr run) {
    try {
        if (run->target >= 2) {
            run->target = 0;
            groupOpenB(run);
            return;
        }
        const char *name = kGroupTargetNames[run->target];
        NSDictionary *fields = [run->spec[kGroupTargets[run->target]] isKindOfClass:[NSDictionary class]]
                                   ? run->spec[kGroupTargets[run->target]] : nil;
        std::string resolvedBy;
        const size_t playlist = fields ? resolvePlaylist(fields, &resolvedBy) : SIZE_MAX;
        if (playlist == SIZE_MAX) {
            note("group_invariant", "index=%lu target=%s status=not_found", (unsigned long)run->index, name);
            run->target++;
            groupInvariant(run);
            return;
        }
        simplaylist::GroupSpec specA;
        specA.headerPattern = spl_probe::kInvariantHeader;
        specA.subgroupPattern = spl_probe::kInvariantSubgroup;
        simplaylist::GroupSpec specB = specA;
        specB.headerPattern = spl_probe::invariantHeaderB();
        specB.groupPattern = spl_probe::kInvariantHeader;
        simplaylist::GroupSpec specOff = specB;
        specOff.groupPattern.clear();

        simplaylist::SdkPlaylistHost host;
        const simplaylist::TrackListPtr tracks = host.snapshotAt(playlist);
        const size_t count = tracks->count();
        simplaylist::GroupDetectionService detector;
        const simplaylist::GroupLayoutPtr windowA = detector.detectWindowNow(tracks, specA, count / 2, 64, 100);
        const simplaylist::GroupLayoutPtr windowB = detector.detectWindowNow(tracks, specB, count / 2, 64, 100);
        const bool windowSame = windowA && windowB && windowA->detectedBegin == windowB->detectedBegin &&
                                windowA->detectedEnd == windowB->detectedEnd &&
                                [windowA->groupStarts isEqualToArray:windowB->groupStarts];
        const size_t windowGroupsA = windowA ? windowA->groupStarts.count : 0;
        const size_t windowGroupsB = windowB ? windowB->groupStarts.count : 0;
        const std::string specHashA = formatted("%016llx", (unsigned long long)spl_probe::textHash(specA.key()));
        const std::string specHashB = formatted("%016llx", (unsigned long long)spl_probe::textHash(specB.key()));

        auto work = std::make_shared<simplaylist::GateHeld<GroupInvariantWork>>(simplaylist::hostShutdownGate(), tracks, specA,
                                                                              specB, specOff);
        const NSUInteger index = run->index;
        run->invariantTracks = tracks;
        g_groupRun = run;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            __block simplaylist::GroupLayoutPtr fullA, fullB, fullOff;
            const bool finished = simplaylist::runGuarded("Group invariant", ^{
                if (!*work) return;
                const simplaylist::Cancelled quitting = [] { return simplaylist::hostIsShuttingDown(); };
                fullA = work->value().a->run(simplaylist::kDetectionChunk, quitting);
                fullB = work->value().b->run(simplaylist::kDetectionChunk, quitting);
                fullOff = work->value().off->run(simplaylist::kDetectionChunk, quitting);
            });
            const simplaylist::GroupLayoutPtr a = fullA, b = fullB, off = fullOff;
            // Captures no part of the work, nor any host object: its place in the gate would then wait for main.
            dispatch_async(dispatch_get_main_queue(), ^{
                GroupRunPtr run = g_groupRun;
                g_groupRun = nullptr;
                if (!run) return;
                const simplaylist::TrackListPtr tracks = run->invariantTracks;
                run->invariantTracks = nullptr;
                try {
                    if (!finished || !a || !b || !off || !tracks) {
                        note("group_invariant", "index=%lu target=%s status=failed items=%zu", (unsigned long)index, name, count);
                    } else {
                        const bool fullSame = [a->groupStarts isEqualToArray:b->groupStarts];
                        const std::vector<size_t> sampled = spl_probe::sampledGroups(b->groupStarts.count);
                        size_t headersOk = 0;
                        // The tracks the snapshot holds, which the playlist may no longer: the sampled ones are read from it.
                        const metadb_handle_list &handles = simplaylist::handlesOf(*tracks);
                        titleformat_object::ptr headerB =
                            simplaylist::TitleFormatHelper::compileWithFallback(spl_probe::invariantHeaderB().c_str(), nullptr);
                        for (size_t g : sampled) {
                            const size_t start = (size_t)b->groupStarts[g].integerValue;
                            if (start >= handles.get_count()) continue;
                            pfc::string8 text;
                            handles[start]->format_title(nullptr, text, headerB, nullptr);
                            if (spl_probe::textHash(text.c_str()) == spl_probe::textHash(b->groupHeaders[g].UTF8String ?: "")) {
                                headersOk++;
                            }
                        }
                        note("group_invariant",
                             "index=%lu target=%s status=ok items=%zu window_a=%zu window_b=%zu window_same=%d full_a=%lu full_b=%lu full_same=%d sampled=%zu headers_ok=%zu off_groups=%lu off_ge=%d spec_a=%s spec_b=%s",
                             (unsigned long)index, name, count, windowGroupsA, windowGroupsB, windowSame ? 1 : 0,
                             (unsigned long)a->groupStarts.count, (unsigned long)b->groupStarts.count, fullSame ? 1 : 0,
                             sampled.size(), headersOk, (unsigned long)off->groupStarts.count,
                             off->groupStarts.count >= a->groupStarts.count ? 1 : 0, specHashA.c_str(), specHashB.c_str());
                    }
                } catch (const std::exception &e) {
                    note("trial_error", "index=%lu reason=%s", (unsigned long)index, e.what());
                }
                run->target++;
                groupInvariant(run);
            });
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        groupFinish(run, "error");
    }
}

// 4: B through the overlay, then each fixture opened under it until the panel is quiet.
void groupOpenB(GroupRunPtr run) {
    try {
        if (run->target == 0) {
            groupInstallPreset(run, groupInvariantPresetB());
            [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        }
        if (run->target >= 2) {
            groupFinish(run, "ok");
            return;
        }
        const char *name = kGroupTargetNames[run->target];
        NSDictionary *fields = [run->spec[kGroupTargets[run->target]] isKindOfClass:[NSDictionary class]]
                                   ? run->spec[kGroupTargets[run->target]] : nil;
        std::string resolvedBy;
        const size_t playlist = fields ? resolvePlaylist(fields, &resolvedBy) : SIZE_MAX;
        if (playlist == SIZE_MAX) {
            note("group_b_open", "index=%lu target=%s settle=not_found shown=0 groups=0 spec_hash=-", (unsigned long)run->index, name);
            run->target++;
            groupOpenB(run);
            return;
        }
        auto manager = playlist_manager::get();
        if (manager->get_active_playlist() != playlist) manager->set_active_playlist(playlist);
        afterMs(kFirstSettledPollMs, ^{
            groupWaitQuiet(nowNs(), ^(bool quiet) {
                SimPlaylistController *controller = g_controller;
                const bool shown = controller && (size_t)[controller probeShownPlaylistIndex] == playlist;
                note("group_b_open", "index=%lu target=%s settle=%s shown=%d groups=%lu spec_hash=%s", (unsigned long)run->index,
                     name, quiet ? "ok" : "timeout", shown ? 1 : 0, (unsigned long)controller.playlistView.groupStarts.count,
                     groupSpecHash().c_str());
                run->target++;
                groupOpenB(run);
            });
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        groupFinish(run, "error");
    }
}

void runGroupPatternTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        startGroupPattern(index, spec, next);
    });
}

// A plan's group_preset (P9-5 step 7), before any panel reads its settings: the invariant's B pinned as group_presets for the
// whole launch (ConfigOverlay's pinString), so --edits and --shadow run under it with nothing written to config.sqlite.
void applyGroupPreset(id field) {
    if (!field) return;
    NSString *value = [field isKindOfClass:[NSString class]] ? (NSString *)field : nil;
    switch (spl_probe::groupPresetPlan(value ? std::string(value.UTF8String ?: "") : std::string("?"))) {
        case spl_probe::GroupPresetPlan::None:
            return;
        case spl_probe::GroupPresetPlan::Unknown:
            note("group_preset", "status=unknown");
            return;
        case spl_probe::GroupPresetPlan::Invariant:
            break;
    }
    NSString *json = [GroupPreset presetsToJSON:@[groupInvariantPresetB()] activeIndex:0];
    if (!json) {
        note("group_preset", "name=invariant status=failed");
        return;
    }
    configOverlay().pinString(simplaylist_config::kGroupPresets, json.UTF8String);
    note("group_preset", "name=invariant status=pinned spec_hash=%s", groupSpecHash().c_str());
}

// --- Trial kind "sort" (p9-design P9-7, N3, N13, N14): a click on a column header sorts the panel's playlist. ---
//
// docs/OPEN_PATH_PROBE.md, "Header sort". measure_open_path.sh --sort runs it on a fresh run copy with the 10k fixture
// active, in one of four variants, the plan's "variant":
//   main        the 10k and 50k fixtures at a deep anchor, then a 200k scratch playlist ("spl sort 200k": the 50k fixture's
//               tracks four times over, made in the run copy and removed by the trial). Each list is opened, scrolled to
//               three quarters of its tracks, sorted by a real click on its column's cell (-probeClickHeaderColumn:, a
//               mouseDown: and mouseUp: on the header bar), clicked again (descending), undone twice with Cmd+Z through the
//               view's performKeyEquivalent: (the probe's undo path, as undo_bound and listops send it), sorted by the menu's
//               Sort Descending through the item's action, and undone with the menu's Undo Sort. The 10k list also has a
//               click on a column that can't sort (Playing) and a double click; the 200k one a probe lock with
//               filter_reorder (playlist_lock_install, playlist.h:197) and a click under it, and a click with one track
//               added right after it, which the sort drops. A fixture is put back if it doesn't end in its starting order.
//   bound       bound-pair's panels (Scripts/layouts/bound-pair.txt) with the 10k fixture active: the panel bound to the
//               50k fixture sorts it by a click on its own header, and its Cmd+Z undoes it; the 10k fixture is untouched.
//   quit        the 200k scratch playlist made and opened; every art load out back, overscan's too, and the rechecks
//               stopped as a plan's end stops them (F2: so the quit's wait is the sort's alone); its order hash noted, a
//               click, and the trial ends as soon as the sort's work is in the host (sort_order_b): the plan's quit comes
//               while it runs (N3).
//   quit_check  the second launch on that copy: the scratch playlist's order hash noted, then it's removed.
// The column is the panel's built-in title, else artist, else the first that can sort, logged by kind only. Each step
// waits until the panel's sort is back, nothing noted waits for its flush and the panel is settled (SortSettle). A sort
// step's result is checked on its own, off main, in a place in the shutdown gate: the host's v2 sort on the list as it now
// is, in the step's direction, must give the identity. While a sort's order is out a 1 ms timer on main measures the
// longest gap (MainGapTicks); at each draw after its reorder, up to 50 visible detected groups' headers are held to a fresh
// format of their first track's (stale draws); for an undo step (Cmd+Z, Undo Sort), at each draw after the undo was sent.
// own_windows is how many of the step's opens were the panel's own reorder opening a window (P9-8; 0 throughout with the
// plan's "own_window": false). Hashes and counts only: no path, name, pattern or tag text in the file.
//
//   # trial_begin  index= kind=sort variant= ...
//   # sort_target  index= target=10k|50k|200k status=ok|not_found|too_short items= column= kind= menu=
//   # sort_step    index= step= name= target= driven=0|1 why= snapshots= applies= result= order= count= undo=0|1 redo=0|1
//                  active= mark_col=same|other|- mark_desc= mark_undo= ind_col= ind_desc= menu= groups_before= groups_after=
//                  top_before= top_after= main_gap_ms= first_grouped_ms= stale_draws= stale_ms= stale_checked= own_windows=
//                  verified=1|0|- descending=0|1|- a_order= settle=ok|timeout waited_ms= put_back=-|same|restored|replaced
//   # sort_quit    index= count= order= order_begun=0|1 running=0|1 waited_ms= loads_out= rechecks_out= art_waited_ms=
//   # sort_quit_check index= found=0|1 count= order= removed=0|1
//   # trial_end    index= kind=sort variant= status=ok|error elapsed_ms= steps= driven= not_driven= guard_stops= finder_acts=
//                  left=

constexpr const char *kSortScratchName = "spl sort 200k";
constexpr size_t kSortScratchRepeats = 4;
constexpr int64_t kSortPollMs = 5;
constexpr size_t kSortStaleGroups = 50;
// A cold 200k format pass is seconds (p9-design section 4), and a step waits for validation after it too.
constexpr uint64_t kSortStepTimeoutNs = 120 * NSEC_PER_SEC;
// How long the quit variant waits for the sort's work to reach the host before it ends anyway.
constexpr uint64_t kSortQuitWaitNs = 10 * NSEC_PER_SEC;
// How long the quit variant waits for the art loads and rechecks out before its click, as long as a plan's end waits for
// loads: a cover's host call on the music share has stayed in for seconds (D303's runs: up to about 45 s).
constexpr uint64_t kSortQuitArtWaitNs = kTrialTimeoutNs;

// What the trial reads of the product's sort marks, from mark(): sort_snapshot_b (a sort asked for past the commands'
// gate and lock), sort_apply_e (its order back on main, with ColumnSortResult in a), sort_order_b (its work in the host)
// and sort_reorder_e (its reorder done, on main).
std::atomic<uint64_t> g_sortSnapshots{0};
std::atomic<uint64_t> g_sortApplies{0};
std::atomic<int32_t> g_sortLastApply{-1};
std::atomic<uint64_t> g_sortOrdersBegun{0};
std::atomic<uint64_t> g_sortReorderNs{0};

// The draws after a step's reorder, while a step watches them (main thread).
struct SortDrawWatch {
    bool on = false;
    __weak SimPlaylistView *view = nil;
    size_t playlist = SIZE_MAX;
    titleformat_object::ptr header;
    uint64_t sinceNs = 0;  // the step's start: only a reorder after it counts
    uint64_t undoNs = 0;   // an undo step's: when its Cmd+Z or Undo Sort was sent, which stands for the reorder (P9-8)
    uint64_t reorderNs = 0;
    unsigned draws = 0;
    unsigned staleDraws = 0;
    unsigned checked = 0;
    uint64_t firstGroupedNs = 0;
    uint64_t firstFreshNs = 0;
};
SortDrawWatch g_sortDraws;

// From onDraw. Each visible detected group's header against its first track's, formatted now with the panel's header
// pattern, at most kSortStaleGroups.
void noteSortDraw(SimPlaylistView *view, uint64_t t) {
    SortDrawWatch &watch = g_sortDraws;
    if (!watch.on || view != watch.view || watch.playlist == SIZE_MAX || watch.header.is_empty()) return;
    const uint64_t reorderNs = std::max(g_sortReorderNs.load(std::memory_order_relaxed), watch.undoNs);
    if (reorderNs <= watch.sinceNs || t < reorderNs) return;
    watch.reorderNs = reorderNs;
    watch.draws++;
    NSArray<NSNumber *> *starts = view.groupStarts;
    NSArray<NSString *> *headers = view.groupHeaders;
    if (starts.count > 0 && watch.firstGroupedNs == 0) watch.firstGroupedNs = t;
    const NSRect visible = view.visibleRect;
    const NSInteger firstRow = [view rowAtPoint:NSMakePoint(NSMidX(visible), NSMinY(visible) + 1)];
    const NSInteger lastRow = [view rowAtPoint:NSMakePoint(NSMidX(visible), NSMaxY(visible) - 1)];
    std::vector<NSInteger> groups;
    for (NSInteger row = std::max<NSInteger>(firstRow, 0); row <= lastRow && groups.size() < kSortStaleGroups; row++) {
        const NSInteger group = [view groupIndexForRow:row];
        if (group < 0 || (!groups.empty() && groups.back() == group)) continue;
        groups.push_back(group);
    }
    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(watch.playlist);
    unsigned stale = 0;
    for (NSInteger group : groups) {
        if ((NSUInteger)group >= starts.count || (NSUInteger)group >= headers.count || ![view isGroupDetected:group]) continue;
        const size_t start = (size_t)starts[(NSUInteger)group].integerValue;
        metadb_handle_ptr handle;
        if (start >= count || !manager->playlist_get_item_handle(handle, watch.playlist, start)) continue;
        pfc::string8 fresh;
        handle->format_title(nullptr, fresh, watch.header, nullptr);
        watch.checked++;
        if (strcmp(fresh.c_str(), headers[(NSUInteger)group].UTF8String ?: "") != 0) stale++;
    }
    if (stale > 0) {
        watch.staleDraws++;
    } else if (watch.firstFreshNs == 0) {
        watch.firstFreshNs = t;
    }
}

// The main thread's longest gap while a sort's order is out: a 1 ms timer on the main queue.
struct SortGapWatch {
    dispatch_source_t timer = nil;
    MainGapTicks ticks;
};
SortGapWatch g_sortGap;  // main thread

void startSortGapWatch() {
    if (g_sortGap.timer) return;
    g_sortGap.ticks = MainGapTicks();
    g_sortGap.ticks.tick(nowNs());
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_MSEC), NSEC_PER_MSEC, 0);
    dispatch_source_set_event_handler(timer, ^{
        g_sortGap.ticks.tick(nowNs());
    });
    g_sortGap.timer = timer;
    dispatch_resume(timer);
}

uint64_t stopSortGapWatch() {
    if (!g_sortGap.timer) return 0;
    g_sortGap.ticks.tick(nowNs());
    dispatch_source_cancel(g_sortGap.timer);
    g_sortGap.timer = nil;
    return g_sortGap.ticks.mostNs;
}

// A lock that refuses reordering and nothing else, as an autoplaylist's would (playlist.h:9-64). Not final:
// fb2k::service_new derives service_impl_t from it.
class SortProbeLock : public playlist_lock {
public:
    bool query_items_add(t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) override { return true; }
    bool query_items_reorder(const t_size *, t_size) override { return false; }
    bool query_items_remove(const bit_array &, bool) override { return true; }
    bool query_item_replace(t_size, const metadb_handle_ptr &, const metadb_handle_ptr &) override { return true; }
    bool query_playlist_rename(const char *, t_size) override { return true; }
    bool query_playlist_remove() override { return true; }
    bool execute_default_action(t_size) override { return false; }
    void on_playlist_index_change(t_size) override {}
    void on_playlist_remove() override {}
    void get_lock_name(pfc::string_base &out) override { out = "SimPlaylist probe sort lock"; }
    void show_ui() override {}
    t_uint32 get_filter_mask() override { return playlist_lock::filter_reorder; }
};

// The independent check's work, in its place in the shutdown gate: the list as it now is, the column's sort pattern
// compiled, and an abort of its own.
struct SortCheckWork {
    metadb_handle_list handles;
    titleformat_object::ptr script;
    int direction = 1;
    abort_callback_impl abort;

    SortCheckWork(metadb_handle_list list, titleformat_object::ptr compiled, int sortDirection)
        : handles(std::move(list)), script(std::move(compiled)), direction(sortDirection) {}
};

struct SortTarget {
    const char *name = "-";
    NSString *field = nil;  // the plan's f10k or f50k; nil for the scratch playlist
    GUID guid = {};
    bool found = false;
    bool scratch = false;
    metadb_handle_list original;  // its tracks when it was first opened, for the put-back
    bool originalTaken = false;
    uint64_t startOrder = 0;
    NSInteger column = -1;
    std::string kind = "-";
    std::string pattern;
};

struct SortRun;

struct SortStep {
    enum Kind { Plain, Sort };
    const char *name;
    int target;  // index into the run's targets, -1 for none
    Kind kind;
    bool descending;  // a sort step's: which way it must leave the list
    std::function<std::string(SortRun &, SimPlaylistController *)> run;
};

struct SortRun {
    NSUInteger index = 0;
    NSDictionary *spec = nil;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    std::string variant = "main";
    std::vector<SortTarget> targets;
    std::vector<SortStep> steps;
    size_t step = 0;
    GUID start = {};
    bool hasStart = false;
    __weak SimPlaylistController *panel = nil;  // the panel that sorts: the first one, or in bound the one on the 50k fixture
    NSResponder *responderBefore = nil;
    bool responderTaken = false;
    service_ptr_t<playlist_lock> lock;
    GUID lockedGuid = {};
    bool locked = false;
    // The step under way.
    uint64_t stepNs = 0;
    uint64_t snapshotsAtStep = 0;
    uint64_t appliesAtStep = 0;
    NSInteger ownWindowsAtStep = 0;
    unsigned groupsBefore = 0;
    NSInteger topBefore = -1;
    std::string menu = "-";
    std::string why;
    std::string putBack = "-";
    SortSettle settle;
    // The trial.
    unsigned driven = 0;
    unsigned notDriven = 0;
    unsigned noted = 0;
    uint64_t finderActsAtStart = 0;
    bool finished = false;
    // The quit variant's art wait before its click (F2): the loads and rechecks still out when it ended, and its length.
    NSUInteger quitLoadsOut = 0;
    NSUInteger quitRechecksOut = 0;
    uint64_t quitArtWaitedNs = 0;
};
using SortRunPtr = std::shared_ptr<SortRun>;

size_t sortIndexOf(const GUID &guid) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    return manager->find_playlist_by_guid(guid);
}

size_t sortTargetIndex(const SortRun &run, int target) {
    if (target < 0 || (size_t)target >= run.targets.size() || !run.targets[(size_t)target].found) return SIZE_MAX;
    return sortIndexOf(run.targets[(size_t)target].guid);
}

// FNV over the playlist's tracks' location hashes, in order, as listops' order is.
uint64_t sortOrderOf(size_t playlist, size_t *outCount) {
    *outCount = 0;
    if (playlist == SIZE_MAX) return 0;
    metadb_handle_list items;
    playlist_manager::get()->playlist_get_all_items(playlist, items);
    std::vector<uint64_t> locations;
    locations.reserve(items.get_count());
    for (size_t i = 0; i < items.get_count(); i++) {
        const playable_location &location = items[i]->get_location();
        locations.push_back(locationHash(location.get_path(), location.get_subsong()));
    }
    *outCount = items.get_count();
    return orderHash(locations);
}

// The panel's sort menu for its column, as the trial reads it: "A+*_D+_U+" (sortMenuText).
std::string sortMenuOf(SimPlaylistController *panel, NSInteger column) {
    std::vector<SortMenuItemSeen> seen;
    for (NSMenuItem *item in [panel probeSortMenuItemsForColumn:column]) {
        SortMenuItemSeen one;
        one.kind = item.tag == 0 ? 'A' : item.tag == 1 ? 'D' : 'U';
        one.enabled = item.enabled;
        one.checked = item.state == NSControlStateValueOn;
        seen.push_back(one);
    }
    return sortMenuText(seen);
}

SortTarget *sortTargetOf(SortRun &run, int target) {
    if (target < 0 || (size_t)target >= run.targets.size()) return nullptr;
    return &run.targets[(size_t)target];
}

// What a tab click does: the host makes it active.
std::string sortActivate(SortRun &run, int target) {
    const size_t at = sortTargetIndex(run, target);
    if (at == SIZE_MAX) return "no_playlist";
    playlist_manager::get()->set_active_playlist(at);
    return "";
}

// Three quarters down its tracks, and its starting order and column taken, the first time.
std::string sortDeep(SortRun &run, SimPlaylistController *panel, int target) {
    SortTarget *t = sortTargetOf(run, target);
    const size_t at = sortTargetIndex(run, target);
    if (!t || at == SIZE_MAX) return "no_playlist";
    if ((size_t)[panel probeShownPlaylistIndex] != at) return "not_shown";
    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(at);
    if (count < 2) return "too_short";
    [panel probeScrollToPlaylistIndex:(NSInteger)(count * 3 / 4) offset:0];
    if (!t->originalTaken) {
        manager->playlist_get_all_items(at, t->original);
        t->originalTaken = true;
        size_t unused = 0;
        t->startOrder = sortOrderOf(at, &unused);
    }
    NSString *kind = nil;
    NSString *pattern = nil;
    t->column = [panel probeSortColumnKind:&kind pattern:&pattern];
    t->kind = kind.UTF8String ?: "-";
    t->pattern = pattern.UTF8String ?: "";
    note("sort_target", "index=%lu target=%s status=%s items=%lu column=%ld kind=%s menu=%s", (unsigned long)run.index, t->name,
         t->column < 0 ? "no_column" : "ok", (unsigned long)count, (long)t->column, t->kind.c_str(),
         t->column < 0 ? "none" : sortMenuOf(panel, t->column).c_str());
    return t->column < 0 ? "no_column" : "";
}

std::string sortClick(SortRun &run, SimPlaylistController *panel, int target, NSInteger clickCount = 1) {
    SortTarget *t = sortTargetOf(run, target);
    if (!t || t->column < 0) return "no_column";
    run.menu = sortMenuOf(panel, t->column);
    return [panel probeClickHeaderColumn:t->column clickCount:clickCount travel:0] ? "" : "no_header";
}

// A press and release, then a second with clickCount 2, as AppKit sends a double click.
std::string sortDoubleClick(SortRun &run, SimPlaylistController *panel, int target) {
    const std::string why = sortClick(run, panel, target, 1);
    if (!why.empty()) return why;
    return sortClick(run, panel, target, 2);
}

std::string sortClickUnsortable(SortRun &run, SimPlaylistController *panel) {
    const NSInteger column = [panel probeUnsortableColumn];
    if (column < 0) return "no_column";
    return [panel probeClickHeaderColumn:column clickCount:1 travel:0] ? "" : "no_header";
}

// A sort item's action, as the menu sends it when it's clicked: tag 0 ascending, 1 descending, 2 Undo Sort.
std::string sortMenuItem(SortRun &run, SimPlaylistController *panel, int target, NSInteger tag) {
    SortTarget *t = sortTargetOf(run, target);
    if (!t || t->column < 0) return "no_column";
    run.menu = sortMenuOf(panel, t->column);
    for (NSMenuItem *item in [panel probeSortMenuItemsForColumn:t->column]) {
        if (item.tag != tag) continue;
        if (!item.enabled) return "item_disabled";
        if (tag == 2) g_sortDraws.undoNs = nowNs();
        return [NSApp sendAction:item.action to:item.target from:item] ? "" : "action_not_sent";
    }
    return "no_item";
}

// Cmd+Z through performKeyEquivalent:, which takes it only from the window's first responder: the probe's undo path, as
// listops' and undo_bound's. Whatever held that before goes back at the end.
std::string sortUndoKey(SortRun &run, SimPlaylistController *panel) {
    SimPlaylistView *view = panel.playlistView;
    NSWindow *window = view.window;
    if (!window) return "no_window";
    if (!run.responderTaken) {
        run.responderBefore = window.firstResponder;
        run.responderTaken = true;
    }
    if (window.firstResponder != view) [window makeFirstResponder:view];
    if (window.firstResponder != view) return "not_first_responder";
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:NSEventModifierFlagCommand
                                     timestamp:NSProcessInfo.processInfo.systemUptime
                                  windowNumber:window.windowNumber
                                       context:nil
                                    characters:@"z"
                   charactersIgnoringModifiers:@"z"
                                     isARepeat:NO
                                       keyCode:6];
    g_sortDraws.undoNs = nowNs();
    return [view performKeyEquivalent:event] ? "" : "key_not_taken";
}

// The 50k fixture's tracks four times over, in a playlist of the trial's own at the end, in the run copy only.
std::string sortMakeScratch(SortRun &run, int target, int source) {
    SortTarget *t = sortTargetOf(run, target);
    const size_t from = sortTargetIndex(run, source);
    playlist_manager_v5::ptr manager5;
    if (!t || from == SIZE_MAX) return "no_fixture";
    if (!playlist_manager_v5::tryGet(manager5)) return "no_playlist_guids";
    auto manager = playlist_manager::get();
    metadb_handle_list one;
    manager->playlist_get_all_items(from, one);
    if (one.get_count() == 0) return "no_fixture";
    metadb_handle_list all;
    all.prealloc(one.get_count() * kSortScratchRepeats);
    for (size_t r = 0; r < kSortScratchRepeats; r++) all.add_items(one);
    const size_t made = manager->create_playlist(kSortScratchName, pfc_infinite, pfc_infinite);
    if (made == SIZE_MAX) return "create_failed";
    t->guid = manager5->playlist_get_guid(made);
    t->found = true;
    manager->playlist_add_items(made, all, pfc::bit_array_false());
    return "";
}

// The scratch playlist removed, if it's still there, and the playlist active at the start active again.
std::string sortRemoveScratch(SortRun &run, int target) {
    auto manager = playlist_manager::get();
    if (run.hasStart) {
        const size_t start = sortIndexOf(run.start);
        if (start != SIZE_MAX) manager->set_active_playlist(start);
    }
    const size_t at = sortTargetIndex(run, target);
    if (at == SIZE_MAX) return "no_playlist";
    return manager->remove_playlist(at) ? "" : "remove_refused";
}

std::string sortInstallLock(SortRun &run, int target) {
    const size_t at = sortTargetIndex(run, target);
    if (at == SIZE_MAX) return "no_playlist";
    service_ptr_t<playlist_lock> lock = fb2k::service_new<SortProbeLock>();
    if (!playlist_manager::get()->playlist_lock_install(at, lock)) return "lock_refused";
    run.lock = lock;
    run.lockedGuid = run.targets[(size_t)target].guid;
    run.locked = true;
    return "";
}

std::string sortRemoveLock(SortRun &run) {
    if (!run.locked) return "no_lock";
    const size_t at = sortIndexOf(run.lockedGuid);
    if (at != SIZE_MAX) playlist_manager::get()->playlist_lock_uninstall(at, run.lock);
    run.locked = false;
    run.lock.release();
    return "";
}

// A click, and right after it, in the same turn, one more track at the end: the sort's order comes back to a playlist
// that changed, which the sort drops (P9-D11 step 5).
std::string sortClickThenAdd(SortRun &run, SimPlaylistController *panel, int target) {
    const std::string why = sortClick(run, panel, target);
    if (!why.empty()) return why;
    const size_t at = sortTargetIndex(run, target);
    SortTarget *t = sortTargetOf(run, target);
    if (at == SIZE_MAX || !t || t->original.get_count() == 0) return "no_playlist";
    playlist_manager::get()->playlist_add_items(at, pfc::list_single_ref_t<metadb_handle_ptr>(t->original[0]),
                                                pfc::bit_array_false());
    return "";
}

// The track sortClickThenAdd added, taken off the end again.
std::string sortRemoveLast(SortRun &run, int target) {
    const size_t at = sortTargetIndex(run, target);
    if (at == SIZE_MAX) return "no_playlist";
    auto manager = playlist_manager::get();
    const size_t count = manager->playlist_get_item_count(at);
    if (count == 0) return "empty";
    pfc::bit_array_one last(count - 1);
    return manager->playlist_remove_items(at, last) ? "" : "remove_refused";
}

// A fixture back in its starting order: the same order already; or the same tracks reordered back with one
// playlist_reorder_items, by handle, which no clear of the active playlist reaches the Finder-open policy through; or, with
// other tracks in it, emptied and filled with its tracks from then, as listops fills its own.
std::string sortPutBack(SortRun &run, int target) {
    SortTarget *t = sortTargetOf(run, target);
    const size_t at = sortTargetIndex(run, target);
    if (!t || at == SIZE_MAX || !t->originalTaken) return "no_playlist";
    size_t count = 0;
    if (sortOrderOf(at, &count) == t->startOrder) {
        run.putBack = "same";
        return "";
    }
    auto manager = playlist_manager::get();
    metadb_handle_list now;
    manager->playlist_get_all_items(at, now);
    const size_t total = t->original.get_count();
    if (now.get_count() == total) {
        // Where each handle is now, in order, each place taken once: order[k] is where the track that goes to k is now.
        std::unordered_map<const metadb_handle *, std::vector<size_t>> where;
        for (size_t i = 0; i < total; i++) where[now[i].get_ptr()].push_back(i);
        std::unordered_map<const metadb_handle *, size_t> used;
        std::vector<size_t> order(total);
        bool same = true;
        for (size_t k = 0; k < total && same; k++) {
            const auto found = where.find(t->original[k].get_ptr());
            size_t &next = used[t->original[k].get_ptr()];
            if (found == where.end() || next >= found->second.size()) {
                same = false;
                break;
            }
            order[k] = found->second[next++];
        }
        static_assert(sizeof(t_size) == sizeof(size_t), "the order is passed as t_size");
        if (same && manager->playlist_reorder_items(at, order.data(), total)) {
            run.putBack = "restored";
            return "";
        }
    }
    manager->playlist_clear(at);
    manager->playlist_add_items(at, t->original, pfc::bit_array_false());
    run.putBack = "replaced";
    return "";
}

// The way back, on every way out: no lock left, the scratch playlist gone, the fixtures in their starting order, the
// playlist active at the start active again, and the first responder what it was. Not for the quit variant, whose scratch
// playlist the next launch reads.
void sortCleanup(SortRun &run) {
    if (run.locked) sortRemoveLock(run);
    for (size_t i = 0; i < run.targets.size(); i++) {
        const SortTarget &t = run.targets[i];
        if (!t.found) continue;
        if (t.scratch) {
            if (run.variant != "quit") sortRemoveScratch(run, (int)i);
        } else if (t.originalTaken) {
            sortPutBack(run, (int)i);
        }
    }
    auto manager = playlist_manager::get();
    if (run.hasStart) {
        const size_t start = sortIndexOf(run.start);
        if (start != SIZE_MAX) manager->set_active_playlist(start);
    }
    if (run.responderTaken) {
        SimPlaylistController *panel = run.panel;
        NSWindow *window = panel.playlistView.window;
        if (window) [window makeFirstResponder:run.responderBefore];
        run.responderTaken = false;
        run.responderBefore = nil;
    }
}

std::vector<SortStep> sortSteps(const std::string &variant) {
    using R = SortRun;
    using C = SimPlaylistController;
    using K = SortStep::Kind;
    std::vector<SortStep> steps;
    // A fixture's own steps, the menu's and the undos included.
    auto fixture = [&steps](const char *const names[], int t, bool extras) {
        steps.push_back({names[0], t, K::Plain, false, [t](R &r, C *) { return sortActivate(r, t); }});
        steps.push_back({names[1], t, K::Plain, false, [t](R &r, C *c) { return sortDeep(r, c, t); }});
        steps.push_back({names[2], t, K::Sort, false, [t](R &r, C *c) { return sortClick(r, c, t); }});
        steps.push_back({names[3], t, K::Sort, true, [t](R &r, C *c) { return sortClick(r, c, t); }});
        steps.push_back({names[4], t, K::Plain, false, [](R &r, C *c) { return sortUndoKey(r, c); }});
        steps.push_back({names[5], t, K::Plain, false, [](R &r, C *c) { return sortUndoKey(r, c); }});
        steps.push_back({names[6], t, K::Sort, true, [t](R &r, C *c) { return sortMenuItem(r, c, t, 1); }});
        steps.push_back({names[7], t, K::Plain, false, [t](R &r, C *c) { return sortMenuItem(r, c, t, 2); }});
        if (extras) {
            steps.push_back({names[8], t, K::Plain, false, [](R &r, C *c) { return sortClickUnsortable(r, c); }});
            steps.push_back({names[9], t, K::Sort, false, [t](R &r, C *c) { return sortDoubleClick(r, c, t); }});
            steps.push_back({names[10], t, K::Plain, false, [](R &r, C *c) { return sortUndoKey(r, c); }});
        }
        steps.push_back({names[11], t, K::Plain, false, [t](R &r, C *) { return sortPutBack(r, t); }});
    };
    if (variant == "main") {
        static const char *const n10k[] = {"10k_open", "10k_deep", "10k_click", "10k_click_again", "10k_undo",
                                           "10k_undo_again", "10k_menu_descending", "10k_undo_sort", "10k_playing",
                                           "10k_double_click", "10k_double_undo", "10k_put_back"};
        // No extras on the 50k fixture: its 8th to 10th names aren't used.
        static const char *const n50k[] = {"50k_open", "50k_deep", "50k_click", "50k_click_again", "50k_undo",
                                           "50k_undo_again", "50k_menu_descending", "50k_undo_sort", "-", "-", "-",
                                           "50k_put_back"};
        fixture(n10k, 0, true);
        fixture(n50k, 1, false);
        steps.push_back({"200k_make", 2, K::Plain, false, [](R &r, C *) { return sortMakeScratch(r, 2, 1); }});
        steps.push_back({"200k_open", 2, K::Plain, false, [](R &r, C *) { return sortActivate(r, 2); }});
        steps.push_back({"200k_deep", 2, K::Plain, false, [](R &r, C *c) { return sortDeep(r, c, 2); }});
        steps.push_back({"200k_click", 2, K::Sort, false, [](R &r, C *c) { return sortClick(r, c, 2); }});
        steps.push_back({"200k_undo", 2, K::Plain, false, [](R &r, C *c) { return sortUndoKey(r, c); }});
        steps.push_back({"200k_lock", 2, K::Plain, false, [](R &r, C *) { return sortInstallLock(r, 2); }});
        steps.push_back({"200k_locked_click", 2, K::Plain, false, [](R &r, C *c) { return sortClick(r, c, 2); }});
        steps.push_back({"200k_unlock", 2, K::Plain, false, [](R &r, C *) { return sortRemoveLock(r); }});
        steps.push_back({"200k_dropped", 2, K::Plain, false, [](R &r, C *c) { return sortClickThenAdd(r, c, 2); }});
        steps.push_back({"200k_dropped_back", 2, K::Plain, false, [](R &r, C *) { return sortRemoveLast(r, 2); }});
        steps.push_back({"200k_remove", 2, K::Plain, false, [](R &r, C *) { return sortRemoveScratch(r, 2); }});
    } else if (variant == "bound") {
        steps.push_back({"bound_open", 1, K::Plain, false, [](R &r, C *) { return sortActivate(r, 0); }});
        steps.push_back({"bound_deep", 1, K::Plain, false, [](R &r, C *c) { return sortDeep(r, c, 1); }});
        steps.push_back({"bound_click", 1, K::Sort, false, [](R &r, C *c) { return sortClick(r, c, 1); }});
        steps.push_back({"bound_undo", 1, K::Plain, false, [](R &r, C *c) { return sortUndoKey(r, c); }});
        steps.push_back({"bound_put_back", 1, K::Plain, false, [](R &r, C *) { return sortPutBack(r, 1); }});
    } else if (variant == "quit") {
        steps.push_back({"quit_make", 2, K::Plain, false, [](R &r, C *) { return sortMakeScratch(r, 2, 1); }});
        steps.push_back({"quit_open", 2, K::Plain, false, [](R &r, C *) { return sortActivate(r, 2); }});
        steps.push_back({"quit_deep", 2, K::Plain, false, [](R &r, C *c) { return sortDeep(r, c, 2); }});
    }
    return steps;
}

void sortEnd(const SortRunPtr &run, const char *status) {
    if (run->finished) return;
    run->finished = true;
    g_sortDraws.on = false;
    stopSortGapWatch();
    unsigned left = 0;
    for (const SortTarget &t : run->targets) {
        if (t.scratch && t.found && sortIndexOf(t.guid) != SIZE_MAX) left++;
    }
    note("trial_end", "index=%lu kind=sort variant=%s status=%s elapsed_ms=%llu steps=%u driven=%u not_driven=%u guard_stops=%u finder_acts=%llu left=%u",
         (unsigned long)run->index, run->variant.c_str(), status, (nowNs() - run->startNs) / NSEC_PER_MSEC, run->noted,
         run->driven, run->notDriven, g_guardStops,
         (unsigned long long)(g_finderActs.load(std::memory_order_relaxed) - run->finderActsAtStart), left);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (!next) return;
    // The quit variant's plan quits next, at once, while the sort's work is still in the host (N3): no pause between trials.
    if (run->variant == "quit") {
        dispatch_async(dispatch_get_main_queue(), next);
    } else {
        afterMs(kBetweenTrialsMs, next);
    }
}

void sortAbort(const SortRunPtr &run, const char *reason) {
    if (run->finished) return;
    const char *name = run->step < run->steps.size() ? run->steps[run->step].name : "-";
    note("trial_error", "index=%lu reason=%s step=%lu name=%s", (unsigned long)run->index, reason, (unsigned long)run->step, name);
    try {
        sortCleanup(*run);
    } catch (const std::exception &) {
        note("trial_error", "index=%lu reason=cleanup_failed", (unsigned long)run->index);
    }
    sortEnd(run, "error");
}

void sortRunStep(SortRunPtr run);

// The step's line, once its check (a sort step's) is in: -1 none, 0 not sorted that way, 1 sorted. The run is taken by
// value, as in every function here that hands it to a block: a block captures a C++ reference as a reference, and the
// caller's pointer is gone by the time the block runs.
void sortNoteStep(SortRunPtr run, int verified, bool settled, uint64_t gapNs) {
    SimPlaylistController *panel = run->panel;
    const SortStep &step = run->steps[run->step];
    const SortTarget *t = sortTargetOf(*run, step.target);
    const size_t at = sortTargetIndex(*run, step.target);
    auto manager = playlist_manager::get();
    size_t count = 0;
    const uint64_t order = sortOrderOf(at, &count);
    const size_t active = manager->get_active_playlist();
    std::string activeName = active == SIZE_MAX ? "none" : "other";
    for (size_t i = 0; i < run->targets.size(); i++) {
        if (active != SIZE_MAX && active == sortTargetIndex(*run, (int)i)) activeName = run->targets[i].name;
    }
    if (run->hasStart && active != SIZE_MAX && active == sortIndexOf(run->start) && activeName == "other") activeName = "start";
    // The mark and the chevron, by whether they're on the trial's column, never by its id.
    NSString *columnKey = t && t->column >= 0 ? [panel probeSortKeyOfColumn:t->column] : nil;
    std::string markCol = "-", markDesc = "-", markUndo = "-", indCol = "-", indDesc = "-";
    if (NSString *mark = [panel probeSortMark]) {
        NSString *column = nil;
        int descending = 0, undo = 0;
        for (NSString *part in [mark componentsSeparatedByString:@" "]) {
            if ([part hasPrefix:@"column="]) column = [part substringFromIndex:7];
            if ([part hasPrefix:@"descending="]) descending = [part substringFromIndex:11].intValue;
            if ([part hasPrefix:@"undo="]) undo = [part substringFromIndex:5].intValue;
        }
        markCol = columnKey && [column isEqualToString:columnKey] ? "same" : "other";
        markDesc = descending ? "1" : "0";
        markUndo = undo ? "1" : "0";
    }
    if (NSString *indicator = [panel probeSortIndicator]) {
        NSArray<NSString *> *parts = [indicator componentsSeparatedByString:@" "];
        indCol = columnKey && [parts.firstObject isEqualToString:columnKey] ? "same" : "other";
        indDesc = [parts.lastObject isEqualToString:@"1"] ? "1" : "0";
    }
    // The other fixture's order: in bound, the 10k one the sort mustn't touch.
    std::string aOrder = "-";
    if (run->variant == "bound") {
        size_t unused = 0;
        aOrder = formatted("%016llx", (unsigned long long)sortOrderOf(sortTargetIndex(*run, 0), &unused));
    }
    const SortDrawWatch &draws = g_sortDraws;
    const bool reordered = draws.reorderNs > run->stepNs;
    const NSInteger ownWindowsNow = [panel probeOwnWindows];
    const NSInteger ownWindows = ownWindowsNow >= run->ownWindowsAtStep ? ownWindowsNow - run->ownWindowsAtStep : ownWindowsNow;
    NSInteger top = -1;
    double offset = 0;
    [panel probeAnchorIndex:&top offset:&offset];
    const uint64_t endNs = nowNs();
    note("sort_step",
         "index=%lu step=%lu name=%s target=%s driven=%d why=%s snapshots=%llu applies=%llu result=%d order=%016llx count=%lu undo=%d redo=%d active=%s mark_col=%s mark_desc=%s mark_undo=%s ind_col=%s ind_desc=%s menu=%s groups_before=%u groups_after=%lu top_before=%ld top_after=%ld main_gap_ms=%.1f first_grouped_ms=%.1f stale_draws=%u stale_ms=%.1f stale_checked=%u own_windows=%ld verified=%s descending=%s a_order=%s settle=%s waited_ms=%llu put_back=%s",
         (unsigned long)run->index, (unsigned long)run->step, step.name, t ? t->name : "-", run->why.empty() ? 1 : 0,
         run->why.empty() ? "-" : run->why.c_str(),
         (unsigned long long)(g_sortSnapshots.load(std::memory_order_relaxed) - run->snapshotsAtStep),
         (unsigned long long)(g_sortApplies.load(std::memory_order_relaxed) - run->appliesAtStep),
         g_sortApplies.load(std::memory_order_relaxed) != run->appliesAtStep ? g_sortLastApply.load(std::memory_order_relaxed) : -1,
         (unsigned long long)order, (unsigned long)count, at != SIZE_MAX && manager->playlist_is_undo_available(at) ? 1 : 0,
         at != SIZE_MAX && manager->playlist_is_redo_available(at) ? 1 : 0, activeName.c_str(), markCol.c_str(),
         markDesc.c_str(), markUndo.c_str(), indCol.c_str(), indDesc.c_str(), run->menu.c_str(), run->groupsBefore,
         (unsigned long)panel.playlistView.groupStarts.count, (long)run->topBefore, (long)top, (double)gapNs / 1e6,
         reordered && draws.firstGroupedNs ? (double)(draws.firstGroupedNs - draws.reorderNs) / 1e6 : -1.0, draws.staleDraws,
         reordered && draws.staleDraws > 0 && draws.firstFreshNs ? (double)(draws.firstFreshNs - draws.reorderNs) / 1e6
                                                                   : (reordered ? 0.0 : -1.0),
         draws.checked, (long)ownWindows, verified < 0 ? "-" : verified ? "1" : "0",
         step.kind == SortStep::Sort ? (step.descending ? "1" : "0") : "-", aOrder.c_str(), settled ? "ok" : "timeout",
         (endNs - run->stepNs) / NSEC_PER_MSEC, run->putBack.c_str());
    run->noted++;
    g_sortDraws.on = false;
    run->step++;
    dispatch_async(dispatch_get_main_queue(), ^{
        sortRunStep(run);
    });
}

// A sort step's check, off main in a place in the shutdown gate: the host's v2 sort over the list as it now is, by the
// column's sort pattern, in the step's direction. Sorted that way when it gives the identity (ties keep their order).
// By value for the same reason as sortNoteStep: its blocks outlive sortWaitForStep's parameter.
void sortCheckThenNote(SortRunPtr run, bool settled, uint64_t gapNs) {
    const SortStep &step = run->steps[run->step];
    const SortTarget *t = sortTargetOf(*run, step.target);
    const size_t at = sortTargetIndex(*run, step.target);
    if (step.kind != SortStep::Sort || !t || at == SIZE_MAX || t->pattern.empty() || !run->why.empty()) {
        sortNoteStep(run, -1, settled, gapNs);
        return;
    }
    metadb_handle_list items;
    playlist_manager::get()->playlist_get_all_items(at, items);
    titleformat_object::ptr script = simplaylist::TitleFormatHelper::compileWithFallback(t->pattern.c_str(), nullptr);
    if (script.is_empty()) {
        sortNoteStep(run, 0, settled, gapNs);
        return;
    }
    auto work = std::make_shared<simplaylist::GateHeld<SortCheckWork>>(simplaylist::hostShutdownGate(), std::move(items),
                                                                       std::move(script), step.descending ? -1 : 1);
    if (!*work) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int verified = 0;
        try {
            SortCheckWork &check = work->value();
            std::vector<size_t> order(check.handles.get_count());
            std::iota(order.begin(), order.end(), (size_t)0);
            metadb_handle_list_helper::sort_by_format_get_order_v2(check.handles, order.data(), check.script, nullptr,
                                                                   check.direction, check.abort);
            verified = simplaylist::isIdentityOrder(order) ? 1 : 0;
        } catch (...) {
            verified = 0;
        }
        // No place in the gate on the way to main: see ShutdownGate.h.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (simplaylist::hostIsShuttingDown() || run->finished) return;
            sortNoteStep(run, verified, settled, gapNs);
        });
    });
}

// Looks until the step has settled (SortSettle), each look posted after the last, spaced by the poll while something is
// out. The gap watch stops once no sort is out.
void sortWaitForStep(SortRunPtr run) {
    if (run->finished) return;
    try {
        SimPlaylistController *panel = run->panel;
        if (!panel) {
            sortAbort(run, "no_panel");
            return;
        }
        const bool running = [panel probeSortRunning];
        if (!running && g_sortGap.timer) stopSortGapWatch();
        const uint64_t now = nowNs();
        const bool panelSettled = isSettled(progressOf(TimedTrial(), now));
        if (run->settle.look(running, SimPlaylistCallbackManager::instance().changesPending(), [panel probeEditWorkPending],
                             panelSettled)) {
            sortCheckThenNote(run, true, g_sortGap.ticks.mostNs);
            return;
        }
        if (now - run->stepNs >= kSortStepTimeoutNs) {
            stopSortGapWatch();
            sortCheckThenNote(run, false, g_sortGap.ticks.mostNs);
            return;
        }
        afterMs(run->settle.quietInARow > 0 ? 0 : kSortPollMs, ^{
            sortWaitForStep(run);
        });
    } catch (const std::exception &) {
        sortAbort(run, "exception");
    }
}

// The quit variant's end: once the click's sort is in the host, or after kSortQuitWaitNs, what's in the scratch playlist
// is noted and the trial ends with the sort still out, so the plan's quit comes while it runs.
void sortQuitWhenBegun(SortRunPtr run, uint64_t ordersBefore, uint64_t clickNs, uint64_t order, size_t count) {
    if (run->finished) return;
    const bool begun = g_sortOrdersBegun.load(std::memory_order_relaxed) != ordersBefore;
    const uint64_t now = nowNs();
    if (!begun && now - clickNs < kSortQuitWaitNs) {
        afterMs(1, ^{
            sortQuitWhenBegun(run, ordersBefore, clickNs, order, count);
        });
        return;
    }
    SimPlaylistController *panel = run->panel;
    note("sort_quit",
         "index=%lu count=%lu order=%016llx order_begun=%d running=%d waited_ms=%llu loads_out=%lu rechecks_out=%lu "
         "art_waited_ms=%llu",
         (unsigned long)run->index, (unsigned long)count, (unsigned long long)order, begun ? 1 : 0,
         [panel probeSortRunning] ? 1 : 0, (now - clickNs) / NSEC_PER_MSEC, (unsigned long)run->quitLoadsOut,
         (unsigned long)run->quitRechecksOut, run->quitArtWaitedNs / NSEC_PER_MSEC);
    sortEnd(run, begun ? "ok" : "error");
}

// The quit variant's click: the scratch playlist as it is now, then the click, and the end once its sort is in the host.
void sortQuitClick(SortRunPtr run) {
    if (run->finished) return;
    SimPlaylistController *panel = run->panel;
    if (!panel) {
        sortAbort(run, "no_panel");
        return;
    }
    size_t count = 0;
    const uint64_t order = sortOrderOf(sortTargetIndex(*run, 2), &count);
    const uint64_t ordersBefore = g_sortOrdersBegun.load(std::memory_order_relaxed);
    const std::string why = sortClick(*run, panel, 2);
    if (!why.empty()) {
        note("trial_error", "index=%lu reason=%s step=%lu name=quit_click", (unsigned long)run->index, why.c_str(),
             (unsigned long)run->step);
        sortEnd(run, "error");
        return;
    }
    sortQuitWhenBegun(run, ordersBefore, nowNs(), order, count);
}

// Before the quit variant's click (F2, D303): on d3f3505a the quit's wait ran to the gate's 1000 ms with four places still
// in it, and they were overscan art loads inside the host's album art manager on the music share, not the sort, whose work
// ended at its abort 33 ms after the gate closed. Settled covers only keys in view, so this waits as a plan's end does:
// every load out back, overscan's too, and the rechecks stopped, what's queued cancelled and the running one aborted, as
// the quit would a moment later. The quit's wait is then the sort's. The click comes after kSortQuitArtWaitNs anyway, and
// # sort_quit says what was still out.
void sortQuitWaitForArt(SortRunPtr run, uint64_t startNs) {
    if (simplaylist::hostIsShuttingDown() || run->finished) return;
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const NSUInteger loads = [cache probeLoadsOutCount];
    const NSUInteger rechecks = [cache probeStopRechecks];
    const uint64_t waitedNs = nowNs() - startNs;
    if ((loads == 0 && rechecks == 0) || waitedNs >= kSortQuitArtWaitNs) {
        run->quitLoadsOut = loads;
        run->quitRechecksOut = rechecks;
        run->quitArtWaitedNs = waitedNs;
        sortQuitClick(run);
        return;
    }
    afterMs(kSortPollMs, ^{
        sortQuitWaitForArt(run, startNs);
    });
}

void sortRunStep(SortRunPtr run) {
    if (run->finished) return;
    SimPlaylistController *panel = run->panel;
    if (!panel) {
        sortAbort(run, "no_panel");
        return;
    }
    if (run->step >= run->steps.size()) {
        if (run->variant == "quit") {
            // The art loads and rechecks out first, then the click (sortQuitClick).
            sortQuitWaitForArt(run, nowNs());
            return;
        }
        sortCleanup(*run);
        sortEnd(run, "ok");
        return;
    }
    const SortStep &step = run->steps[run->step];
    run->stepNs = nowNs();
    run->snapshotsAtStep = g_sortSnapshots.load(std::memory_order_relaxed);
    run->appliesAtStep = g_sortApplies.load(std::memory_order_relaxed);
    run->ownWindowsAtStep = [panel probeOwnWindows];
    run->groupsBefore = (unsigned)panel.playlistView.groupStarts.count;
    double offset = 0;
    run->topBefore = -1;
    [panel probeAnchorIndex:&run->topBefore offset:&offset];
    run->menu = "-";
    run->putBack = "-";
    run->settle = SortSettle();
    // The draws after this step's reorder, held to fresh headers, on the panel's own playlist.
    g_sortDraws = SortDrawWatch();
    g_sortDraws.on = true;
    g_sortDraws.view = panel.playlistView;
    const NSInteger shown = [panel probeShownPlaylistIndex];
    g_sortDraws.playlist = shown < 0 ? SIZE_MAX : (size_t)shown;
    g_sortDraws.header = simplaylist::TitleFormatHelper::compileWithFallback(
        simplaylist::groupSpec(simplaylist::loadSettings()).headerPattern.c_str(), nullptr);
    g_sortDraws.sinceNs = run->stepNs;
    // The gap watch runs from the action to the sort's order back on main.
    startSortGapWatch();
    try {
        run->why = step.run(*run, panel);
    } catch (const std::exception &) {
        sortAbort(run, "exception");
        return;
    }
    if (run->why.empty()) {
        run->driven++;
    } else {
        run->notDriven++;
    }
    if (![panel probeSortRunning]) stopSortGapWatch();
    dispatch_async(dispatch_get_main_queue(), ^{
        sortWaitForStep(run);
    });
}

// The quit variant's second launch: what the scratch playlist holds now, then it goes.
void sortQuitCheck(const SortRunPtr &run) {
    auto manager = playlist_manager::get();
    const size_t at = manager->find_playlist(kSortScratchName);
    size_t count = 0;
    const uint64_t order = sortOrderOf(at, &count);
    bool removed = false;
    if (at != SIZE_MAX) {
        if (run->hasStart) {
            const size_t start = sortIndexOf(run->start);
            if (start != SIZE_MAX && start != at) manager->set_active_playlist(start);
        }
        removed = manager->remove_playlist(at);
    }
    note("sort_quit_check", "index=%lu found=%d count=%lu order=%016llx removed=%d", (unsigned long)run->index,
         at != SIZE_MAX ? 1 : 0, (unsigned long)count, (unsigned long long)order, removed ? 1 : 0);
    sortEnd(run, at != SIZE_MAX && removed ? "ok" : "error");
}

void startSort(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<SortRun>();
    run->index = index;
    run->spec = spec;
    run->next = next;
    run->startNs = nowNs();
    run->finderActsAtStart = g_finderActs.load(std::memory_order_relaxed);
    NSString *variant = stringField(spec, @"variant");
    run->variant = variant.length ? std::string(variant.UTF8String) : "main";
    double load[3] = {};
    getloadavg(load, 3);
    flush(nullptr);
    noteAt("trial_begin", run->startNs, "index=%lu kind=sort variant=%s\tloadavg=%.2f %.2f %.2f", (unsigned long)index,
           tokenField(spec, @"variant").c_str(), load[0], load[1], load[2]);
    try {
        auto manager = playlist_manager::get();
        playlist_manager_v5::ptr manager5;
        const size_t active = manager->get_active_playlist();
        if (active != SIZE_MAX && playlist_manager_v5::tryGet(manager5)) {
            run->start = manager5->playlist_get_guid(active);
            run->hasStart = true;
        }
        if (run->variant == "quit_check") {
            run->panel = g_controller;
            sortQuitCheck(run);
            return;
        }
        if (run->variant != "main" && run->variant != "bound" && run->variant != "quit") {
            sortAbort(run, "unknown_variant");
            return;
        }
        // The targets: the two fixtures by the plan's fields, by GUID from then on, and the scratch playlist once made.
        const char *const names[] = {"10k", "50k", "200k"};
        NSString *const fields[] = {@"f10k", @"f50k", nil};
        for (int i = 0; i < 3; i++) {
            SortTarget t;
            t.name = names[i];
            t.field = fields[i];
            t.scratch = fields[i] == nil;
            if (fields[i]) {
                NSDictionary *given = [spec[fields[i]] isKindOfClass:[NSDictionary class]] ? spec[fields[i]] : nil;
                std::string resolvedBy;
                const size_t at = given ? resolvePlaylist(given, &resolvedBy) : SIZE_MAX;
                if (at != SIZE_MAX && manager5.is_valid()) {
                    t.guid = manager5->playlist_get_guid(at);
                    t.found = true;
                }
            }
            run->targets.push_back(std::move(t));
        }
        if (!run->targets[0].found || !run->targets[1].found) {
            sortAbort(run, "no_fixture");
            return;
        }
        // The panel that sorts: the first to draw, or in bound the one that shows the 50k fixture by its jl_bind.
        run->panel = g_controller;
        if (run->variant == "bound") {
            run->panel = nil;
            const size_t fifty = sortTargetIndex(*run, 1);
            for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
                if (![controller probeFollowsActive] && (size_t)[controller probeShownPlaylistIndex] == fifty) {
                    run->panel = controller;
                    break;
                }
            }
        }
        if (!run->panel) {
            sortAbort(run, "no_panel");
            return;
        }
        run->steps = sortSteps(run->variant);
    } catch (const std::exception &) {
        sortAbort(run, "exception");
        return;
    }
    sortRunStep(run);
}

void runSortTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        startSort(index, spec, next);
    });
}

// --- Trial kind "shell_trial" (p9-design P9-9 with N7 and N14): the shell trial's switch and restore, in the run copy. ---
//
// docs/OPEN_PATH_PROBE.md, "Shell trial". measure_open_path.sh --shell-trial runs it on a fresh run copy that prepare-run
// gave foo_jl_shell (--add-component, the run copy only) and that keeps its own classic layout, over two or three launches
// with one action each. The plan's trial: {"kind": "shell_trial", "run": <the driver's run>, "action": "switch|back|mode",
// "fault": <a fault, or none>}. It goes through Core/ShellTrialFiles and Integration/ShellTrialService, as the Try JL Shell
// card will (P9-10), on the profile core_api gives, and only once that is the profile the interlock passed: the run copy's.
// From the first draw, up to 10 s for a SimPlaylist panel in a window, then:
//   1. a panels census (when=start): a line per SimPlaylist panel with its host parameters, so a launch in the shell shows
//      SimPlaylist hosted (host=1 slot=page, D156);
//   2. the action:
//      switch  ShellTrialFiles::switchToShell with the bare `jl_shell` line (D347). When done, a second
//              panels census a second later (when=after_write, N14: whether the live window changed; expected not), then
//              restartForShellTrial, which in a probe build only counts: the probe never calls main_restart (P9-D19, N14);
//      back    ShellTrialFiles::restoreLayout, then the restart, counted, when done;
//      mode    nothing: the mode and the files, read;
//   3. the trial's line, then trial_end. The plan's own quit follows, a normal quit.
// The faults:
//   after_saved, after_state, after_layout (switch), back_after_edited_copy, back_after_restore (back, N7): the step hook stops
//      at that point, the line is written with step=<fault>, then "# fault_exit", and the process exits there with 70, as a
//      crash would. probe_sandbox.sh's wait takes that only with --fault-exit, and the next launch reads the mode the files
//      give;
//   corrupt_saved (back): one byte of the saved copy flipped, durably, before the restore, which must refuse it;
//   skip_restore (back): the negative control, a Back that writes nothing and says done; its verdict must fail.
// Nothing else is written, and nothing starts playback. The trial's lines:
//
//   # trial_begin        index= kind=shell_trial run= action= fault=<fault>|- mode= layout_sha=<sha>|none|refused shell=0|1 shell_version=<v>|unknown elements=<names>|-
//   # shell_trial_panel  index= when=start|after_write i= host= slot= chrome= bind= hidden=0|1
//   # shell_trial_panels index= when=start|after_write settle=ok|timeout waited_ms= panels= visible= hosted=
//   # shell_trial        index= action= fault= step=end|<fault> result=done|refused|backup_damaged|failed|stopped|record_not_removed|read mode_before= mode= layout_sha= saved_sha=<sha>|- saved_bytes=<n>|- written_sha=<sha>|- line_hash= layout_changed=0|1 kept_edited=0|1 restart=recorded|none restarts= layout_id_h=<sha>|none reason=<token>|-
//   # fault_exit         index= point=<fault> code=70
//   # trial_end          index= kind=shell_trial status=ok|error elapsed_ms= guard_stops=
//
// mode_before is the mode at the trial's start (before corrupt_saved's flip), mode the one after, each by ShellTrial.h's name
// (shellTrialModeName: ready, already_shell, in_shell, in_shell_edited, layout_changed, own_layout, backup_damaged, error).
// record_not_removed is a Back that restored the layout but couldn't remove state.txt (N17); its restart isn't counted, as
// only a done Back's is. saved_sha, saved_bytes and written_sha are the switch's record (state.txt): the one written, or for
// a Back the one it restored from, "-" with none. line_hash is the SHA-256 of the line a switch writes now. layout_id_h is
// the SHA-256 of the host's Mac.UI.layoutID, read and never written. hosted counts the panels in a window with host=1.

constexpr uint64_t kShellTrialWaitNs = 10ull * NSEC_PER_SEC;
constexpr int64_t kShellTrialPollMs = 50;
constexpr int64_t kShellTrialAfterWriteMs = 1000;
constexpr int kShellTrialFaultExitCode = 70;

struct ShellTrialRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    std::string action;
    std::string fault;    // "" for none
    std::string profile;  // checked against the interlock's
};
using ShellTrialRunPtr = std::shared_ptr<ShellTrialRun>;

// What the trial's line says beside the files it reads when it's written.
struct ShellTrialLine {
    const char *step = "end";
    const char *result = "read";
    simplaylist::ShellTrialMode modeBefore = simplaylist::ShellTrialMode::Error;
    std::optional<simplaylist::ShellTrialRecord> record;
    bool layoutChanged = false;
    bool keptEdited = false;
    bool restarted = false;
    std::string reason;
};

// A reason as one token: ShellTrialFiles' reasons name files and errors, never a path.
std::string shellTrialToken(const std::string &text) {
    if (text.empty()) return "-";
    std::string token = text.substr(0, 160);
    for (char &c : token) {
        if (!isalnum((unsigned char)c) && c != '-' && c != '_' && c != '.' && c != ',') c = '_';
    }
    return token;
}

std::string shellTrialFileSha(const simplaylist::ShellFileRead &read) {
    switch (read.state) {
        case simplaylist::ShellFileState::Present: return simplaylist::shellTrialSha256(read.bytes);
        case simplaylist::ShellFileState::Absent: return "none";
        case simplaylist::ShellFileState::Refused: return "refused";
    }
    return "refused";
}

std::string shellTrialElementNames(const simplaylist::ShellElements &elements) {
    std::string names;
    const auto add = [&names](bool resolves, const char *name) {
        if (!resolves) return;
        if (!names.empty()) names += ",";
        names += name;
    };
    add(elements.albumArt, "albumart_ext");
    add(elements.spectrum, "spectrum");
    add(elements.plorg, "plorg");
    add(elements.biography, "biography");
    add(elements.playbackControls, "playback_controls");
    add(elements.waveformSeekbar, "waveform-seekbar");
    return names.empty() ? "-" : names;
}

// The panel's host parameters as the panels trial's "# panel" line has them: host= slot= chrome= bind=.
NSString *shellTrialPanelParams(SimPlaylistController *controller) {
    id params = [controller probePanelSummary][@"params"];
    return [params isKindOfClass:[NSString class]] ? (NSString *)params : @"-";
}

struct ShellTrialPanels {
    size_t panels = 0;
    size_t visible = 0;
    size_t hosted = 0;
};

ShellTrialPanels shellTrialCountPanels() {
    ShellTrialPanels counts;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        counts.panels++;
        if (panelHidden(controller)) continue;
        counts.visible++;
        if ([shellTrialPanelParams(controller) hasPrefix:@"host=1 "]) counts.hosted++;
    }
    return counts;
}

void shellTrialNotePanels(const ShellTrialRun &run, const char *when, bool settled, uint64_t waitedNs) {
    size_t i = 0;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        note("shell_trial_panel", "index=%lu when=%s i=%zu %s hidden=%d", (unsigned long)run.index, when, i++,
             shellTrialPanelParams(controller).UTF8String ?: "-", panelHidden(controller) ? 1 : 0);
    }
    const ShellTrialPanels counts = shellTrialCountPanels();
    note("shell_trial_panels", "index=%lu when=%s settle=%s waited_ms=%llu panels=%zu visible=%zu hosted=%zu",
         (unsigned long)run.index, when, settled ? "ok" : "timeout", waitedNs / NSEC_PER_MSEC, counts.panels,
         counts.visible, counts.hosted);
}

void shellTrialNoteLine(const ShellTrialRun &run, const simplaylist::ShellTrialFiles &files, const ShellTrialLine &line) {
    const simplaylist::ShellFileRead layout = files.readLayout();
    const std::optional<std::string> layoutId = simplaylist::shellTrialLayoutIdSha256();
    const std::optional<simplaylist::ShellTrialRecord> &record = line.record;
    const std::string savedBytes = record ? std::to_string((unsigned long long)record->savedBytes) : std::string("-");
    note("shell_trial",
         "index=%lu action=%s fault=%s step=%s result=%s mode_before=%s mode=%s layout_sha=%s saved_sha=%s saved_bytes=%s "
         "written_sha=%s line_hash=%s layout_changed=%d kept_edited=%d restart=%s restarts=%d layout_id_h=%s reason=%s",
         (unsigned long)run.index, run.action.c_str(), run.fault.empty() ? "-" : run.fault.c_str(), line.step, line.result,
         simplaylist::shellTrialModeName(line.modeBefore), simplaylist::shellTrialModeName(files.mode()),
         shellTrialFileSha(layout).c_str(), record ? record->savedSha256.c_str() : "-", savedBytes.c_str(),
         record ? record->writtenSha256.c_str() : "-",
         simplaylist::shellTrialSha256(simplaylist::shellTrialLayoutLine()).c_str(), line.layoutChanged ? 1 : 0,
         line.keptEdited ? 1 : 0, line.restarted ? "recorded" : "none", simplaylist::shellTrialRestartsRecorded(),
         layoutId ? layoutId->c_str() : "none", shellTrialToken(line.reason).c_str());
}

void shellTrialFinish(const ShellTrialRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=shell_trial status=%s elapsed_ms=%llu guard_stops=%u", (unsigned long)run->index,
         status, (nowNs() - run->startNs) / NSEC_PER_MSEC, g_guardStops);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) next();
}

// A step fault: the line as the files are at that point, then the exit a crash there would be. Nothing after it runs: no
// on_quit, no host save, no plan_done.
[[noreturn]] void shellTrialFaultExit(const ShellTrialRun &run, const simplaylist::ShellTrialFiles &files,
                                      simplaylist::ShellTrialMode modeBefore, simplaylist::ShellTrialStep step) {
    ShellTrialLine line;
    line.step = simplaylist::shellTrialStepName(step);
    line.result = "stopped";
    line.modeBefore = modeBefore;
    line.record = files.facts().record;
    line.layoutChanged = step == simplaylist::ShellTrialStep::AfterLayout || step == simplaylist::ShellTrialStep::BackAfterRestore;
    line.keptEdited = (modeBefore == simplaylist::ShellTrialMode::InShellEdited ||
                       modeBefore == simplaylist::ShellTrialMode::LayoutChanged) &&
                      (step == simplaylist::ShellTrialStep::BackAfterEditedCopy ||
                       step == simplaylist::ShellTrialStep::BackAfterRestore);
    shellTrialNoteLine(run, files, line);
    note("fault_exit", "index=%lu point=%s code=%d", (unsigned long)run.index, line.step, kShellTrialFaultExitCode);
    flush(nullptr);
    if (g_events) fflush(g_events);
    _exit(kShellTrialFaultExitCode);
}

void shellTrialTakeOutcome(ShellTrialLine &line, const simplaylist::ShellTrialFiles::Outcome &outcome,
                           const simplaylist::ShellTrialFiles &files) {
    using Result = simplaylist::ShellTrialFiles::Outcome::Result;
    switch (outcome.result) {
        case Result::Done: line.result = "done"; break;
        case Result::Refused: line.result = "refused"; break;
        case Result::BackupDamaged: line.result = "backup_damaged"; break;
        case Result::Failed: line.result = "failed"; break;
        case Result::Stopped: line.result = "stopped"; break;
        case Result::RecordNotRemoved: line.result = "record_not_removed"; break;
    }
    line.layoutChanged = outcome.layoutChanged;
    line.keptEdited = outcome.keptEdited;
    line.reason = outcome.reason;
    // A record the outcome carries has a written line's hash; a refusal's is empty, and then state.txt says.
    line.record = outcome.record.writtenSha256.empty() ? files.facts().record
                                                       : std::optional<simplaylist::ShellTrialRecord>(outcome.record);
}

// corrupt_saved: one byte of the saved copy flipped, through the trial's own durable write, so the restore that follows
// finds it not matching its record. Nothing else is touched. An empty copy gets one byte.
std::string shellTrialCorruptSaved(const simplaylist::ShellTrialFiles &files) {
    simplaylist::ShellFileRead saved = simplaylist::readShellTrialFile(
        files.savedPath(), simplaylist::kShellTrialMaxLayoutBytes, simplaylist::ShellTrialFiles::kSavedName);
    if (saved.state != simplaylist::ShellFileState::Present) return "no saved copy to corrupt";
    std::string bytes = saved.bytes;
    if (bytes.empty()) {
        bytes = "x";
    } else {
        bytes[0] = (char)(bytes[0] ^ 0x01);
    }
    const simplaylist::DurableWriteResult written =
        simplaylist::writeFileDurably(files.folderPath(), simplaylist::ShellTrialFiles::kSavedName, bytes);
    return written.ok() ? std::string() : "the corrupt copy couldn't be written: " + written.stage;
}

void shellTrialAct(ShellTrialRunPtr run) {
    simplaylist::ShellTrialFiles files(run->profile);
    ShellTrialLine line;
    line.modeBefore = files.mode();
    if (run->action == "mode") {
        line.record = files.facts().record;
        shellTrialNoteLine(*run, files, line);
        shellTrialFinish(run, "ok");
        return;
    }
    // The step faults: the hook stops at the named point and exits there. The others never stop.
    const simplaylist::ShellTrialMode modeBefore = line.modeBefore;
    const std::string fault = run->fault;
    const simplaylist::ShellTrialFiles *filesAt = &files;
    files.setStepHook([run, modeBefore, fault, filesAt](simplaylist::ShellTrialStep step) -> bool {
        if (fault == simplaylist::shellTrialStepName(step)) shellTrialFaultExit(*run, *filesAt, modeBefore, step);
        return true;
    });

    if (run->action == "switch") {
        const simplaylist::ShellTrialFiles::Outcome outcome =
            files.switchToShell(simplaylist::shellTrialLayoutLine(), (int64_t)time(nullptr));
        shellTrialTakeOutcome(line, outcome, files);
        if (outcome.result != simplaylist::ShellTrialFiles::Outcome::Result::Done) {
            shellTrialNoteLine(*run, files, line);
            shellTrialFinish(run, "ok");
            return;
        }
        // N14: whether the live window changed after the outside write. Then the restart, only counted.
        const ShellTrialLine written = line;
        afterMs(kShellTrialAfterWriteMs, ^{
            try {
                shellTrialNotePanels(*run, "after_write", true, 0);
                ShellTrialLine done = written;
                done.restarted = simplaylist::restartForShellTrial();
                shellTrialNoteLine(*run, simplaylist::ShellTrialFiles(run->profile), done);
                shellTrialFinish(run, "ok");
            } catch (const std::exception &e) {
                note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, shellTrialToken(e.what()).c_str());
                shellTrialFinish(run, "error");
            }
        });
        return;
    }

    // back
    if (run->fault == "corrupt_saved") line.reason = shellTrialCorruptSaved(files);
    if (run->fault == "skip_restore") {
        // The negative control: nothing restored, nothing removed, and the line says done as a restore would.
        line.result = "done";
        line.record = files.facts().record;
        line.restarted = simplaylist::restartForShellTrial();
        shellTrialNoteLine(*run, files, line);
        shellTrialFinish(run, "ok");
        return;
    }
    const std::string corrupted = line.reason;
    const simplaylist::ShellTrialFiles::Outcome outcome = files.restoreLayout();
    shellTrialTakeOutcome(line, outcome, files);
    if (!corrupted.empty()) line.reason = corrupted + "; " + line.reason;
    if (outcome.result == simplaylist::ShellTrialFiles::Outcome::Result::Done) {
        line.restarted = simplaylist::restartForShellTrial();
    }
    shellTrialNoteLine(*run, files, line);
    shellTrialFinish(run, "ok");
}

void shellTrialWait(ShellTrialRunPtr run) {
    try {
        const ShellTrialPanels counts = shellTrialCountPanels();
        const uint64_t waited = nowNs() - run->startNs;
        if (counts.visible == 0 && waited < kShellTrialWaitNs) {
            afterMs(kShellTrialPollMs, ^{
                shellTrialWait(run);
            });
            return;
        }
        shellTrialNotePanels(*run, "start", counts.visible > 0, waited);
        shellTrialAct(run);
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, shellTrialToken(e.what()).c_str());
        shellTrialFinish(run, "error");
    }
}

void runShellTrialTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        try {
            auto run = std::make_shared<ShellTrialRun>();
            run->index = index;
            run->next = next;
            run->startNs = nowNs();
            NSString *action = stringField(spec, @"action");
            NSString *fault = stringField(spec, @"fault");
            run->action = action.UTF8String ?: "";
            run->fault = fault.UTF8String ?: "";
            // Refused before any file is read: a plan whose action and fault don't go together, or a profile that isn't
            // the one the interlock passed, the run copy's.
            const char *refusal = nullptr;
            if (!shellTrialPlanFits(run->action, run->fault)) refusal = "plan";
            if (!refusal) {
                run->profile = simplaylist::shellTrialProfileDirectory();
                if (run->profile.empty() || g_profilePath.empty() || canonicalPath(run->profile) != g_profilePath) {
                    refusal = "profile_not_the_run_copy";
                }
            }
            if (refusal) {
                note("trial_begin", "index=%lu kind=shell_trial run=%s action=%s fault=%s", (unsigned long)index,
                     tokenField(spec, @"run").c_str(), tokenField(spec, @"action").c_str(), tokenField(spec, @"fault").c_str());
                note("trial_error", "index=%lu reason=%s", (unsigned long)index, refusal);
                next();
                return;
            }
            const simplaylist::ShellTrialFiles files(run->profile);
            const std::optional<std::string> version = simplaylist::loadedShellVersion();
            note("trial_begin", "index=%lu kind=shell_trial run=%s action=%s fault=%s mode=%s layout_sha=%s shell=%d shell_version=%s elements=%s",
                 (unsigned long)index, tokenField(spec, @"run").c_str(), run->action.c_str(),
                 run->fault.empty() ? "-" : run->fault.c_str(), simplaylist::shellTrialModeName(files.mode()),
                 shellTrialFileSha(files.readLayout()).c_str(), simplaylist::shellElementResolves() ? 1 : 0,
                 version ? shellTrialToken(*version).c_str() : "unknown",
                 shellTrialElementNames(simplaylist::resolvedShellElements()).c_str());
            shellTrialWait(run);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)index, shellTrialToken(e.what()).c_str());
            next();
        }
    });
}

// The plan's status_fault (S6, p9s-design section 6 and C4): "nocoalesce" has the status line host read every change at
// once, "noguard" has the status trial's quit step stop the host without its guard; and whether the plan has a status
// trial, for the status_exit line at exit. Set by startPlan, before any panel draws.
bool g_statusNocoalesce = false;
bool g_statusFaultNoguard = false;
bool g_statusTrialRan = false;

// --- Trial kind "status" (p9s-design section 6, S6, with C4, C5 and C8): the status line host and its pill. ---
//
// docs/OPEN_PATH_PROBE.md, "Status line". measure_open_path.sh --status runs it in one launch on a fresh run copy with the
// 10k fixture active. probe_status below is the provider: a jl_status_provider registered only in a launch with
// SPL_PROBE_STATUS=1 (probe_sandbox.sh launch --status), and none with --no-provider. The trial drives it: whether it shows,
// its line, its items, and its callback fired from a background queue. It counts every call made to it, the calls made off
// main, those made before the first draw, its unregisters and the calls after one. Nothing of it ships (D12, C5): the
// host's side of the trial is the probe-only part of Integration/StatusHost.mm (simplaylistProbeStatusCounts,
// simplaylistProbeStatusStop) and the controller's probeStatusSummary.
//
// From the first draw, with one plain panel (no "rule"):
//   query     the host's enumeration, a hop after the first draw: providers, and calls_before_first_draw (D2)
//   settle    the launch's own work out, as the prefs trial waits (status_settle, C8)
//   show      "Probe 3/10" shown: the pill on the panel, its frame, and the scroll view, clip and document unmoved (D3, D11)
//   settle    again, so the storm starts on a quiet panel (C8)
//   storm     the callback at 50 Hz for 3 s, the line changing each time: the host's reads (D4), the pill's draws (D5), the
//             list's draws whose dirty rect meets the pill's frame (C8: none), the provider's calls off main (none)
//   hit       hit tests at the pill's centre (the pill) and at a corner of its frame outside the capsule (the list), a wheel
//             event sent to the pill (the list view's -scrollWheel: hands it to the scroll view, counted by the view's
//             probeStatusWheelScrolls, and the list scrolls, D11), the dragged types the pill registers (the list's)
//   popover   3 items, the pill pressed as VoiceOver does (accessibilityPerformPress), then 5 changes to the first item: the
//             rows read again on the ticks (D9); status-popover.png; then a hide while open (the line kept, stale) and a close
//             (the pill goes)
//   hide      the line shown again, then hidden: the pill goes
//   images    the line shown, then status-aqua.png, status-dark.png (NSApp.appearance dark) and status-glass.png (glass
//             through the config overlay), each cut from the window's own image around the pill with the display on, and
//             drawn again from the panel's root with it off
//   hooks     the 50k fixture made active and the 10k fixture again: the panel-changed hops the host queued (C7: none with
//             no provider)
//   quit      the last step (C4): the line shown, the line changed without a fire, the host stopped through
//             simplaylistProbeStatusStop while the run loop runs, the saved callback fired 20 times from a background
//             queue, and main run for 500 ms: no provider call after the stop, and no pill draw. The plan's status_fault
//             "noguard" stops without the guard, and the verdict must fail on it.
// With "rule": "panels" (Scripts/layouts/status-panels.txt: a jl_chrome=none panel, one bound to the 10k fixture and one to
// the 50k fixture), the rule steps take the place of storm to hooks: a scratch playlist S active, then the 50k fixture,
// then the 10k fixture, each waited for until one pill shows (D6: S's goes to a bound panel, the fallback; each fixture's
// to its own panel, never the chrome-none one), then the active playlist put back and S removed. With "rule": "mixed"
// (bound-mixed.txt: a plain panel and one bound to the 10k fixture, the 10k fixture active), the plain panel keeps the
// pill (following beats bound), then C3's step: the popover open on it and its root hidden, so within one hop the popover
// is closed and the pill on the bound panel; then shown again, so within one hop the pill is back on the plain panel.
// Without a provider each step writes its line with nothing driven, and hooks and quit run as they do with one.
//
// The display (P9S-G): sandbox runs wait for the user to be away, so the display may well be off. Then the window server
// updates no window's capture (the images come back blank) and runs no display-linked scroll animation (a wheel scrolls
// nothing). trial_begin, status_hit and each status_png say whether the panel window's display was on, and whether the
// screen was locked, as the session says it (no permission needed): the hit step's scroll is judged only with it on, its
// wheel_reached always, and with it off the images are drawn again from the root (# status_capture reason=display_off).
//
// The trial's lines:
//
//   # trial_begin    index= kind=status provider=0|1 rule=none|panels|mixed fault=none|nocoalesce|noguard panels=
//                    display=on|off locked=0|1|-
//   # status_query   index= enumerated=0|1 providers= calls= calls_before_first_draw= registers= waited_ms=
//   # status_settle  index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1   (or status=error)
//   # status_show    index= shown=0|1 panel=<class>|- pill_views= pill_w= pill_h= right_margin= bottom_margin= above=0|1
//                    scroll_same=0|1 clip_same=0|1 doc_same=0|1 reads= draws= waited_ms=
//   # status_storm   index= fires= hz= ms= reads= line_calls= draws= list_draws= list_draws_all= off_main= shown=0|1
//   # status_hit     index= inside=pill|list|other corner=pill|list|other scroll_moved=0|1 drag_types_same=0|1
//                    wheel_reached=0|1 display=on|off locked=0|1|-
//   # status_popover index= pressed=0|1 open=0|1 rows= progress=<n/m>|- refreshed=0|1 items_calls= fires=
//   # status_png     status=ok file= w= h= display=on|off locked=0|1|- capture=window|root   (or status=failed reason= file=)
//   # status_capture status=failed reason= [file=]  (no window capture: that image is drawn again from the root;
//                                                    reason=display_off with the display off, when none is tried)
//   # status_popover_hide  index= open=0|1 stale=0|1 shown=0|1
//   # status_popover_close index= open=0|1 shown=0|1
//   # status_hide    index= shown_before=0|1 shown=0|1
//   # status_hooks   index= switched=0|1 panel_hops= first_draw_hops= reads= pill_views= providers=
//   # status_rule    index= step=scratch|f50k|f10k|mixed_f10k|gone|unhidden active=<class> pill_on=<class>|- pills=
//                    chrome_none_pill=0|1 popover=0|1 scroll_same=0|1 settle=ok|timeout waited_ms=
//   # status_rule    index= step=back active=<class> scratch_gone=0|1
//   # status_quit    index= stop=guarded|noguard provider=0|1 unregistered= calls_after_stop= late_fires= pill_draws= reads=
//                    shown=0|1 stops=
//   # trial_end      index= kind=status status=ok|no_panel|error elapsed_ms= guard_stops=
//
// and at exit, after the real quit's stop: # status_exit provider=0|1 unregistered= calls= calls_after_stop= off_main=
// registers= stops=. stops is the host's simplaylistStopStatusForQuit calls so far (simplaylistProbeStatusCounts): the
// guarded quit step's makes it 1 in status_quit (noguard's doesn't call it: 0), and the real quit's one more at exit. A step
// with nothing to drive (no provider) writes skipped=no_provider. A panel's class is plain (no jl_bind, chrome shown),
// chrome_none, or what its jl_bind names (f10k, f50k, other); a playlist's is boundRefClass's (f10k, f50k, scratch, other).
// No text but the probe's own and no name reaches the events file.

constexpr int64_t kStatusPollMs = 50;
constexpr int64_t kStatusShowWaitMs = 3000;    // a line shown or hidden reaches the pill within a read or two
constexpr unsigned kStatusStormFires = 150;    // 50 Hz for 3 s
constexpr unsigned kStatusStormHz = 50;
constexpr int64_t kStatusTrailMs = 600;        // past the coalescer's last armed read (250 ms) and its draw
constexpr unsigned kStatusPopoverFires = 5;
constexpr unsigned kStatusPopoverHz = 20;
constexpr int64_t kStatusReadWaitMs = 700;     // a change read and drawn: a 250 ms tick, with room
constexpr unsigned kStatusLateFires = 20;      // C4
constexpr unsigned kStatusLateHz = 100;
constexpr int64_t kStatusLateRunMs = 500;      // C4: main runs this long after the late fires
constexpr CGFloat kStatusPngPad = 48;          // around the pill in its images
constexpr size_t kStatusScratchTracks = 5;
const char *const kStatusScratchName = "spl status S";

// What the provider is asked for, and its callback's targets.
struct ProbeStatusItem {
    uint64_t id = 0;
    std::string title;
    std::string detail;
    jl_status_state state = jl_status_queued;
    uint32_t done = 0;
    uint32_t total = 0;
    int64_t startedMs = 0;
    int64_t endedMs = 0;
};

// The provider's counts, as one look takes them.
struct ProbeStatusCalls {
    uint64_t calls = 0;             // every call to it
    uint64_t lineCalls = 0;         // status_line
    uint64_t itemsCalls = 0;        // status_items
    uint64_t registers = 0;
    uint64_t unregisters = 0;
    uint64_t offMain = 0;           // calls made off the main thread (the header's contract: none)
    uint64_t beforeFirstDraw = 0;   // calls made before any panel's first draw (D2: none)
    uint64_t afterStop = 0;         // calls other than an unregister after the first unregister (C4: none)
    uint64_t fires = 0;             // callbacks fired
};

class probe_status;
// The one instance, from its constructor: null in a launch without SPL_PROBE_STATUS=1. Never freed.
probe_status *g_probeStatus = nullptr;

class probe_status : public jl_status_provider {
public:
    enum class Fire { Plain, Storm, ItemBump };

    probe_status() { g_probeStatus = this; }

    bool status_line(jl_status_line &out) override {
        noteCall(true);
        m_lineCalls.fetch_add(1, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_show) return false;
        out.text = m_text.c_str();
        out.done = m_done;
        out.total = m_total;
        out.icon = m_icon;
        out.state = m_state;
        return true;
    }

    void status_items(pfc::list_t<jl_status_item> &out) override {
        noteCall(true);
        m_itemsCalls.fetch_add(1, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(m_mutex);
        out.remove_all();
        for (const ProbeStatusItem &spec : m_items) {
            jl_status_item item;
            item.id = spec.id;
            item.title = spec.title.c_str();
            item.detail = spec.detail.c_str();
            item.state = spec.state;
            item.done = spec.done;
            item.total = spec.total;
            item.started_ms = spec.startedMs;
            item.ended_ms = spec.endedMs;
            out.add_item(item);
        }
    }

    void register_status_callback(jl_status_callback *cb) override {
        noteCall(true);
        m_registers.fetch_add(1, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(m_mutex);
        m_callbacks.push_back(cb);
        m_saved = cb;  // kept after its unregister, for the quit step's late fire (C4)
    }

    void unregister_status_callback(jl_status_callback *cb) override {
        noteCall(false);
        m_unregisters.fetch_add(1, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(m_mutex);
        m_callbacks.erase(std::remove(m_callbacks.begin(), m_callbacks.end(), cb), m_callbacks.end());
        m_stopped.store(true, std::memory_order_release);
    }

    // The trial's side, on main.
    void setLine(bool show, const std::string &text, uint32_t done, uint32_t total, jl_icon_id icon, jl_status_state state) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_show = show;
        m_text = text;
        m_done = done;
        m_total = total;
        m_icon = icon;
        m_state = state;
    }

    void setShow(bool show) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_show = show;
    }

    void setItems(const std::vector<ProbeStatusItem> &items) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_items = items;
    }

    ProbeStatusCalls calls() const {
        ProbeStatusCalls out;
        out.calls = m_calls.load(std::memory_order_relaxed);
        out.lineCalls = m_lineCalls.load(std::memory_order_relaxed);
        out.itemsCalls = m_itemsCalls.load(std::memory_order_relaxed);
        out.registers = m_registers.load(std::memory_order_relaxed);
        out.unregisters = m_unregisters.load(std::memory_order_relaxed);
        out.offMain = m_offMain.load(std::memory_order_relaxed);
        out.beforeFirstDraw = m_beforeFirstDraw.load(std::memory_order_relaxed);
        out.afterStop = m_afterStop.load(std::memory_order_relaxed);
        out.fires = m_fires.load(std::memory_order_relaxed);
        return out;
    }

    // count callbacks from a background queue at hz (0: at once), each after what the mode changes: Storm, the line's count
    // ("Probe 001/150", its bar with it); ItemBump, the first item's done. saved fires the callback the host registered,
    // whether or not it has been unregistered since (C4's late fire); otherwise the ones registered now. done gets how long
    // the fires took, on main.
    void fire(unsigned count, unsigned hz, Fire mode, bool saved, void (^done)(uint64_t elapsedNs)) {
        static dispatch_queue_t queue = dispatch_queue_create("spl.probe.status", DISPATCH_QUEUE_SERIAL);
        const uint64_t periodNs = hz > 0 ? NSEC_PER_SEC / hz : 0;
        probe_status *self = this;
        dispatch_async(queue, ^{
            const uint64_t start = nowNs();
            for (unsigned i = 0; i < count; i++) {
                const uint64_t due = start + i * periodNs;
                const uint64_t now = nowNs();
                if (due > now) usleep((useconds_t)((due - now) / NSEC_PER_USEC));
                std::vector<jl_status_callback *> targets;
                {
                    std::lock_guard<std::mutex> lock(self->m_mutex);
                    if (mode == Fire::Storm) {
                        self->m_done = i + 1;
                        self->m_total = count;
                        self->m_text = formatted("Probe %03u/%03u", i + 1, count);
                    } else if (mode == Fire::ItemBump && !self->m_items.empty()) {
                        self->m_items[0].done++;
                    }
                    if (saved) {
                        if (self->m_saved) targets.push_back(self->m_saved);
                    } else {
                        targets = self->m_callbacks;
                    }
                }
                for (jl_status_callback *callback : targets) callback->on_status_changed();
                self->m_fires.fetch_add(1, std::memory_order_relaxed);
            }
            const uint64_t elapsed = nowNs() - start;
            dispatch_async(dispatch_get_main_queue(), ^{
                done(elapsed);
            });
        });
    }

private:
    void noteCall(bool countsAfterStop) {
        const bool onMain = pthread_main_np() != 0;
        m_calls.fetch_add(1, std::memory_order_relaxed);
        if (!onMain) {
            m_offMain.fetch_add(1, std::memory_order_relaxed);
        } else if (g_drawCount == 0) {
            m_beforeFirstDraw.fetch_add(1, std::memory_order_relaxed);
        }
        if (countsAfterStop && m_stopped.load(std::memory_order_acquire)) m_afterStop.fetch_add(1, std::memory_order_relaxed);
    }

    std::mutex m_mutex;
    bool m_show = false;
    std::string m_text;
    uint32_t m_done = 0;
    uint32_t m_total = 0;
    jl_icon_id m_icon = jl_icon_none;
    jl_status_state m_state = jl_status_running;
    std::vector<ProbeStatusItem> m_items;
    std::vector<jl_status_callback *> m_callbacks;
    jl_status_callback *m_saved = nullptr;
    std::atomic<bool> m_stopped{false};
    std::atomic<uint64_t> m_calls{0};
    std::atomic<uint64_t> m_lineCalls{0};
    std::atomic<uint64_t> m_itemsCalls{0};
    std::atomic<uint64_t> m_registers{0};
    std::atomic<uint64_t> m_unregisters{0};
    std::atomic<uint64_t> m_offMain{0};
    std::atomic<uint64_t> m_beforeFirstDraw{0};
    std::atomic<uint64_t> m_afterStop{0};
    std::atomic<uint64_t> m_fires{0};
};

ProbeStatusCalls probeStatusCalls() {
    return g_probeStatus ? g_probeStatus->calls() : ProbeStatusCalls();
}

// The storm's watch on the list's draws (C8): those of the pill's panel's view whose dirty rect, in the root, meets the
// pill's frame. From onDraw, main thread.
struct StatusStormWatch {
    bool on = false;
    __weak SimPlaylistView *view = nil;
    __weak NSView *root = nil;
    NSRect pill = NSZeroRect;
    uint64_t meets = 0;
    uint64_t all = 0;
};
StatusStormWatch g_statusStorm;

void noteStatusDraw(SimPlaylistView *view, NSRect dirtyRect) {
    if (!g_statusStorm.on || view != g_statusStorm.view) return;
    g_statusStorm.all++;
    NSView *root = g_statusStorm.root;
    if (root && NSIntersectsRect([view convertRect:dirtyRect toView:root], g_statusStorm.pill)) g_statusStorm.meets++;
}

enum class StatusRule { None, Panels, Mixed };

struct StatusRun;
using StatusRunPtr = std::shared_ptr<StatusRun>;
using StatusStep = void (*)(StatusRunPtr);

struct StatusRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    StatusRule rule = StatusRule::None;
    bool noguard = false;
    BoundRefs refs;
    __weak SimPlaylistController *panel = nil;  // the plain steps' panel: the first to draw
    std::vector<StatusStep> steps;
    size_t step = 0;
    // Each panel's scroll frame, clip bounds and document frame as the trial began, which no step may change.
    NSMapTable<SimPlaylistController *, NSArray<NSValue *> *> *geometry = nil;
};

const char *statusRuleName(StatusRule rule) {
    switch (rule) {
        case StatusRule::Panels: return "panels";
        case StatusRule::Mixed: return "mixed";
        case StatusRule::None: break;
    }
    return "none";
}

NSRect statusRect(NSDictionary<NSString *, id> *summary, NSString *key) {
    id value = summary[key];
    return [value isKindOfClass:[NSValue class]] ? [(NSValue *)value rectValue] : NSZeroRect;
}

bool statusFlag(NSDictionary<NSString *, id> *summary, NSString *key) {
    id value = summary[key];
    return [value isKindOfClass:[NSNumber class]] && [(NSNumber *)value boolValue];
}

long statusNumber(NSDictionary<NSString *, id> *summary, NSString *key) {
    id value = summary[key];
    return [value isKindOfClass:[NSNumber class]] ? [(NSNumber *)value longValue] : -1;
}

// Whether window's display is on (CGDisplayIsAsleep on its screen, the main display's with none), and whether the
// session's screen is locked (its dictionary's CGSSessionScreenIsLocked, which needs no permission; -1 with no dictionary).
struct StatusDisplay {
    bool on = true;
    int locked = -1;
};

StatusDisplay statusDisplayOf(NSWindow *window) {
    StatusDisplay out;
    NSScreen *screen = window.screen ?: NSScreen.mainScreen;
    id number = screen.deviceDescription[@"NSScreenNumber"];
    const CGDirectDisplayID display =
        [number isKindOfClass:[NSNumber class]] ? (CGDirectDisplayID)[(NSNumber *)number unsignedIntValue] : CGMainDisplayID();
    out.on = !CGDisplayIsAsleep(display);
    CFDictionaryRef session = CGSessionCopyCurrentDictionary();
    if (session) {
        id locked = ((__bridge NSDictionary *)session)[@"CGSSessionScreenIsLocked"];
        out.locked = [locked isKindOfClass:[NSNumber class]] && [(NSNumber *)locked boolValue] ? 1 : 0;
        CFRelease(session);
    }
    return out;
}

// "display=on|off locked=0|1|-".
std::string statusDisplayText(const StatusDisplay &display) {
    return formatted("display=%s locked=%s", display.on ? "on" : "off",
                     display.locked < 0 ? "-" : (display.locked ? "1" : "0"));
}

NSArray<NSValue *> *statusGeometryOf(SimPlaylistController *controller) {
    NSDictionary<NSString *, id> *summary = [controller probeStatusSummary];
    return @[[NSValue valueWithRect:statusRect(summary, @"scroll_frame")],
             [NSValue valueWithRect:statusRect(summary, @"clip_bounds")],
             [NSValue valueWithRect:statusRect(summary, @"doc_frame")]];
}

void statusTakeGeometry(StatusRun &run) {
    run.geometry = [NSMapTable weakToStrongObjectsMapTable];
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        [run.geometry setObject:statusGeometryOf(controller) forKey:controller];
    }
}

// Whether every panel's scroll frame (0), clip bounds (1) or document frame (2) is as the trial began.
bool statusGeometrySame(const StatusRun &run, NSUInteger which) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        NSArray<NSValue *> *before = [run.geometry objectForKey:controller];
        if (!before) continue;
        if (!NSEqualRects(before[which].rectValue, statusGeometryOf(controller)[which].rectValue)) return false;
    }
    return true;
}

// A panel's class: chrome_none, plain, or what its jl_bind names.
std::string statusPanelClass(const StatusRun &run, SimPlaylistController *controller) {
    if (!controller) return "-";
    NSDictionary<NSString *, id> *summary = [controller probePanelSummary];
    NSString *params = summary[@"params"];
    if ([params isKindOfClass:[NSString class]] && [params rangeOfString:@"chrome=none"].location != NSNotFound) {
        return "chrome_none";
    }
    const std::string ref = panelBindRef(summary, run.refs);
    return ref == "-" ? "plain" : ref;
}

// The pills that show, across the panels.
struct StatusPills {
    unsigned count = 0;
    SimPlaylistController *first = nil;  // the first panel whose pill shows
    bool chromeNone = false;             // a chrome-none panel's pill shows
    unsigned views = 0;                  // status pill views in the panels' roots
};

StatusPills statusPills(const StatusRun &run) {
    StatusPills pills;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        NSDictionary<NSString *, id> *summary = [controller probeStatusSummary];
        pills.views += (unsigned)std::max(0L, statusNumber(summary, @"pill_views"));
        if (!statusFlag(summary, @"shown")) continue;
        pills.count++;
        if (!pills.first) pills.first = controller;
        if (statusPanelClass(run, controller) == "chrome_none") pills.chromeNone = true;
    }
    return pills;
}

SimPlaylistController *statusPanelOfClass(const StatusRun &run, const std::string &cls) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (statusPanelClass(run, controller) == cls) return controller;
    }
    return nil;
}

std::string statusActiveClass(const StatusRun &run) {
    return boundRefClassOf(run.refs, playlist_manager::get()->get_active_playlist());
}

// Polls until done says so or timeoutMs has gone, then then(whether it did, the time waited).
void statusWaitUntil(uint64_t startNs, int64_t timeoutMs, bool (^done)(void), void (^then)(bool ok, uint64_t waitedMs)) {
    const bool ok = done();
    const uint64_t waited = (nowNs() - startNs) / NSEC_PER_MSEC;
    if (ok || (int64_t)waited >= timeoutMs) {
        then(ok, waited);
        return;
    }
    afterMs(kStatusPollMs, ^{
        statusWaitUntil(startNs, timeoutMs, done, then);
    });
}

void statusFinish(StatusRunPtr run, const char *status) {
    g_statusStorm.on = false;
    note("trial_end", "index=%lu kind=status status=%s elapsed_ms=%llu guard_stops=%u", (unsigned long)run->index, status,
         (nowNs() - run->startNs) / NSEC_PER_MSEC, g_guardStops);
    flush(nullptr);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) afterMs(kBetweenTrialsMs, next);
}

void statusNext(StatusRunPtr run) {
    flush(nullptr);
    if (run->step >= run->steps.size()) {
        statusFinish(run, "ok");
        return;
    }
    const StatusStep step = run->steps[run->step++];
    dispatch_async(dispatch_get_main_queue(), ^{
        // As in waitUntilSettled: libdispatch isn't exception-transparent.
        try {
            step(run);
        } catch (const std::exception &e) {
            note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
            statusFinish(run, "error");
        }
    });
}

// "Probe 3/10", running, with the half circle: the line the steps show.
void statusShowProbeLine() {
    g_probeStatus->setLine(true, "Probe 3/10", 3, 10, jl_icon_circle_left_half, jl_status_running);
}

// The line shown and fired, then then(whether a pill shows) once one does, up to kStatusShowWaitMs.
void statusShowAndWait(StatusRunPtr run, void (^then)(bool shown, uint64_t waitedMs)) {
    statusShowProbeLine();
    g_probeStatus->fire(1, 0, probe_status::Fire::Plain, false, ^(uint64_t) {
        statusWaitUntil(nowNs(), kStatusShowWaitMs, ^{
            return statusPills(*run).count > 0;
        }, then);
    });
}

// --- The steps. ---

void statusQuery(StatusRunPtr run) {
    // The enumeration is a main hop after the first draw, which this trial waited for.
    statusWaitUntil(nowNs(), kStatusShowWaitMs, ^{
        return simplaylistProbeStatusCounts().enumerated;
    }, ^(bool, uint64_t waited) {
        const SimPlaylistProbeStatusCounts counts = simplaylistProbeStatusCounts();
        const ProbeStatusCalls calls = probeStatusCalls();
        note("status_query", "index=%lu enumerated=%d providers=%u calls=%llu calls_before_first_draw=%llu registers=%llu waited_ms=%llu",
             (unsigned long)run->index, counts.enumerated ? 1 : 0, counts.providers, calls.calls, calls.beforeFirstDraw,
             calls.registers, waited);
        statusNext(run);
    });
}

void statusSettle(StatusRunPtr run) {
    waitForLaunchSettled(run->index, nowNs(), "status_settle", ^{
        statusNext(run);
    });
}

void statusShow(StatusRunPtr run) {
    statusTakeGeometry(*run);
    const uint64_t readsBefore = simplaylistProbeStatusCounts().reads;
    void (^write)(bool, uint64_t) = ^(bool, uint64_t waited) {
        const StatusPills pills = statusPills(*run);
        SimPlaylistController *on = pills.first;
        NSDictionary<NSString *, id> *summary = [on probeStatusSummary];
        const NSRect frame = statusRect(summary, @"pill_frame");
        note("status_show",
             "index=%lu shown=%d panel=%s pill_views=%u pill_w=%.0f pill_h=%.0f right_margin=%.0f bottom_margin=%.0f above=%d "
             "scroll_same=%d clip_same=%d doc_same=%d reads=%llu draws=%ld waited_ms=%llu",
             (unsigned long)run->index, on ? 1 : 0, on ? statusPanelClass(*run, on).c_str() : "-", pills.views,
             NSWidth(frame), NSHeight(frame), on ? [summary[@"right_margin"] doubleValue] : 0,
             on ? [summary[@"bottom_margin"] doubleValue] : 0, statusFlag(summary, @"above") ? 1 : 0,
             statusGeometrySame(*run, 0) ? 1 : 0, statusGeometrySame(*run, 1) ? 1 : 0, statusGeometrySame(*run, 2) ? 1 : 0,
             simplaylistProbeStatusCounts().reads - readsBefore, on ? statusNumber(summary, @"draws") : 0, waited);
        statusNext(run);
    };
    if (!g_probeStatus) {
        write(false, 0);
        return;
    }
    statusShowAndWait(run, ^(bool shown, uint64_t waited) {
        // Its draw, once the pill is up.
        afterMs(kStatusReadWaitMs, ^{
            write(shown, waited);
        });
    });
}

void statusStorm(StatusRunPtr run) {
    if (!g_probeStatus) {
        note("status_storm", "index=%lu skipped=no_provider fires=0 reads=0", (unsigned long)run->index);
        statusNext(run);
        return;
    }
    SimPlaylistController *on = statusPills(*run).first;
    NSDictionary<NSString *, id> *summary = [on probeStatusSummary];
    g_statusStorm = StatusStormWatch();
    g_statusStorm.on = on != nil;
    g_statusStorm.view = on.playlistView;
    g_statusStorm.root = on.view;
    g_statusStorm.pill = statusRect(summary, @"pill_frame");
    const uint64_t readsBefore = simplaylistProbeStatusCounts().reads;
    const long drawsBefore = statusNumber(summary, @"draws");
    const ProbeStatusCalls before = probeStatusCalls();
    g_probeStatus->fire(kStatusStormFires, kStatusStormHz, probe_status::Fire::Storm, false, ^(uint64_t elapsedNs) {
        afterMs(kStatusTrailMs, ^{
            g_statusStorm.on = false;
            NSDictionary<NSString *, id> *after = [on probeStatusSummary];
            const ProbeStatusCalls calls = probeStatusCalls();
            note("status_storm",
                 "index=%lu fires=%llu hz=%u ms=%llu reads=%llu line_calls=%llu draws=%ld list_draws=%llu list_draws_all=%llu "
                 "off_main=%llu shown=%d",
                 (unsigned long)run->index, calls.fires - before.fires, kStatusStormHz,
                 (elapsedNs + NSEC_PER_MSEC - 1) / NSEC_PER_MSEC, simplaylistProbeStatusCounts().reads - readsBefore,
                 calls.lineCalls - before.lineCalls, statusNumber(after, @"draws") - drawsBefore, g_statusStorm.meets,
                 g_statusStorm.all, calls.offMain - before.offMain, statusFlag(after, @"shown") ? 1 : 0);
            statusNext(run);
        });
    });
}

// The view a click there would reach, root's point in its own coordinates, as the window's content view hit-tests it.
NSView *statusHitAt(NSView *root, NSPoint inRoot) {
    NSView *content = root.window.contentView;
    if (!content) return nil;
    const NSPoint inWindow = [root convertPoint:inRoot toView:nil];
    NSView *frameView = content.superview;
    return [content hitTest:frameView ? [frameView convertPoint:inWindow fromView:nil] : inWindow];
}

const char *statusHitClass(NSView *hit, SimPlaylistController *panel) {
    if ([hit isKindOfClass:[SimPlaylistStatusPill class]]) return "pill";
    NSScrollView *scroll = panel.playlistView.enclosingScrollView;
    if (hit && (hit == panel.playlistView || (scroll && [hit isDescendantOf:scroll]))) return "list";
    return "other";
}

void statusHit(StatusRunPtr run) {
    SimPlaylistController *on = statusPills(*run).first;
    NSView *pill = [on probeStatusPill];
    if (!g_probeStatus || !pill) {
        note("status_hit", "index=%lu skipped=%s", (unsigned long)run->index, g_probeStatus ? "no_pill" : "no_provider");
        statusNext(run);
        return;
    }
    NSView *root = on.view;
    const NSRect frame = pill.frame;
    const char *inside = statusHitClass(statusHitAt(root, NSMakePoint(NSMidX(frame), NSMidY(frame))), on);
    // A corner of the frame, outside the capsule whose radius is half its height.
    const char *corner = statusHitClass(statusHitAt(root, NSMakePoint(NSMinX(frame) + 1, NSMaxY(frame) - 1)), on);
    NSArray<NSPasteboardType> *pillTypes = pill.registeredDraggedTypes;
    NSArray<NSPasteboardType> *viewTypes = on.playlistView.registeredDraggedTypes;
    const bool dragSame = pillTypes.count > 0 && [[NSSet setWithArray:pillTypes] isEqualToSet:[NSSet setWithArray:viewTypes]];
    const double before = [on probeScrollY];
    // Three lines down, as a mouse wheel sends them, to the pill: the list's own wheel handling takes it (D11). That it got
    // there is the view's count, which holds with the display off; the scroll itself needs the display on, from the wheel
    // to the look at the scroll, or it reads as off (P9S-G).
    const StatusDisplay atWheel = statusDisplayOf(root.window);
    const NSUInteger wheelsBefore = [on.playlistView probeStatusWheelScrolls];
    CGEventRef cgWheel = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitLine, 1, -3);
    NSEvent *wheel = cgWheel ? [NSEvent eventWithCGEvent:cgWheel] : nil;
    if (cgWheel) CFRelease(cgWheel);
    if (wheel) [pill scrollWheel:wheel];
    const bool wheelReached = [on.playlistView probeStatusWheelScrolls] > wheelsBefore;
    afterMs(kStatusReadWaitMs, ^{
        const double after = [on probeScrollY];
        [on probeScrollBy:before - after];
        StatusDisplay display = statusDisplayOf(root.window);
        display.on = display.on && atWheel.on;
        note("status_hit", "index=%lu inside=%s corner=%s scroll_moved=%d drag_types_same=%d wheel_reached=%d %s",
             (unsigned long)run->index, inside, corner, after != before ? 1 : 0, dragSame ? 1 : 0, wheelReached ? 1 : 0,
             statusDisplayText(display).c_str());
        afterMs(kStatusReadWaitMs, ^{
            statusNext(run);
        });
    });
}

// The popover's content drawn by cacheDisplayInRect:, as there is no Screen Recording here (D154).
void statusPopoverPng(SimPlaylistStatusPill *pill) {
    const char *name = "status-popover.png";
    NSView *content = pill.popoverShown ? pill.popover.scrollView : nil;
    const NSRect bounds = content ? content.bounds : NSZeroRect;
    NSBitmapImageRep *rep = NSIsEmptyRect(bounds) ? nil : [content bitmapImageRepForCachingDisplayInRect:bounds];
    if (!rep) {
        note("status_png", "status=failed reason=%s file=%s", content ? "no_render" : "no_popover", name);
        return;
    }
    [content cacheDisplayInRect:bounds toBitmapImageRep:rep];
    CGImageRef image = rep.CGImage;
    if (!image) {
        note("status_png", "status=failed reason=no_image file=%s", name);
        return;
    }
    writeImagePng(image, name, "status_png", " " + statusDisplayText(statusDisplayOf(pill.window)) + " capture=root");
}

void statusPopover(StatusRunPtr run) {
    SimPlaylistController *on = statusPills(*run).first;
    SimPlaylistStatusPill *pill = (SimPlaylistStatusPill *)[on probeStatusPill];
    if (!g_probeStatus || !pill) {
        note("status_popover", "index=%lu skipped=%s", (unsigned long)run->index, g_probeStatus ? "no_pill" : "no_provider");
        statusNext(run);
        return;
    }
    // Three operations, one in each kind of state, times relative to now.
    const int64_t now = (int64_t)(NSDate.date.timeIntervalSince1970 * 1000.0);
    std::vector<ProbeStatusItem> items(3);
    items[0] = {1, "Probe scan", "Probe folder A", jl_status_running, 3, 10, now - 60000, 0};
    items[1] = {2, "Probe tags", "Probe folder B", jl_status_queued, 0, 0, 0, 0};
    items[2] = {3, "Probe import", "Probe folder C", jl_status_succeeded, 10, 10, now - 300000, now - 170000};
    g_probeStatus->setItems(items);
    const uint64_t itemsBefore = probeStatusCalls().itemsCalls;
    const BOOL pressed = [pill accessibilityPerformPress];
    g_probeStatus->fire(kStatusPopoverFires, kStatusPopoverHz, probe_status::Fire::ItemBump, false, ^(uint64_t) {
        afterMs(kStatusReadWaitMs, ^{
            NSDictionary<NSString *, id> *summary = [on probeStatusSummary];
            NSString *progress = summary[@"progress"];
            // 3 done to start with, and one more at each of the fires: the rows read again on the ticks show the last.
            NSString *want = [NSString stringWithFormat:@"%u/10", 3 + kStatusPopoverFires];
            const uint64_t itemsCalls = probeStatusCalls().itemsCalls - itemsBefore;
            note("status_popover", "index=%lu pressed=%d open=%d rows=%ld progress=%s refreshed=%d items_calls=%llu fires=%u",
                 (unsigned long)run->index, pressed ? 1 : 0, statusFlag(summary, @"popover") ? 1 : 0,
                 statusNumber(summary, @"rows"), progress.length > 0 ? progress.UTF8String : "-",
                 itemsCalls >= 2 && [progress isEqualToString:want] ? 1 : 0, itemsCalls, kStatusPopoverFires);
            statusPopoverPng(pill);
            // A hide while it is open: the last line stays, dimmed (D9).
            g_probeStatus->setShow(false);
            g_probeStatus->fire(1, 0, probe_status::Fire::Plain, false, ^(uint64_t) {
                afterMs(kStatusReadWaitMs, ^{
                    NSDictionary<NSString *, id> *hidden = [on probeStatusSummary];
                    note("status_popover_hide", "index=%lu open=%d stale=%d shown=%d", (unsigned long)run->index,
                         statusFlag(hidden, @"popover") ? 1 : 0, statusFlag(hidden, @"stale") ? 1 : 0,
                         statusFlag(hidden, @"shown") ? 1 : 0);
                    // Closed: the rule and a read again, and with nothing to show the pill goes.
                    [pill closePopover];
                    afterMs(kStatusReadWaitMs, ^{
                        NSDictionary<NSString *, id> *closed = [on probeStatusSummary];
                        note("status_popover_close", "index=%lu open=%d shown=%d", (unsigned long)run->index,
                             statusFlag(closed, @"popover") ? 1 : 0, statusPills(*run).count > 0 ? 1 : 0);
                        statusNext(run);
                    });
                });
            });
        });
    });
}

void statusHide(StatusRunPtr run) {
    if (!g_probeStatus) {
        note("status_hide", "index=%lu skipped=no_provider shown=%d", (unsigned long)run->index,
             statusPills(*run).count > 0 ? 1 : 0);
        statusNext(run);
        return;
    }
    statusShowAndWait(run, ^(bool shown, uint64_t) {
        g_probeStatus->setShow(false);
        g_probeStatus->fire(1, 0, probe_status::Fire::Plain, false, ^(uint64_t) {
            statusWaitUntil(nowNs(), kStatusShowWaitMs, ^{
                return statusPills(*run).count == 0;
            }, ^(bool, uint64_t) {
                note("status_hide", "index=%lu shown_before=%d shown=%d", (unsigned long)run->index, shown ? 1 : 0,
                     statusPills(*run).count > 0 ? 1 : 0);
                statusNext(run);
            });
        });
    });
}

// The pill and what is around it, drawn again by cacheDisplayInRect: from the panel's root: what the window capture can't
// give. It draws each view's drawRect:, so no blur behind glass, and only what each view draws now.
void statusPillCachedPng(NSView *pill, const char *name, const StatusDisplay &display) {
    NSView *root = pill.superview;
    const NSRect around = NSIntersectionRect(NSInsetRect(pill.frame, -kStatusPngPad, -kStatusPngPad), root.bounds);
    NSBitmapImageRep *rep = NSIsEmptyRect(around) ? nil : [root bitmapImageRepForCachingDisplayInRect:around];
    if (!rep) {
        note("status_png", "status=failed reason=no_render file=%s", name);
        return;
    }
    [root cacheDisplayInRect:around toBitmapImageRep:rep];
    CGImageRef image = rep.CGImage;
    if (!image) {
        note("status_png", "status=failed reason=no_image file=%s", name);
        return;
    }
    writeImagePng(image, name, "status_png", " " + statusDisplayText(display) + " capture=root");
}

// The pill and what is around it, cut from the window's own image (captureWindowImage: no Screen Recording needed for this
// process's own window), else drawn again from the root (statusPillCachedPng): with the display off the window server
// doesn't update the window's image, so it isn't tried (P9S-G).
void statusPillPng(SimPlaylistController *on, const char *name) {
    NSView *pill = [on probeStatusPill];
    NSWindow *window = pill.window;
    if (!pill || pill.hidden || !window) {
        note("status_png", "status=failed reason=no_pill file=%s", name);
        return;
    }
    const StatusDisplay display = statusDisplayOf(window);
    if (!display.on) {
        note("status_capture", "status=failed reason=display_off file=%s", name);
        statusPillCachedPng(pill, name, display);
        return;
    }
    CGImageRef image = captureWindowImage(window, "status_capture");
    if (!image) {
        statusPillCachedPng(pill, name, display);
        return;
    }
    // The window's points from its bottom left, as the image's from its top left at its scale.
    const NSRect around = NSInsetRect([pill convertRect:pill.bounds toView:nil], -kStatusPngPad, -kStatusPngPad);
    const CGFloat scale = (CGFloat)CGImageGetWidth(image) / NSWidth(window.frame);
    const CGFloat height = NSHeight(window.frame);
    const CGRect whole = CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image));
    const CGRect part = CGRectIntersection(whole, CGRectMake(std::floor(NSMinX(around) * scale),
                                                             std::floor((height - NSMaxY(around)) * scale),
                                                             std::ceil(NSWidth(around) * scale),
                                                             std::ceil(NSHeight(around) * scale)));
    CGImageRef cut = CGRectIsEmpty(part) ? nullptr : CGImageCreateWithImageInRect(image, part);
    CGImageRelease(image);
    if (!cut) {
        note("status_png", "status=failed reason=no_part file=%s", name);
        return;
    }
    writeImagePng(cut, name, "status_png", " " + statusDisplayText(display) + " capture=window");
    CGImageRelease(cut);
}

void statusImages(StatusRunPtr run) {
    if (!g_probeStatus) {
        note("status_png", "status=failed reason=no_provider file=-");
        statusNext(run);
        return;
    }
    statusShowAndWait(run, ^(bool, uint64_t) {
        // Light, then dark, on the pill's window itself, as the shots trial sets its window's (shotAppearance). The first
        // image used to be taken in the app's own look, so with the system in dark mode all three came out dark.
        NSWindow *window = [statusPills(*run).first probeStatusPill].window;
        NSAppearance *saved = window.appearance;
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        afterMs(kStatusReadWaitMs, ^{
            statusPillPng(statusPills(*run).first, "status-aqua.png");
            window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            afterMs(kStatusReadWaitMs, ^{
                statusPillPng(statusPills(*run).first, "status-dark.png");
                window.appearance = saved;
                // Glass through the config overlay, as the panels trial's glass1 sets it.
                const uint64_t appliedBefore = g_settingsApplied.load(std::memory_order_relaxed);
                configOverlay().setOn(true);
                configOverlay().writeInt(simplaylist_config::kGlassBackground, 1);
                [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
                statusWaitUntil(nowNs(), kStatusShowWaitMs, ^{
                    return g_settingsApplied.load(std::memory_order_relaxed) > appliedBefore;
                }, ^(bool, uint64_t) {
                    afterMs(kStatusReadWaitMs, ^{
                        statusPillPng(statusPills(*run).first, "status-glass.png");
                        configOverlay().remove(simplaylist_config::kGlassBackground);
                        configOverlay().setOn(false);
                        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification
                                                                            object:nil];
                        afterMs(kStatusReadWaitMs, ^{
                            statusNext(run);
                        });
                    });
                });
            });
        });
    });
}

void statusHooks(StatusRunPtr run) {
    const size_t f50k = playlistIndexOfGuidText(run->refs.f50k);
    const std::string back = playlistGuidText(playlist_manager::get()->get_active_playlist());
    if (f50k == SIZE_MAX || back.empty()) {
        note("status_hooks", "index=%lu switched=0 skipped=no_fixture", (unsigned long)run->index);
        statusNext(run);
        return;
    }
    const SimPlaylistProbeStatusCounts before = simplaylistProbeStatusCounts();
    playlist_manager::get()->set_active_playlist(f50k);
    afterMs(kStatusReadWaitMs, ^{
        const size_t again = playlistIndexOfGuidText(back);
        if (again != SIZE_MAX) playlist_manager::get()->set_active_playlist(again);
        afterMs(kStatusReadWaitMs, ^{
            const SimPlaylistProbeStatusCounts after = simplaylistProbeStatusCounts();
            note("status_hooks", "index=%lu switched=1 panel_hops=%llu first_draw_hops=%llu reads=%llu pill_views=%u providers=%u",
                 (unsigned long)run->index, after.panelHops - before.panelHops, after.firstDrawHops, after.reads - before.reads,
                 statusPills(*run).views, after.providers);
            statusNext(run);
        });
    });
}

// A rule step's line, once exactly one pill shows on a panel of an expected class or kStatusShowWaitMs has gone, and a
// moment later, so a pill that moves on doesn't pass.
void statusRuleWait(StatusRunPtr run, const char *step, std::set<std::string> expected, dispatch_block_t then) {
    statusWaitUntil(nowNs(), kStatusShowWaitMs, ^{
        const StatusPills pills = statusPills(*run);
        return pills.count == 1 && expected.count(statusPanelClass(*run, pills.first)) > 0;
    }, ^(bool ok, uint64_t waited) {
        afterMs(kStatusReadWaitMs / 2, ^{
            const StatusPills pills = statusPills(*run);
            note("status_rule",
                 "index=%lu step=%s active=%s pill_on=%s pills=%u chrome_none_pill=%d popover=0 scroll_same=%d settle=%s "
                 "waited_ms=%llu",
                 (unsigned long)run->index, step, statusActiveClass(*run).c_str(),
                 statusPanelClass(*run, pills.first).c_str(), pills.count, pills.chromeNone ? 1 : 0,
                 statusGeometrySame(*run, 0) ? 1 : 0, ok ? "ok" : "timeout", waited);
            then();
        });
    });
}

void statusSetActive(size_t playlist) {
    if (playlist != SIZE_MAX) playlist_manager::get()->set_active_playlist(playlist);
}

// status-panels.txt: S (the fallback to a bound panel), then each fixture's own panel; then put back.
void statusRulePanels(StatusRunPtr run) {
    if (!g_probeStatus) {
        note("status_rule", "index=%lu step=scratch skipped=no_provider", (unsigned long)run->index);
        statusNext(run);
        return;
    }
    auto manager = playlist_manager::get();
    const std::string back = playlistGuidText(manager->get_active_playlist());
    const size_t f10k = playlistIndexOfGuidText(run->refs.f10k);
    const size_t scratch = manager->create_playlist(kStatusScratchName, SIZE_MAX, SIZE_MAX);
    run->refs.scratch = playlistGuidText(scratch);
    if (f10k != SIZE_MAX && scratch != SIZE_MAX) {
        metadb_handle_list items;
        const size_t count = std::min(kStatusScratchTracks, manager->playlist_get_item_count(f10k));
        manager->playlist_get_items(f10k, items, pfc::bit_array_range(0, count));
        manager->playlist_add_items(scratch, items, pfc::bit_array_false());
    }
    statusSetActive(scratch);
    statusRuleWait(run, "scratch", {"f10k", "f50k"}, ^{
        statusSetActive(playlistIndexOfGuidText(run->refs.f50k));
        statusRuleWait(run, "f50k", {"f50k"}, ^{
            statusSetActive(playlistIndexOfGuidText(run->refs.f10k));
            statusRuleWait(run, "f10k", {"f10k"}, ^{
                statusSetActive(playlistIndexOfGuidText(back));
                const size_t left = playlistIndexOfGuidText(run->refs.scratch);
                if (left != SIZE_MAX) playlist_manager::get()->remove_playlist(left);
                afterMs(kStatusReadWaitMs, ^{
                    note("status_rule", "index=%lu step=back active=%s scratch_gone=%d", (unsigned long)run->index,
                         statusActiveClass(*run).c_str(), playlistIndexOfGuidText(run->refs.scratch) == SIZE_MAX ? 1 : 0);
                    statusNext(run);
                });
            });
        });
    });
}

// bound-mixed.txt: the plain panel keeps the pill, then C3's step: its popover open and its root hidden, then shown again.
void statusRuleMixed(StatusRunPtr run) {
    if (!g_probeStatus) {
        note("status_rule", "index=%lu step=mixed_f10k skipped=no_provider", (unsigned long)run->index);
        statusNext(run);
        return;
    }
    statusSetActive(playlistIndexOfGuidText(run->refs.f10k));
    statusRuleWait(run, "mixed_f10k", {"plain"}, ^{
        SimPlaylistController *plain = statusPanelOfClass(*run, "plain");
        SimPlaylistStatusPill *pill = (SimPlaylistStatusPill *)[plain probeStatusPill];
        const BOOL opened = [pill accessibilityPerformPress];
        plain.view.hidden = YES;
        // One hop: the recompute the pill's going away queued runs before this.
        dispatch_async(dispatch_get_main_queue(), ^{
            const StatusPills gone = statusPills(*run);
            note("status_rule",
                 "index=%lu step=gone opened=%d active=%s pill_on=%s pills=%u chrome_none_pill=%d popover=%d scroll_same=%d "
                 "settle=- waited_ms=0",
                 (unsigned long)run->index, opened ? 1 : 0, statusActiveClass(*run).c_str(),
                 statusPanelClass(*run, gone.first).c_str(), gone.count, gone.chromeNone ? 1 : 0,
                 pill.popoverShown ? 1 : 0, statusGeometrySame(*run, 0) ? 1 : 0);
            plain.view.hidden = NO;
            // The view's reveal (SimPlaylistViewRevealedNotification) queues the host's recompute; one hop again.
            dispatch_async(dispatch_get_main_queue(), ^{
                const StatusPills back = statusPills(*run);
                note("status_rule",
                     "index=%lu step=unhidden active=%s pill_on=%s pills=%u chrome_none_pill=%d popover=%d scroll_same=%d "
                     "settle=- waited_ms=0",
                     (unsigned long)run->index, statusActiveClass(*run).c_str(), statusPanelClass(*run, back.first).c_str(),
                     back.count, back.chromeNone ? 1 : 0, pill.popoverShown ? 1 : 0, statusGeometrySame(*run, 0) ? 1 : 0);
                afterMs(kStatusReadWaitMs, ^{
                    statusNext(run);
                });
            });
        });
    });
}

// C4: the stop while the run loop runs, a late fire, main run a while; no provider call after it, and no pill draw.
void statusQuit(StatusRunPtr run) {
    const char *stop = run->noguard ? "noguard" : "guarded";
    if (!g_probeStatus) {
        const uint64_t readsBefore = simplaylistProbeStatusCounts().reads;
        simplaylistProbeStatusStop(run->noguard);
        afterMs(kStatusLateRunMs, ^{
            const SimPlaylistProbeStatusCounts counts = simplaylistProbeStatusCounts();
            note("status_quit",
                 "index=%lu stop=%s provider=0 unregistered=0 calls_after_stop=0 late_fires=0 pill_draws=0 reads=%llu shown=%d "
                 "stops=%llu",
                 (unsigned long)run->index, stop, counts.reads - readsBefore, statusPills(*run).count > 0 ? 1 : 0, counts.stops);
            statusNext(run);
        });
        return;
    }
    statusShowAndWait(run, ^(bool, uint64_t) {
        afterMs(kStatusReadWaitMs, ^{
            SimPlaylistController *on = statusPills(*run).first;
            const long drawsBefore = statusNumber([on probeStatusSummary], @"draws");
            const uint64_t readsBefore = simplaylistProbeStatusCounts().reads;
            const uint64_t firesBefore = probeStatusCalls().fires;
            // A line a read after the stop would show, and draw.
            g_probeStatus->setLine(true, "Probe late 9/10", 9, 10, jl_icon_check, jl_status_succeeded);
            simplaylistProbeStatusStop(run->noguard);
            g_probeStatus->fire(kStatusLateFires, kStatusLateHz, probe_status::Fire::Plain, true, ^(uint64_t) {
                afterMs(kStatusLateRunMs, ^{
                    const ProbeStatusCalls calls = probeStatusCalls();
                    const SimPlaylistProbeStatusCounts counts = simplaylistProbeStatusCounts();
                    NSDictionary<NSString *, id> *summary = [on probeStatusSummary];
                    note("status_quit",
                         "index=%lu stop=%s provider=1 unregistered=%llu calls_after_stop=%llu late_fires=%llu pill_draws=%ld "
                         "reads=%llu shown=%d stops=%llu",
                         (unsigned long)run->index, stop, calls.unregisters, calls.afterStop, calls.fires - firesBefore,
                         on ? statusNumber(summary, @"draws") - drawsBefore : 0, counts.reads - readsBefore,
                         statusFlag(summary, @"shown") ? 1 : 0, counts.stops);
                    statusNext(run);
                });
            });
        });
    });
}

void startStatus(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    SimPlaylistController *panel = g_controller ?: panels.firstObject;
    if (!panel) {
        note("trial_error", "index=%lu reason=no_panel", (unsigned long)index);
        note("trial_end", "index=%lu kind=status status=no_panel elapsed_ms=0 guard_stops=%u", (unsigned long)index,
             g_guardStops);
        next();
        return;
    }
    auto run = std::make_shared<StatusRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    run->panel = panel;
    run->noguard = g_statusFaultNoguard;
    NSString *rule = stringField(spec, @"rule");
    if ([rule isEqualToString:@"panels"]) run->rule = StatusRule::Panels;
    if ([rule isEqualToString:@"mixed"]) run->rule = StatusRule::Mixed;
    std::string resolvedBy;
    id f10k = spec[@"f10k"];
    id f50k = spec[@"f50k"];
    if ([f10k isKindOfClass:[NSDictionary class]]) run->refs.f10k = playlistGuidText(resolvePlaylist(f10k, &resolvedBy));
    if ([f50k isKindOfClass:[NSDictionary class]]) run->refs.f50k = playlistGuidText(resolvePlaylist(f50k, &resolvedBy));
    // The host goes back at launch to the playlist it remembers, by identity (D46), not to prepare-run --active's seed. So
    // the panels rule makes the 10k fixture active itself, before the settle and the show, as the mixed rule does before
    // its steps: its show and its put-back expect the 10k panel's pill.
    if (run->rule == StatusRule::Panels) statusSetActive(playlistIndexOfGuidText(run->refs.f10k));
    const char *fault = g_statusNocoalesce ? "nocoalesce" : (g_statusFaultNoguard ? "noguard" : "none");
    note("trial_begin", "index=%lu kind=status provider=%d rule=%s fault=%s panels=%lu %s", (unsigned long)index,
         g_probeStatus ? 1 : 0, statusRuleName(run->rule), fault, (unsigned long)panels.count,
         statusDisplayText(statusDisplayOf(panel.view.window)).c_str());
    switch (run->rule) {
        case StatusRule::None:
            run->steps = {statusQuery, statusSettle, statusShow, statusSettle, statusStorm, statusHit, statusPopover,
                          statusHide, statusImages, statusHooks, statusQuit};
            break;
        case StatusRule::Panels:
            run->steps = {statusQuery, statusSettle, statusShow, statusRulePanels, statusHide, statusQuit};
            break;
        case StatusRule::Mixed:
            run->steps = {statusQuery, statusSettle, statusShow, statusRuleMixed, statusHide, statusQuit};
            break;
    }
    statusNext(run);
}

void runStatusTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        startStatus(index, spec, next);
    });
}

// At exit, after the real quit's stop (C4: keep the real quit for unregistered=1). From writeOverlayAtExit. stops is the
// host's simplaylistStopStatusForQuit calls: the real quit's is one more than status_quit's, since after the trial's guarded
// stop it has nothing left to unregister and nothing else shows it ran.
void writeStatusExit(FILE *file) {
    if (!g_statusTrialRan) return;
    const ProbeStatusCalls calls = probeStatusCalls();
    fprintf(file,
            "# status_exit\t%llu\tprovider=%d unregistered=%llu calls=%llu calls_after_stop=%llu off_main=%llu registers=%llu "
            "stops=%llu\n",
            nowNs(), g_probeStatus ? 1 : 0, calls.unregisters, calls.calls, calls.afterStop, calls.offMain, calls.registers,
            simplaylistProbeStatusCounts().stops);
}

// --- Trial kind "decorated" (p9s-design S7 and C9): a decorator provider's row icons, where each style draws them. ---
//
// docs/OPEN_PATH_PROBE.md, "Decorated rows". measure_open_path.sh --decorated runs it in one launch on a fresh run copy with
// the 10k fixture active and the probe's own decorator registered (probe_sandbox.sh launch --decorator, SPL_PROBE_DECORATOR=1),
// which tints and marks every track it's asked about. Once the launch has settled (waitForLaunchSettled), each of the
// plan's steps writes its settings through the config overlay, as a styles step does, marks the panel for display (a step
// that changes nothing still needs its draw) and waits: the settings applied, the style asked for taken, no panel work out,
// every decoration in view answered (estimatedDecorationsPending) and a draw that has stood for kSettledQuietNs, or
// kDecoratedStepWaitNs. Then a render of what's in view as the estimated trial's look takes it, and for each track row wholly
// in view: its decoration, the place its style draws the icon (-spl_probeIconSlotForRow:: List's gutter column, Rows' slot
// left of the length's gap) and whether that place, less kDecoratedSlotInsetPt all round (the focus ring's 2 pt stroke at
// the row's edges and List's gutter's left), is one colour. The render goes next to the plan as decorated-<step>.png: it
// shows the library. The overlay stays on to the end of the process, so nothing the panel writes from the first step on
// reaches the run copy. S8 (G2): the same render's draw is watched for the group decorations it asks for (noteGroupPrepared,
// for the trial's view alone), against the detected groups the rows in view and List's overscan meet, and each group in view
// is read for its badge, so a List header style 3 step shows whether groups are asked for only where visible.
constexpr uint64_t kDecoratedStepWaitNs = 15 * NSEC_PER_SEC;
constexpr CGFloat kDecoratedSlotInsetPt = 3;
// The rows List's draw prepares decorations for beyond the ones it draws, each way (drawSparseModelInRect:'s overscan).
constexpr NSInteger kDecoratedOverscanRows = 32;

// The groups a draw of the trial's view asks to be prepared while the look renders it (S8, G2), from noteGroupPrepared: the
// row provider's header-row and group-range preparations both note there.
struct DecoratedGroupSpy {
    bool on = false;
    const void *view = nullptr;
    std::set<NSInteger> asked;
};
DecoratedGroupSpy g_decoratedGroupSpy;  // main thread

struct DecoratedRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    __weak SimPlaylistController *panel = nil;
    NSArray *steps = nil;
    NSUInteger step = 0;
    uint64_t stepNs = 0;
    uint64_t appliedAtPost = 0;
    uint64_t drawsAtPost = 0;
    NSInteger asked = -1;  // the step's display_style, -1 when it gives none
};
using DecoratedRunPtr = std::shared_ptr<DecoratedRun>;

// What a step's look counts.
struct DecoratedLook {
    unsigned rows = 0;       // track rows wholly in view (top to bottom)
    unsigned slots = 0;      // of those, with a place for the icon, wholly in view
    unsigned decorated = 0;  // of those, with a decoration whose icon has a glyph
    unsigned inked = 0;      // decorated, and the place isn't one colour
    unsigned stray = 0;      // not decorated, and the place isn't one colour all the same
};

DecoratedLook decoratedLook(SimPlaylistView *view, NSBitmapImageRep *rep) {
    DecoratedLook look;
    const NSRect visible = view.visibleRect;
    NSInteger first = 0;
    NSInteger last = 0;
    [view probeRowsInRect:visible first:&first last:&last];
    for (NSInteger row = first; row <= last; row++) {
        const NSInteger index = [view playlistIndexForRow:row];
        if (index < 0) continue;
        const NSRect rect = [view rectForRow:row];
        if (NSMinY(rect) < NSMinY(visible) || NSMaxY(rect) > NSMaxY(visible)) continue;
        look.rows++;
        const NSRect slot = NSInsetRect([view spl_probeIconSlotForRow:row], kDecoratedSlotInsetPt, kDecoratedSlotInsetPt);
        if (NSIsEmptyRect(slot) || !NSContainsRect(visible, slot)) continue;
        bool hasPixels = false;
        const bool blank = estimatedOneColour(rep, visible, slot, &hasPixels);
        if (!hasPixels) continue;
        look.slots++;
        RowDecoration *decoration = view.decorationsEnabled ? [view probeRowDecorationAt:index] : nil;
        if (decoration.iconId != 0 && glyphForIconId(decoration.iconId)) {
            look.decorated++;
            if (!blank) look.inked++;
        } else if (!blank) {
            look.stray++;
        }
    }
    return look;
}

// What a step's render asked of the group decorations, against what List's draw asks in header style 3: the detected groups
// the rows it draws and kDecoratedOverscanRows each way meet (styles 0 to 2 ask through their header rows instead, so their
// counts are only for the record). In List and Rows; Grid's tiles aren't rows, and every ask counts as outside there.
struct DecoratedGroups {
    unsigned groups = 0;   // detected groups the rows in view meet
    unsigned reach = 0;    // detected groups the rows in view and the overscan meet
    unsigned asks = 0;     // groups the render's draw asked to be prepared
    unsigned outside = 0;  // of those, out of reach
    unsigned missing = 0;  // in reach and not asked for
    unsigned badged = 0;   // of the groups in view, those whose badge the cache has
};

DecoratedGroups decoratedGroups(SimPlaylistView *view, const std::set<NSInteger> &asked) {
    DecoratedGroups out;
    out.asks = (unsigned)asked.size();
    const NSInteger total = [view rowCount];
    if ([view probeDisplayStyle] == simplaylist::kDisplayStyleGrid || total <= 0 || view.groupStarts.count == 0) {
        out.outside = out.asks;
        return out;
    }
    NSInteger first = 0;
    NSInteger last = 0;
    [view probeRowsInRect:view.visibleRect first:&first last:&last];
    const NSInteger inFirst = [view groupIndexForRow:first];
    const NSInteger inLast = [view groupIndexForRow:last];
    const NSInteger reachFirst = [view groupIndexForRow:std::max<NSInteger>(0, first - kDecoratedOverscanRows)];
    const NSInteger reachLast = [view groupIndexForRow:std::min<NSInteger>(total - 1, last + kDecoratedOverscanRows)];
    for (NSInteger group = std::max<NSInteger>(0, reachFirst); group <= reachLast; group++) {
        if (![view isGroupDetected:group]) continue;
        out.reach++;
        if (!asked.count(group)) out.missing++;
        if (group < inFirst || group > inLast) continue;
        out.groups++;
        GroupDecoration *decoration = view.decorationsEnabled ? [view probeGroupDecorationAt:group] : nil;
        if (decoration.badgeText.length > 0) out.badged++;
    }
    for (const NSInteger group : asked) {
        if (group < reachFirst || group > reachLast) out.outside++;
    }
    return out;
}

void decoratedEnd(const DecoratedRunPtr &run, const char *status) {
    note("trial_end", "index=%lu kind=decorated status=%s elapsed_ms=%llu steps=%lu decorate_calls=%llu",
         (unsigned long)run->index, status, (nowNs() - run->startNs) / NSEC_PER_MSEC, (unsigned long)run->step,
         g_decorateCalls.load(std::memory_order_relaxed));
    afterMs(kBetweenTrialsMs, run->next);
}

void decoratedStartStep(DecoratedRunPtr run);

// The step's line and render, then the next step.
void decoratedLookStep(DecoratedRunPtr run, const char *settle) {
    SimPlaylistController *panel = run->panel;
    SimPlaylistView *view = panel.playlistView;
    NSDictionary *step = run->steps[run->step];
    std::string name;
    for (const char *c = (stringField(step, @"name") ?: @"").UTF8String; c && *c; c++) {
        if (std::isalnum((unsigned char)*c) || *c == '_' || *c == '-') name += *c;
    }
    if (name.empty() || name.size() > 32) name = formatted("step%lu", (unsigned long)run->step);
    g_decoratedGroupSpy = DecoratedGroupSpy();
    g_decoratedGroupSpy.view = (__bridge const void *)view;
    g_decoratedGroupSpy.on = true;
    NSBitmapImageRep *rep = estimatedRender(view);
    g_decoratedGroupSpy.on = false;
    const DecoratedLook look = decoratedLook(view, rep);
    const DecoratedGroups groups = decoratedGroups(view, g_decoratedGroupSpy.asked);
    note("decorated_step",
         "index=%lu step=%s asked=%ld style=%ld header=%ld column=%.0f gutter=%.0f decorations=%d rows=%u slots=%u "
         "decorated=%u inked=%u stray=%u groups=%u reach=%u group_asks=%u asks_outside=%u asks_missing=%u badged=%u "
         "settle=%s waited_ms=%llu draws=%llu",
         (unsigned long)run->index, name.c_str(), (long)run->asked, (long)[view probeDisplayStyle],
         (long)view.headerDisplayStyle, view.groupColumnWidth, view.decorationGutterWidth, view.decorationsEnabled ? 1 : 0,
         look.rows, look.slots, look.decorated, look.inked, look.stray, groups.groups, groups.reach, groups.asks,
         groups.outside, groups.missing, groups.badged, settle, (nowNs() - run->stepNs) / NSEC_PER_MSEC,
         g_drawCount - run->drawsAtPost);
    if (rep.CGImage) {
        writeImagePng(rep.CGImage, ("decorated-" + name + ".png").c_str(), "decorated_png");
    } else {
        note("decorated_png", "status=failed reason=no_render");
    }
    run->step++;
    afterMs(kSettledPollMs, ^{
        decoratedStartStep(run);
    });
}

void decoratedWait(DecoratedRunPtr run) {
    try {
        SimPlaylistController *panel = run->panel;
        if (!panel) {
            decoratedEnd(run, "no_panel");
            return;
        }
        SimPlaylistView *view = panel.playlistView;
        const uint64_t now = nowNs();
        const bool settled = g_settingsApplied.load(std::memory_order_relaxed) > run->appliedAtPost &&
                             (run->asked < 0 || [view probeDisplayStyle] == run->asked) &&
                             g_drawCount > run->drawsAtPost && now - g_lastDrawNs >= kSettledQuietNs &&
                             ![panel probeEditWorkPending] && !estimatedDecorationsPending(view);
        if (settled || now - run->stepNs >= kDecoratedStepWaitNs) {
            decoratedLookStep(run, settled ? "ok" : "timeout");
            return;
        }
        afterMs(kSettledPollMs, ^{
            decoratedWait(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        decoratedEnd(run, "error");
    }
}

void decoratedStartStep(DecoratedRunPtr run) {
    if (run->step >= run->steps.count) {
        decoratedEnd(run, "ok");
        return;
    }
    try {
        SimPlaylistController *panel = run->panel;
        if (!panel) {
            decoratedEnd(run, "no_panel");
            return;
        }
        id step = run->steps[run->step];
        NSDictionary *settings = [step isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)step)[@"settings"] : nil;
        if (![settings isKindOfClass:[NSDictionary class]]) settings = @{};
        run->asked = -1;
        NSInteger asked = 0;
        if (integerField(settings, @"display_style", &asked)) run->asked = asked;
        run->appliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
        run->drawsAtPost = g_drawCount;
        run->stepNs = nowNs();
        configOverlay().setOn(true);
        for (NSString *key in settings) {
            id value = settings[key];
            if ([value isKindOfClass:[NSNumber class]]) {
                configOverlay().writeInt(key.UTF8String, [(NSNumber *)value longLongValue]);
            } else if ([value isKindOfClass:[NSString class]]) {
                configOverlay().writeString(key.UTF8String, [(NSString *)value UTF8String]);
            } else {
                note("decorated_error", "step=%lu bad_setting key=%s", (unsigned long)run->step, key.UTF8String);
            }
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        [panel.playlistView setNeedsDisplay:YES];
        afterMs(kSettledPollMs, ^{
            decoratedWait(run);
        });
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        decoratedEnd(run, "error");
    }
}

void startDecorated(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    SimPlaylistController *panel = g_controller ?: SimPlaylistCallbackManager_probeControllers().firstObject;
    id steps = spec[@"steps"];
    auto run = std::make_shared<DecoratedRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    run->panel = panel;
    run->steps = [steps isKindOfClass:[NSArray class]] ? (NSArray *)steps : @[];
    note("trial_begin", "index=%lu kind=decorated provider=%d steps=%lu gutter=%.0f", (unsigned long)index,
         g_probeDecoratorRegistered ? 1 : 0, (unsigned long)run->steps.count, panel.playlistView.decorationGutterWidth);
    if (!panel) {
        note("trial_error", "index=%lu reason=no_panel", (unsigned long)index);
        decoratedEnd(run, "no_panel");
        return;
    }
    decoratedStartStep(run);
}

void runDecoratedTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        waitForLaunchSettled(index, nowNs(), "decorated_settle", ^{
            startDecorated(index, spec, next);
        });
    });
}

// --- Trial kind "fields" (P9S-F): what a component's field refresh costs SimPlaylist, and C10. ---
//
// docs/OPEN_PATH_PROBE.md, "Fields refresh". measure_open_path.sh --fields runs it in one launch on a fresh run copy with the
// 10k fixture active and the probe's own field provider registered (probe_sandbox.sh launch --fields, SPL_PROBE_FIELDS=1).
// probe_fields below answers one title-formatting field, %spl_probe_field%, from a store of values by track, as Intake's
// metadb_display_field_provider answers %intake_status%: the trial sets values for some tracks, then calls
// metadb_io::dispatch_refresh with those tracks alone, on main, at most once a second, as Intake does. With no trial
// running, or for a track with no value, it answers nothing (false), so no other trial or field changes. Nothing of it
// ships: the whole file is probe-only, and the host side has only timers (metadb_cb, cb_flush, job_land).
//
// The trial, from the first draw:
//   ready     the 10k fixture made active (the host goes back at launch to the playlist it remembers, D46), the group
//             header OpenPathProbeCore.h's kFieldsHeader ("[%album artist% - ][%album%][ %spl_probe_field%]", no group
//             pattern, no subgroups) installed through the config overlay as Preferences saves a preset, and the launch
//             settled with it (fields_settle). With no group pattern a group starts where its header changes, so a value
//             changes the groups as well as the header text
//   rounds    the plan's rounds, each at least gap_ms after the one before and after that one went quiet: k rows from
//             the top row in view (contiguous), spread over the list (scattered) or every row (all) given the round's
//             value ("fr<n>"), then dispatch_refresh for those tracks. The watched rows' headers (up to 16 of the rows) are
//             read from the view's model, not pixels, every kFieldsPollMs until each ends in the value or
//             kFieldsUpdateCapNs has gone, then the panels go quiet (no note waiting for its flush, no work out). The
//             watch on the marks meanwhile takes the main thread's pieces (metadb_cb, cb_flush, find_hop, job_land,
//             rebuild, span_sync), the lookup off main (find_bg), what was read again and how many tracks (span_sync,
//             span_bg, sync, val_bg, and query_called's tracks by thread), and any of the main pieces marked off main
//   storm     the plan's storm: storm.rounds rounds of storm.k scattered rows, each with its own value ("fs<n>") and its
//             own rows, one each storm.gap_ms, with the same lines
//   c10       C10 (p9s-design): kFieldsC10Rows rows of the 10k fixture from its top row in view (contiguous), then the 50k
//             fixture made active and settled; those tracks given "fc01" and refreshed while the 10k fixture is off
//             screen (the 50k fixture holds them too, so its panel takes the refresh as a list on screen does); then the
//             10k fixture made active again: whether its cache entry was clean (cache_e's freshness), what completed it
//             (groups_complete), whether a validation ran, and whether and when its headers show the value
//   put back  the playlist active as the trial began made active again, the provider off (it answers nothing), and
//             every track it ever gave a value refreshed, so every list and cache drops them, and let go of on main
//             (takeHeld). The overlay stays on to the end of the process, as the group pattern trial's does
//
// The trial's lines:
//
//   # trial_begin     index= kind=fields provider=0|1 setting=header panels= rounds= storm= display=on|off locked=0|1|-
//   # fields_settle   index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1
//   # fields_ready    index= shown=<class> up=full|window|flat|none count= groups= applied=0|1 spec_hash=
//   # fields_round    index= round= phase=round|storm k= layout=contiguous|scattered|all up= watched= in_view= gap_ms=
//                     refresh_ms= cb_ms= cb_tracks= hook=0|1|- flush_ms= find_hop_ms= inline_ms= land_ms= rebuild_ms=
//                     main_ms= lookups= lookup_ms= found= reread=<inline+bg+window+validation+open>|none main_tracks=
//                     bg_tracks= reread_ms= field_calls= latency_ms=<ms>|- updated=0|1 quiet=ok|timeout off_main=
//   # fields_away     index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1   (C10's 50k settle)
//   # fields_c10      index= step=away shown=<class> rows= shared=   (or step=away skipped=no_fixture|no_rows)
//   # fields_c10      index= step=refresh rows= refresh_ms= cb_ms= lookups= found= main_ms= quiet=ok|timeout off_main=
//   # fields_c10      index= step=back shown=<class> hit=0|1|- freshness=clean|file|marked|epoch|none|-
//                     completion=clean|validate|window|sync_full|...|- validated=0|1 val_changed=0|1|- watched= in_view=
//                     main_ms= reread= bg_tracks= reread_ms= latency_ms=<ms>|- updated=0|1 quiet=ok|timeout off_main=
//   # fields_put_back index= handles= active_back=0|1 provider_off=0|1 quiet=ok|timeout
//   # fields_error    index= reason=bad_round round= | reason=bad_storm | reason=fixture_not_shown round=
//   # trial_end       index= kind=fields status=ok|no_panel|no_provider|no_fixture|lost_fixture|error elapsed_ms= rounds=
//                     storm= guard_stops=
//
// main_ms is how long the main pieces cover together, each instant once (an inline span is inside a lookup's answer, a
// flush inside a job's landing); refresh_ms is the host's dispatch_refresh call, every component's callbacks in it if the
// host calls them there; reread_ms is span_bg and val_bg, off main, queued to read. A playlist's class is boundRefClass's
// (f10k, f50k, other). Only the probe's own text (its values, classes and counts) reaches the events file: never a
// header, a tag or a name.

constexpr int64_t kFieldsPollMs = 2;                           // the watched headers read again
constexpr uint64_t kFieldsUpdateCapNs = 3 * NSEC_PER_SEC;      // a round's headers show its value within this, or updated=0
constexpr uint64_t kFieldsC10CapNs = 5 * NSEC_PER_SEC;         // the switch back: a validation of the whole list off main
constexpr uint64_t kFieldsQuietCapNs = 5 * NSEC_PER_SEC;
constexpr uint64_t kFieldsPutBackQuietNs = 15 * NSEC_PER_SEC;  // every track refreshed once more
constexpr int64_t kFieldsQuietPollMs = 5;
constexpr unsigned kFieldsQuietLooks = 3;                      // quiet this many looks in a row
constexpr int64_t kFieldsDefaultGapMs = 1000;                  // Intake refreshes at most once a second
constexpr int64_t kFieldsAppliedWaitMs = 5000;
constexpr int64_t kFieldsAwayShowMs = 5000;
constexpr size_t kFieldsC10Rows = 16;

// SimPlaylist's on_changed_sorted calls so far (metadb_cb_e, from mark()), so a wait for quiet can wait for the callback
// a refresh brings first, whether or not the host makes it inside dispatch_refresh.
std::atomic<uint64_t> g_metadbCallbacks{0};

class probe_fields;
// The one instance, from its constructor: null in a launch without SPL_PROBE_FIELDS=1. Never reset; the instance itself goes
// at exit with its factory, holding no handle by then (takeHeld at the put back and at on_quit).
probe_fields *g_probeFields = nullptr;

// %spl_probe_field%: the value the trial gave a track, while the trial has it on. The host calls it from any thread, inside
// its metadb lock, detection's parallel reads several at once, so the values are read under a shared lock and written
// under an exclusive one, on main, before the refresh that says they changed.
class probe_fields : public metadb_display_field_provider_v2 {
public:
    probe_fields() { g_probeFields = this; }

    t_uint32 get_field_count() override { return 1; }

    void get_field_name(t_uint32 index, pfc::string_base &out) override {
        if (index == 0) out.set_string(spl_probe::kFieldsFieldName);
    }

    bool process_field(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) override {
        return answer(index, handle, out);
    }

    bool process_field_v2(t_uint32 index, metadb_handle *handle, metadb_v2::rec_t const &, titleformat_text_out *out) override {
        return answer(index, handle, out);
    }

    // The trial's side, on main.
    void setOn(bool on) {
        std::unique_lock<std::shared_mutex> lock(m_mutex);
        m_on = on;
    }

    // Each of tracks given value. Each is held from its first value on, so its pointer names it while its value stands.
    void setValues(const metadb_handle_list &tracks, const std::string &value) {
        std::vector<metadb_handle_ptr> fresh;
        {
            std::unique_lock<std::shared_mutex> lock(m_mutex);
            for (t_size i = 0; i < tracks.get_count(); i++) {
                const metadb_handle_ptr &track = tracks[i];
                if (!track.is_valid()) continue;
                if (m_values.insert_or_assign(track.get_ptr(), value).second) fresh.push_back(track);
            }
        }
        for (const metadb_handle_ptr &track : fresh) m_held.add_item(track);
    }

    // Off, every value forgotten, and every track it has given one handed to the caller, whose list lets them go on main.
    // The instance is the factory's, a local static destroyed in exit's __cxa_finalize, where a handle released is the
    // quit crash of DEVLOG's 2026-11-06 entry, so it holds none by then. Main thread.
    metadb_handle_list takeHeld() {
        {
            std::unique_lock<std::shared_mutex> lock(m_mutex);
            m_on = false;
            m_values.clear();
        }
        metadb_handle_list held = m_held;
        m_held.remove_all();
        return held;
    }

    uint64_t calls() const { return m_calls.load(std::memory_order_relaxed); }

private:
    bool answer(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) {
        m_calls.fetch_add(1, std::memory_order_relaxed);
        if (index != 0 || !handle || !out) return false;
        std::shared_lock<std::shared_mutex> lock(m_mutex);
        if (!m_on) return false;
        const auto found = m_values.find(handle);
        if (found == m_values.end()) return false;
        out->write(titleformat_inputtypes::meta, found->second.c_str());
        return true;
    }

    std::shared_mutex m_mutex;
    bool m_on = false;
    std::unordered_map<const metadb_handle *, std::string> m_values;
    metadb_handle_list m_held;  // main thread
    std::atomic<uint64_t> m_calls{0};
};

// What a round's watch takes from the marks while it's on (mark() calls noteFieldsMark). The main thread's pieces and what
// they found on main; the rest from any thread, in atomics.
struct FieldsWatch {
    std::atomic<bool> on{false};
    // Main thread only.
    spl_probe::FieldsMainTally main;
    spl_probe::FieldsRereads rereads;  // inline spans, windows and opens; span_bg and val_bg are below
    int64_t cbTracks = 0;
    int32_t cbHook = -1;
    int32_t cacheHit = -1;    // the first cache_e's a
    int32_t freshness = -1;   // and its b
    int32_t completion = -1;  // the last groups_complete's a
    int32_t valChanged = -1;  // the last val_main_e's a
    // Any thread.
    std::atomic<uint64_t> findBegin{0};
    std::atomic<uint64_t> findNs{0};
    std::atomic<uint64_t> found{0};
    std::atomic<unsigned> finds{0};
    std::atomic<uint64_t> spanBgBegin{0};
    std::atomic<uint64_t> spanBgNs{0};
    std::atomic<unsigned> spanBgs{0};
    std::atomic<uint64_t> valBgBegin{0};
    std::atomic<uint64_t> valBgNs{0};
    std::atomic<unsigned> valBgs{0};
    std::atomic<uint64_t> mainTracks{0};  // query_called's tracks on main, the background builder's aside
    std::atomic<uint64_t> bgTracks{0};    // and off main
    std::atomic<unsigned> offMain{0};     // a main piece marked off main

    // On main, with the watch off.
    void reset() {
        main = spl_probe::FieldsMainTally();
        rereads = spl_probe::FieldsRereads();
        cbTracks = 0;
        cbHook = -1;
        cacheHit = -1;
        freshness = -1;
        completion = -1;
        valChanged = -1;
        for (std::atomic<uint64_t> *value :
             {&findBegin, &findNs, &found, &spanBgBegin, &spanBgNs, &valBgBegin, &valBgNs, &mainTracks, &bgTracks}) {
            value->store(0, std::memory_order_relaxed);
        }
        for (std::atomic<unsigned> *value : {&finds, &spanBgs, &valBgs, &offMain}) value->store(0, std::memory_order_relaxed);
    }
};
FieldsWatch g_fieldsWatch;

// A span off main that may begin on one thread and end on another (span_bg and val_bg begin on main as they're queued):
// its begin kept, its length added at its end.
void fieldsSpanEnd(std::atomic<uint64_t> &begin, std::atomic<uint64_t> &total, std::atomic<unsigned> &count, uint64_t t) {
    const uint64_t began = begin.exchange(0, std::memory_order_relaxed);
    if (began != 0 && t >= began) total.fetch_add(t - began, std::memory_order_relaxed);
    count.fetch_add(1, std::memory_order_relaxed);
}

// From mark(), while the watch is on, on whichever thread marked.
void noteFieldsMark(uint16_t ev, int32_t a, int32_t b, int32_t c, uint64_t t) {
    FieldsWatch &w = g_fieldsWatch;
    const bool onMain = pthread_main_np() != 0;
    auto piece = [&](spl_probe::FieldsPiece which, bool begins) {
        if (!onMain) {
            w.offMain.fetch_add(1, std::memory_order_relaxed);
            return;
        }
        if (begins) {
            w.main.begin(which, t);
        } else {
            w.main.end(which, t);
        }
    };
    switch (ev) {
        case metadb_cb_b: piece(spl_probe::fields_callback, true); break;
        case metadb_cb_e:
            piece(spl_probe::fields_callback, false);
            if (onMain) {
                w.cbTracks += a;
                w.cbHook = b;
            }
            break;
        case cb_flush_b: piece(spl_probe::fields_flush, true); break;
        case cb_flush_e: piece(spl_probe::fields_flush, false); break;
        case find_hop_b: piece(spl_probe::fields_find_hop, true); break;
        case find_hop_e: piece(spl_probe::fields_find_hop, false); break;
        case job_land_b: piece(spl_probe::fields_land, true); break;
        case job_land_e: piece(spl_probe::fields_land, false); break;
        case rebuild_b: piece(spl_probe::fields_rebuild, true); break;
        case rebuild_e:
            piece(spl_probe::fields_rebuild, false);
            if (onMain) w.rereads.opens++;
            break;
        case span_sync_b: piece(spl_probe::fields_inline, true); break;
        case span_sync_e:
            piece(spl_probe::fields_inline, false);
            if (onMain) w.rereads.inlineSpans++;
            break;
        case sync_e:
            if (onMain) w.rereads.windows++;
            break;
        case find_bg_b: w.findBegin.store(t, std::memory_order_relaxed); break;
        case find_bg_e:
            fieldsSpanEnd(w.findBegin, w.findNs, w.finds, t);
            w.found.fetch_add((uint64_t)std::max(a, 0), std::memory_order_relaxed);
            break;
        case span_bg_b: w.spanBgBegin.store(t, std::memory_order_relaxed); break;
        case span_bg_e: fieldsSpanEnd(w.spanBgBegin, w.spanBgNs, w.spanBgs, t); break;
        case val_bg_b: w.valBgBegin.store(t, std::memory_order_relaxed); break;
        case val_bg_e: fieldsSpanEnd(w.valBgBegin, w.valBgNs, w.valBgs, t); break;
        case query_called:
            if (b != 2) (onMain ? w.mainTracks : w.bgTracks).fetch_add((uint64_t)std::max(c, 0), std::memory_order_relaxed);
            break;
        case cache_e:
            if (onMain && w.cacheHit < 0) {
                w.cacheHit = a;
                w.freshness = b;
            }
            break;
        case groups_complete:
            if (onMain) w.completion = a;
            break;
        case val_main_e:
            if (onMain) w.valChanged = a;
            break;
        default:
            break;
    }
}

struct FieldsRoundSpec {
    size_t k = 0;  // asked; all ignores it
    spl_probe::FieldsLayout layout = spl_probe::FieldsLayout::Contiguous;
    bool storm = false;
    unsigned number = 0;  // from 1, in its phase
};

struct FieldsRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    uint64_t startNs = 0;
    __weak SimPlaylistController *panel = nil;
    BoundRefs refs;
    std::string back;  // the playlist active as the trial began, as GUID text
    std::vector<FieldsRoundSpec> rounds;
    size_t round = 0;
    int64_t gapMs = kFieldsDefaultGapMs;
    int64_t stormGapMs = kFieldsDefaultGapMs;
    unsigned roundsDone = 0;
    unsigned stormDone = 0;
    uint64_t lastRefreshNs = 0;
    uint64_t appliedAtPost = 0;
    // C10's.
    std::vector<size_t> c10Rows;
    metadb_handle_list c10Tracks;
    size_t c10Shared = 0;  // of c10Tracks, those the 50k fixture holds too
    std::string c10Token;
};
using FieldsRunPtr = std::shared_ptr<FieldsRun>;

// One round, or C10's switch back, as it goes.
struct FieldsRoundState {
    FieldsRoundSpec spec;
    std::string token;
    std::vector<size_t> rows;
    std::vector<size_t> watched;
    size_t inView = 0;
    std::string up;
    uint64_t gapNs = 0;
    uint64_t startNs = 0;      // dispatch_refresh's start, or the switch's
    uint64_t refreshEndNs = 0;
    uint64_t updatedNs = 0;
    uint64_t fieldCallsBefore = 0;
};
using FieldsRoundPtr = std::shared_ptr<FieldsRoundState>;

// What the panel has up: every group detected (full), a window, rows with no groups (flat), or no rows (none).
const char *fieldsUp(SimPlaylistView *view) {
    if (!view || view.itemCount == 0) return "none";
    const NSUInteger groups = view.groupStarts.count;
    if (groups == 0) return "flat";
    const NSRange detected = view.detectedGroupRange;
    return detected.location == 0 && NSMaxRange(detected) >= groups ? "full" : "window";
}

// The playlist indices of the first and the last track row in view; false with none.
bool fieldsTracksInView(SimPlaylistView *view, size_t *first, size_t *last) {
    if (!view) return false;
    NSInteger firstRow = -1, lastRow = -1;
    [view probeRowsInRect:view.visibleRect first:&firstRow last:&lastRow];
    bool any = false;
    for (NSInteger row = std::max<NSInteger>(firstRow, 0); row <= lastRow; row++) {
        const NSInteger index = [view playlistIndexForRow:row];
        if (index < 0) continue;
        if (!any || (size_t)index < *first) *first = (size_t)index;
        if (!any || (size_t)index > *last) *last = (size_t)index;
        any = true;
    }
    return any;
}

size_t fieldsCountInView(SimPlaylistView *view, const std::vector<size_t> &rows) {
    size_t first = 0, last = 0;
    if (!fieldsTracksInView(view, &first, &last)) return 0;
    return (size_t)std::count_if(rows.begin(), rows.end(), [&](size_t row) { return row >= first && row <= last; });
}

// The group a playlist index is in, by the view's starts; -1 for none.
NSInteger fieldsGroupOf(NSArray<NSNumber *> *starts, size_t index) {
    NSInteger lo = 0, hi = (NSInteger)starts.count - 1, found = -1;
    while (lo <= hi) {
        const NSInteger mid = lo + (hi - lo) / 2;
        if ((size_t)starts[(NSUInteger)mid].integerValue <= index) {
            found = mid;
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return found;
}

// Whether every watched row's group header, in the view's model, shows token: a detected group whose header ends in it.
bool fieldsHeadersShow(SimPlaylistView *view, const std::vector<size_t> &rows, const std::string &token) {
    if (!view || rows.empty()) return false;
    NSArray<NSNumber *> *starts = view.groupStarts;
    NSArray<NSString *> *headers = view.groupHeaders;
    for (size_t row : rows) {
        const NSInteger group = fieldsGroupOf(starts, row);
        if (group < 0 || (NSUInteger)group >= headers.count || ![view isGroupDetected:group]) return false;
        if (!spl_probe::fieldsHeaderShows(headers[(NSUInteger)group].UTF8String ?: "", token)) return false;
    }
    return true;
}

std::string fieldsShownClass(const FieldsRun &run) {
    NSString *current = [run.panel probePanelSummary][@"current"];
    return boundRefClass(run.refs, [current isKindOfClass:[NSString class]] ? std::string(current.UTF8String ?: "") : "");
}

bool fieldsPanelsQuiet() {
    if (SimPlaylistCallbackManager::instance().changesPending()) return false;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if ([controller probeEditWorkPending]) return false;
    }
    return true;
}

// Polls every kFieldsQuietPollMs until no note waits for its flush and no panel has work out, kFieldsQuietLooks looks in a
// row, or capNs has gone, then then(whether it was). With callbacksBefore other than UINT64_MAX, a look counts only once
// SimPlaylist's metadb callback has come since: a refresh's flush can't be missed by looking before its callback.
void fieldsWaitQuiet(uint64_t startNs, uint64_t capNs, uint64_t callbacksBefore, unsigned looks, void (^then)(bool quiet)) {
    const bool called = callbacksBefore == UINT64_MAX || g_metadbCallbacks.load(std::memory_order_relaxed) > callbacksBefore;
    looks = called && fieldsPanelsQuiet() ? looks + 1 : 0;
    if (looks >= kFieldsQuietLooks) {
        then(true);
        return;
    }
    if (nowNs() - startNs >= capNs) {
        then(false);
        return;
    }
    afterMs(kFieldsQuietPollMs, ^{
        fieldsWaitQuiet(startNs, capNs, callbacksBefore, looks, then);
    });
}

void fieldsFinish(const FieldsRunPtr &run, const char *status) {
    g_fieldsWatch.on.store(false, std::memory_order_relaxed);
    // Cut short: the provider off and its tracks refreshed, unwaited, so nothing after this trial sees its values.
    if (strcmp(status, "ok") != 0 && g_probeFields) {
        const metadb_handle_list held = g_probeFields->takeHeld();
        if (held.get_count() > 0) metadb_io::get()->dispatch_refresh(held);
    }
    note("trial_end", "index=%lu kind=fields status=%s elapsed_ms=%llu rounds=%u storm=%u guard_stops=%u",
         (unsigned long)run->index, status, (nowNs() - run->startNs) / NSEC_PER_MSEC, run->roundsDone, run->stormDone,
         g_guardStops);
    flush(nullptr);
    dispatch_block_t next = run->next;
    run->next = nil;
    if (next) afterMs(kBetweenTrialsMs, next);
}

// As in waitUntilSettled: libdispatch isn't exception-transparent.
void fieldsGuard(const FieldsRunPtr &run, void (^body)(void)) {
    try {
        body();
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        fieldsFinish(run, "error");
    }
}

double fieldsMs(uint64_t ns) {
    return (double)ns / 1e6;
}

std::string fieldsLatency(const FieldsRoundState &state) {
    return state.updatedNs != 0 ? formatted("%.2f", fieldsMs(state.updatedNs - state.startNs)) : std::string("-");
}

// The watch's re-reads: what it saw on main, with the spans off main.
spl_probe::FieldsRereads fieldsRereads(const FieldsWatch &w) {
    spl_probe::FieldsRereads rereads = w.rereads;
    rereads.bgSpans = w.spanBgs.load(std::memory_order_relaxed);
    rereads.validations = w.valBgs.load(std::memory_order_relaxed);
    return rereads;
}

void fieldsRound(FieldsRunPtr run);
void fieldsC10(FieldsRunPtr run);
void fieldsPutBack(FieldsRunPtr run);

void fieldsRoundEnd(FieldsRunPtr run, FieldsRoundPtr state, bool quiet) {
    fieldsGuard(run, ^{
        FieldsWatch &w = g_fieldsWatch;
        w.on.store(false, std::memory_order_relaxed);
        const spl_probe::FieldsMainTally &m = w.main;
        note("fields_round",
             "index=%lu round=%u phase=%s k=%zu layout=%s up=%s watched=%zu in_view=%zu gap_ms=%.0f refresh_ms=%.2f "
             "cb_ms=%.2f cb_tracks=%lld hook=%s flush_ms=%.2f find_hop_ms=%.2f inline_ms=%.2f land_ms=%.2f rebuild_ms=%.2f "
             "main_ms=%.2f lookups=%u lookup_ms=%.2f found=%llu reread=%s main_tracks=%llu bg_tracks=%llu reread_ms=%.2f "
             "field_calls=%llu latency_ms=%s updated=%d quiet=%s off_main=%u",
             (unsigned long)run->index, state->spec.number, state->spec.storm ? "storm" : "round", state->rows.size(),
             spl_probe::fieldsLayoutName(state->spec.layout), state->up.c_str(), state->watched.size(), state->inView,
             fieldsMs(state->gapNs), fieldsMs(state->refreshEndNs - state->startNs), fieldsMs(m.sums[spl_probe::fields_callback]),
             (long long)w.cbTracks, w.cbHook < 0 ? "-" : (w.cbHook ? "1" : "0"), fieldsMs(m.sums[spl_probe::fields_flush]),
             fieldsMs(m.sums[spl_probe::fields_find_hop]), fieldsMs(m.sums[spl_probe::fields_inline]),
             fieldsMs(m.sums[spl_probe::fields_land]), fieldsMs(m.sums[spl_probe::fields_rebuild]), fieldsMs(m.coveredNs()),
             w.finds.load(std::memory_order_relaxed), fieldsMs(w.findNs.load(std::memory_order_relaxed)),
             (unsigned long long)w.found.load(std::memory_order_relaxed), spl_probe::fieldsRereadText(fieldsRereads(w)).c_str(),
             (unsigned long long)w.mainTracks.load(std::memory_order_relaxed),
             (unsigned long long)w.bgTracks.load(std::memory_order_relaxed),
             fieldsMs(w.spanBgNs.load(std::memory_order_relaxed) + w.valBgNs.load(std::memory_order_relaxed)),
             (unsigned long long)(g_probeFields->calls() - state->fieldCallsBefore), fieldsLatency(*state).c_str(),
             state->updatedNs != 0 ? 1 : 0, quiet ? "ok" : "timeout", w.offMain.load(std::memory_order_relaxed));
        if (state->spec.storm) {
            run->stormDone++;
        } else {
            run->roundsDone++;
        }
        run->round++;
        flush(nullptr);
        fieldsRound(run);
    });
}

// The round's headers read from the model until they show its value, then the panels quiet.
void fieldsWaitUpdated(FieldsRunPtr run, FieldsRoundPtr state, uint64_t callbacksBefore) {
    fieldsGuard(run, ^{
        const uint64_t now = nowNs();
        if (state->updatedNs == 0 && fieldsHeadersShow(run->panel.playlistView, state->watched, state->token)) {
            state->updatedNs = now;
        }
        if (state->updatedNs != 0 || now - state->startNs >= kFieldsUpdateCapNs) {
            fieldsWaitQuiet(nowNs(), kFieldsQuietCapNs, callbacksBefore, 0, ^(bool quiet) {
                fieldsRoundEnd(run, state, quiet);
            });
            return;
        }
        afterMs(kFieldsPollMs, ^{
            fieldsWaitUpdated(run, state, callbacksBefore);
        });
    });
}

void fieldsRound(FieldsRunPtr run) {
    fieldsGuard(run, ^{
        if (run->round >= run->rounds.size()) {
            fieldsC10(run);
            return;
        }
        const FieldsRoundSpec spec = run->rounds[run->round];
        const int64_t gapMs = spec.storm ? run->stormGapMs : run->gapMs;
        const uint64_t now = nowNs();
        if (run->lastRefreshNs != 0) {
            const uint64_t due = run->lastRefreshNs + (uint64_t)gapMs * NSEC_PER_MSEC;
            if (now < due) {
                afterMs((int64_t)((due - now + NSEC_PER_MSEC - 1) / NSEC_PER_MSEC), ^{
                    fieldsRound(run);
                });
                return;
            }
        }
        SimPlaylistController *panel = run->panel;
        SimPlaylistView *view = panel.playlistView;
        const size_t f10k = playlistIndexOfGuidText(run->refs.f10k);
        if (!panel || f10k == SIZE_MAX || panelPlaylist(panel) != f10k) {
            note("fields_error", "index=%lu reason=fixture_not_shown round=%lu", (unsigned long)run->index,
                 (unsigned long)run->round);
            fieldsFinish(run, "lost_fixture");
            return;
        }
        auto manager = playlist_manager::get();
        const size_t count = manager->playlist_get_item_count(f10k);
        NSInteger top = 0;
        double offset = 0;
        if (![panel probeAnchorIndex:&top offset:&offset] || top < 0) top = 0;
        auto state = std::make_shared<FieldsRoundState>();
        state->spec = spec;
        state->token = spl_probe::fieldsToken(spec.storm ? "fs" : "fr", spec.number);
        state->rows = spl_probe::fieldsRoundRows(count, spec.k, spec.layout, (size_t)top, (size_t)spec.number * 7);
        state->watched = spl_probe::fieldsWatchedRows(state->rows);
        state->inView = fieldsCountInView(view, state->rows);
        state->up = fieldsUp(view);
        state->gapNs = run->lastRefreshNs != 0 ? now - run->lastRefreshNs : 0;
        pfc::bit_array_bittable mask(count);
        for (size_t row : state->rows) mask.set(row, true);
        metadb_handle_list tracks;
        manager->playlist_get_items(f10k, tracks, mask);
        // As Intake does: the values first, then the refresh for the tracks whose value changed, on main.
        g_probeFields->setValues(tracks, state->token);
        g_fieldsWatch.reset();
        state->fieldCallsBefore = g_probeFields->calls();
        const uint64_t callbacksBefore = g_metadbCallbacks.load(std::memory_order_relaxed);
        g_fieldsWatch.on.store(true, std::memory_order_relaxed);
        state->startNs = nowNs();
        metadb_io::get()->dispatch_refresh(tracks);
        state->refreshEndNs = nowNs();
        run->lastRefreshNs = state->startNs;
        fieldsWaitUpdated(run, state, callbacksBefore);
    });
}

void fieldsC10End(FieldsRunPtr run, FieldsRoundPtr state, bool quiet) {
    fieldsGuard(run, ^{
        FieldsWatch &w = g_fieldsWatch;
        w.on.store(false, std::memory_order_relaxed);
        SimPlaylistView *view = run->panel.playlistView;
        note("fields_c10",
             "index=%lu step=back shown=%s hit=%s freshness=%s completion=%s validated=%d val_changed=%s watched=%zu "
             "in_view=%zu main_ms=%.2f reread=%s bg_tracks=%llu reread_ms=%.2f latency_ms=%s updated=%d quiet=%s off_main=%u",
             (unsigned long)run->index, fieldsShownClass(*run).c_str(),
             w.cacheHit < 0 ? "-" : (w.cacheHit ? "1" : "0"), spl_probe::fieldsFreshnessName(w.freshness),
             spl_probe::fieldsCompletionName(w.completion), w.valBgs.load(std::memory_order_relaxed) > 0 ? 1 : 0,
             w.valChanged < 0 ? "-" : (w.valChanged ? "1" : "0"), state->watched.size(),
             fieldsCountInView(view, state->watched), fieldsMs(w.main.coveredNs()),
             spl_probe::fieldsRereadText(fieldsRereads(w)).c_str(),
             (unsigned long long)w.bgTracks.load(std::memory_order_relaxed),
             fieldsMs(w.spanBgNs.load(std::memory_order_relaxed) + w.valBgNs.load(std::memory_order_relaxed)),
             fieldsLatency(*state).c_str(), state->updatedNs != 0 ? 1 : 0, quiet ? "ok" : "timeout",
             w.offMain.load(std::memory_order_relaxed));
        flush(nullptr);
        fieldsPutBack(run);
    });
}

// The 10k fixture on screen again, and its C10 rows' headers read until they show C10's value.
void fieldsC10WaitUpdated(FieldsRunPtr run, FieldsRoundPtr state) {
    fieldsGuard(run, ^{
        const uint64_t now = nowNs();
        const size_t f10k = playlistIndexOfGuidText(run->refs.f10k);
        if (state->updatedNs == 0 && f10k != SIZE_MAX && panelPlaylist(run->panel) == f10k &&
            fieldsHeadersShow(run->panel.playlistView, state->watched, state->token)) {
            state->updatedNs = now;
        }
        if (state->updatedNs != 0 || now - state->startNs >= kFieldsC10CapNs) {
            fieldsWaitQuiet(nowNs(), kFieldsQuietCapNs, UINT64_MAX, 0, ^(bool quiet) {
                fieldsC10End(run, state, quiet);
            });
            return;
        }
        afterMs(kFieldsPollMs, ^{
            fieldsC10WaitUpdated(run, state);
        });
    });
}

void fieldsC10Back(FieldsRunPtr run) {
    fieldsGuard(run, ^{
        const size_t f10k = playlistIndexOfGuidText(run->refs.f10k);
        if (f10k == SIZE_MAX) {
            note("fields_error", "index=%lu reason=fixture_not_shown round=c10", (unsigned long)run->index);
            fieldsFinish(run, "lost_fixture");
            return;
        }
        auto state = std::make_shared<FieldsRoundState>();
        state->token = run->c10Token;
        state->watched = spl_probe::fieldsWatchedRows(run->c10Rows);
        g_fieldsWatch.reset();
        g_fieldsWatch.on.store(true, std::memory_order_relaxed);
        state->startNs = nowNs();
        playlist_manager::get()->set_active_playlist(f10k);
        fieldsC10WaitUpdated(run, state);
    });
}

// C10's tracks given their value and refreshed while the 50k fixture is on screen, the 10k fixture not.
void fieldsC10Refresh(FieldsRunPtr run) {
    fieldsGuard(run, ^{
        run->c10Token = spl_probe::fieldsToken("fc", 1);
        g_probeFields->setValues(run->c10Tracks, run->c10Token);
        g_fieldsWatch.reset();
        const uint64_t callbacksBefore = g_metadbCallbacks.load(std::memory_order_relaxed);
        g_fieldsWatch.on.store(true, std::memory_order_relaxed);
        const uint64_t startNs = nowNs();
        metadb_io::get()->dispatch_refresh(run->c10Tracks);
        const uint64_t refreshEndNs = nowNs();
        fieldsWaitQuiet(nowNs(), kFieldsQuietCapNs, callbacksBefore, 0, ^(bool quiet) {
            fieldsGuard(run, ^{
                FieldsWatch &w = g_fieldsWatch;
                w.on.store(false, std::memory_order_relaxed);
                note("fields_c10",
                     "index=%lu step=refresh rows=%zu refresh_ms=%.2f cb_ms=%.2f lookups=%u found=%llu main_ms=%.2f quiet=%s "
                     "off_main=%u",
                     (unsigned long)run->index, run->c10Rows.size(), fieldsMs(refreshEndNs - startNs),
                     fieldsMs(w.main.sums[spl_probe::fields_callback]), w.finds.load(std::memory_order_relaxed),
                     (unsigned long long)w.found.load(std::memory_order_relaxed), fieldsMs(w.main.coveredNs()),
                     quiet ? "ok" : "timeout", w.offMain.load(std::memory_order_relaxed));
                flush(nullptr);
                afterMs(kBetweenTrialsMs, ^{
                    fieldsC10Back(run);
                });
            });
        });
    });
}

void fieldsC10(FieldsRunPtr run) {
    fieldsGuard(run, ^{
        SimPlaylistController *panel = run->panel;
        auto manager = playlist_manager::get();
        const size_t f10k = playlistIndexOfGuidText(run->refs.f10k);
        const size_t f50k = playlistIndexOfGuidText(run->refs.f50k);
        if (!panel || f10k == SIZE_MAX || f50k == SIZE_MAX) {
            note("fields_c10", "index=%lu step=away skipped=no_fixture", (unsigned long)run->index);
            fieldsPutBack(run);
            return;
        }
        // kFieldsC10Rows rows from the 10k fixture's top row in view, as a contiguous round's. The 50k fixture is built from
        // the same sources and holds every track of the 10k fixture, so the refresh reaches the list on screen too, rows it
        // holds elsewhere (shared= counts them); C10 asks only that the 10k fixture isn't on screen when it comes.
        NSInteger top = 0;
        double offset = 0;
        if (![panel probeAnchorIndex:&top offset:&offset] || top < 0) top = 0;
        const size_t count = manager->playlist_get_item_count(f10k);
        run->c10Rows = spl_probe::fieldsRoundRows(count, kFieldsC10Rows, spl_probe::FieldsLayout::Contiguous, (size_t)top, 0);
        run->c10Tracks.remove_all();
        run->c10Shared = 0;
        if (run->c10Rows.empty()) {
            note("fields_c10", "index=%lu step=away skipped=no_rows", (unsigned long)run->index);
            fieldsPutBack(run);
            return;
        }
        pfc::bit_array_bittable mask(count);
        for (size_t row : run->c10Rows) mask.set(row, true);
        manager->playlist_get_items(f10k, run->c10Tracks, mask);
        metadb_handle_list other;
        manager->playlist_get_all_items(f50k, other);
        std::unordered_set<const metadb_handle *> inOther;
        inOther.reserve(other.get_count());
        for (t_size i = 0; i < other.get_count(); i++) inOther.insert(other[i].get_ptr());
        for (t_size i = 0; i < run->c10Tracks.get_count(); i++) run->c10Shared += inOther.count(run->c10Tracks[i].get_ptr());
        manager->set_active_playlist(f50k);
        statusWaitUntil(nowNs(), kFieldsAwayShowMs, ^{
            return panelPlaylist(run->panel) == playlistIndexOfGuidText(run->refs.f50k);
        }, ^(bool, uint64_t) {
            waitForLaunchSettled(run->index, nowNs(), "fields_away", ^{
                fieldsGuard(run, ^{
                    note("fields_c10", "index=%lu step=away shown=%s rows=%zu shared=%zu", (unsigned long)run->index,
                         fieldsShownClass(*run).c_str(), run->c10Rows.size(), run->c10Shared);
                    flush(nullptr);
                    fieldsC10Refresh(run);
                });
            });
        });
    });
}

// The playlist active at the start again, the provider off, and every track it gave a value refreshed.
void fieldsPutBack(FieldsRunPtr run) {
    fieldsGuard(run, ^{
        auto manager = playlist_manager::get();
        const size_t back = playlistIndexOfGuidText(run->back);
        if (back != SIZE_MAX && back != manager->get_active_playlist()) manager->set_active_playlist(back);
        size_t handles = 0;
        uint64_t callbacksBefore = UINT64_MAX;
        if (g_probeFields) {
            const metadb_handle_list held = g_probeFields->takeHeld();
            handles = held.get_count();
            if (handles > 0) {
                callbacksBefore = g_metadbCallbacks.load(std::memory_order_relaxed);
                metadb_io::get()->dispatch_refresh(held);
            }
        }
        fieldsWaitQuiet(nowNs(), kFieldsPutBackQuietNs, callbacksBefore, 0, ^(bool quiet) {
            fieldsGuard(run, ^{
                note("fields_put_back", "index=%lu handles=%zu active_back=%d provider_off=%d quiet=%s",
                     (unsigned long)run->index, handles,
                     sameGuidText(playlistGuidText(playlist_manager::get()->get_active_playlist()), run->back) ? 1 : 0,
                     g_probeFields ? 1 : 0, quiet ? "ok" : "timeout");
                fieldsFinish(run, "ok");
            });
        });
    });
}

void fieldsReady(FieldsRunPtr run, bool applied) {
    fieldsGuard(run, ^{
        SimPlaylistView *view = run->panel.playlistView;
        note("fields_ready", "index=%lu shown=%s up=%s count=%ld groups=%lu applied=%d spec_hash=%s",
             (unsigned long)run->index, fieldsShownClass(*run).c_str(), fieldsUp(view), (long)view.itemCount,
             (unsigned long)view.groupStarts.count, applied ? 1 : 0, groupSpecHash().c_str());
        flush(nullptr);
        fieldsRound(run);
    });
}

// The plan's rounds and storm, in order. A round or a storm it can't read is left out, with a fields_error line.
void fieldsPlanRounds(FieldsRun &run, NSDictionary *spec) {
    NSInteger gap = 0;
    if (integerField(spec, @"gap_ms", &gap) && gap > 0) run.gapMs = gap;
    id rounds = spec[@"rounds"];
    unsigned number = 0;
    for (id item in [rounds isKindOfClass:[NSArray class]] ? (NSArray *)rounds : @[]) {
        number++;
        NSDictionary *round = [item isKindOfClass:[NSDictionary class]] ? (NSDictionary *)item : nil;
        NSString *layoutName = round ? stringField(round, @"layout") : nil;
        const std::optional<spl_probe::FieldsLayout> layout = spl_probe::fieldsLayoutNamed(layoutName.UTF8String ?: "");
        NSInteger k = 0;
        const bool hasK = round && integerField(round, @"k", &k) && k > 0;
        if (!layout || (*layout != spl_probe::FieldsLayout::All && !hasK)) {
            note("fields_error", "index=%lu reason=bad_round round=%u", (unsigned long)run.index, number);
            continue;
        }
        run.rounds.push_back({hasK ? (size_t)k : 0, *layout, false, number});
    }
    id stormField = spec[@"storm"];
    if (!stormField) return;
    NSDictionary *storm = [stormField isKindOfClass:[NSDictionary class]] ? (NSDictionary *)stormField : nil;
    NSInteger stormRounds = 0, stormK = 0, stormGap = 0;
    if (!storm || !integerField(storm, @"rounds", &stormRounds) || !integerField(storm, @"k", &stormK) || stormRounds <= 0 ||
        stormK <= 0) {
        note("fields_error", "index=%lu reason=bad_storm", (unsigned long)run.index);
        return;
    }
    if (integerField(storm, @"gap_ms", &stormGap) && stormGap > 0) run.stormGapMs = stormGap;
    for (NSInteger i = 0; i < stormRounds; i++) {
        run.rounds.push_back({(size_t)stormK, spl_probe::FieldsLayout::Scattered, true, (unsigned)(i + 1)});
    }
}

void startFields(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_probeControllers();
    SimPlaylistController *panel = g_controller ?: panels.firstObject;
    auto manager = playlist_manager::get();
    auto run = std::make_shared<FieldsRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    run->panel = panel;
    std::string resolvedBy;
    id f10k = spec[@"f10k"];
    id f50k = spec[@"f50k"];
    if ([f10k isKindOfClass:[NSDictionary class]]) run->refs.f10k = playlistGuidText(resolvePlaylist(f10k, &resolvedBy));
    if ([f50k isKindOfClass:[NSDictionary class]]) run->refs.f50k = playlistGuidText(resolvePlaylist(f50k, &resolvedBy));
    run->back = playlistGuidText(manager->get_active_playlist());
    fieldsPlanRounds(*run, spec);
    unsigned planned = 0, storm = 0;
    for (const FieldsRoundSpec &round : run->rounds) (round.storm ? storm : planned)++;
    note("trial_begin", "index=%lu kind=fields provider=%d setting=header panels=%lu rounds=%u storm=%u %s",
         (unsigned long)index, g_probeFields ? 1 : 0, (unsigned long)panels.count, planned, storm,
         statusDisplayText(statusDisplayOf(panel.view.window)).c_str());
    if (!panel) {
        note("trial_error", "index=%lu reason=no_panel", (unsigned long)index);
        fieldsFinish(run, "no_panel");
        return;
    }
    if (!g_probeFields) {
        fieldsFinish(run, "no_provider");
        return;
    }
    const size_t target = playlistIndexOfGuidText(run->refs.f10k);
    if (target == SIZE_MAX) {
        note("trial_error", "index=%lu reason=no_fixture", (unsigned long)index);
        fieldsFinish(run, "no_fixture");
        return;
    }
    // The host goes back at launch to the playlist it remembers (D46), not to prepare-run --active's seed.
    if (manager->get_active_playlist() != target) manager->set_active_playlist(target);
    // The header through the overlay, as Preferences saves a preset, and the panels told.
    configOverlay().setOn(true);
    GroupPreset *preset = [GroupPreset presetWithName:@"probe fields"];
    preset.headerPattern = @(spl_probe::kFieldsHeader);
    run->appliedAtPost = g_settingsApplied.load(std::memory_order_relaxed);
    if (![GroupPreset savePresets:@[preset] activeIndex:0]) {
        note("trial_error", "index=%lu reason=preset_not_saved", (unsigned long)index);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    g_probeFields->setOn(true);
    statusWaitUntil(nowNs(), kFieldsAppliedWaitMs, ^{
        return g_settingsApplied.load(std::memory_order_relaxed) > run->appliedAtPost;
    }, ^(bool applied, uint64_t) {
        afterMs(kFirstSettledPollMs, ^{
            waitForLaunchSettled(index, nowNs(), "fields_settle", ^{
                fieldsReady(run, applied);
            });
        });
    });
}

void runFieldsTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        startFields(index, spec, next);
    });
}

// --- Trial kind "search" (U1-0): the search census and what a keystroke costs. ---
//
// docs/design/2026-11-17-unified-search.md, section 5.2's census and section 6's U1-0; "Search trial" in
// docs/OPEN_PATH_PROBE.md. On main, the census (which search services the core has, and the library's state) and Shape U's
// snapshot, timed whole (5.5): the library's items, the union of every playlist's tracks, pointer-deduplicated, and the two
// merged. Then the corpora: Shape U's custom index over that snapshot, built off main (cold, then warm); a custom index over
// each fixture's tracks, built off main, Shape U's kind at 10k and 50k for the fit; each fixture's playlist index; the
// library index; Shape P, every playlist's index searched in turn; and plan B, test_multi_ex over the snapshot in chunks.
// Every build after Shape U's cold one comes after the union has touched its tracks, so its line says cold=after_union.
// Then flag_sort against a sort by the library selection pattern on the 10k and 50k custom indexes. Then K seeded picks,
// each one field's text typed a character every 80 ms on one serial worker, each keystroke aborting the one before, twice
// per corpus: a full search each time, and narrowed to the last hits while the text only grows. The OS-cold launch types
// the full pass first and the app-cold one the narrowing pass first, so a gain that is only the second pass's warmth shows.
// Then the fixed queries, the bare-word rule, quoting through an album query, whether a custom index sees a tag edit, and
// how soon an abort lands.
//
// Read-only on the profile but for one metadb row: custom indexes only, no playlist, property or config key written. The
// tag-edit check needs a track whose title changes, so it gives a location nowhere (in the profile folder, never opened,
// in no playlist, as the shadow check's) two forced hints. The quoting check needs no row: its info goes to the filter
// directly. Only counts, times, a query's length and its pick's number reach the events file: never a field's text, a
// title, a path or a playlist name, nor any hash of a text, as a hash of a growing prefix gives the text back.
//
// Each worker block owns what it uses through a GateHeld (ShutdownGate.h), so the gate's wait covers its release, and no
// hop to main captures one. A quit mid-trial aborts the running search and the run's longer work (searchQuit).

constexpr int64_t kSearchPickGapMs = 200;   // the pause before the next pick is typed, after the last one's done
constexpr int64_t kSearchHintSettleMs = 250;  // after a hint's on_done, before a search looks for it
constexpr size_t kSearchCheckRealTracks = 100;  // real tracks beside the probe's own in the checks' custom indexes
constexpr size_t kSearchSortReps = 3;  // flag_sort's repetitions per size, alternating with the plain search's

enum class SearchKind { Index, PerPlaylist, PlanB };

struct SearchCorpus {
    std::string name;
    SearchKind kind = SearchKind::Index;
    size_t n = 0;
    search_index::ptr index;                   // Index
    std::vector<search_index::ptr> playlists;  // PerPlaylist: one per playlist
};

// One search. Made on main; the worker fills in the rest, which main reads after the worker's hop.
struct SearchTask {
    size_t corpus = 0;
    std::string text;            // never logged
    const char *pass = "full";   // full, narrow, first, syntax or abort
    const char *kind = "typed";  // typed or syntax
    long pick = -1;
    bool narrow = false;         // the narrowing pass: the last hits as the subset when searchNarrows says so
    bool firstOfPick = false;    // a pick's first keystroke: the worker forgets the last pick's hits first
    uint64_t queuedNs = 0;
    abort_callback_impl abort;
    bool started = false;        // past the pre-check: the parse began
    bool aborted = false;
    bool error = false;
    bool subset = false;
    size_t hits = 0;
    uint64_t workerNs = 0;       // when the worker took it up
    uint64_t parseNs = 0;
    uint64_t searchNs = 0;
    uint64_t endNs = 0;
    // The abort storm's, on main.
    int64_t delayMs = 0;
    uint64_t abortNs = 0;
    bool workerBack = false;
    bool abortFired = false;
};
using SearchTaskPtr = std::shared_ptr<SearchTask>;

// The bare-word check's result for one pick's word, made on the worker.
struct SearchBare {
    long pick = -1;
    size_t qlen = 0;
    std::string wordHits = "-";
    std::string fieldsHits = "-";
    int same = -1;
};

struct SearchQuote {
    const char *rule = "bare";
    bool parsed = false;
    bool tested = false;
    bool album = false;  // the album's track matched
    bool decoy = false;  // the decoy matched
    bool plain = false;  // the plain album's track matched
    bool ok = false;
};

struct SearchSort {
    std::string corpus;
    size_t n = 0;
    std::vector<double> plainMs;    // each repetition's, after one untimed warm-up search
    std::vector<double> flagsortMs;
    double implicitMs = -1;
    double patternMs = -1;
    int sameOrder = -1;
    int sameKeys = -1;
    int explicitSort = -1;
    const char *implicit = "-";
    const char *query = "all";
    std::string error;
};

// A custom index built off main over a fixture's tracks, and its time.
struct SearchBuilt {
    const char *name = "";
    size_t n = 0;
    search_index::ptr index;
    double ms = 0;
};

struct SearchRun {
    NSUInteger index = 0;
    dispatch_block_t next = nil;
    bool finished = false;  // from searchFinish on: no step goes on and no line is written but trial_end
    uint64_t startNs = 0;
    std::string cold = "-";    // the plan's: os or app
    bool narrowFirst = false;  // the typing passes' order: spl_probe::searchNarrowFirst
    BoundRefs refs;            // f10k and f50k
    dispatch_queue_t queue = nil;
    abort_callback_impl quit;  // the run's longer work's abort: set at quit (searchQuit)
    search_index_manager::ptr sim;
    search_filter_manager_v2::ptr sfm;
    search_index::ptr libraryIndex;
    double libraryIndexMs = 0;
    size_t libraryCount = 0;
    metadb_handle_list unionList;  // Shape U's snapshot
    std::vector<std::pair<const char *, metadb_handle_list>> fixtureItems;  // u10k's and u50k's tracks, until built
    std::vector<SearchBuilt> fixtureBuilt;
    std::vector<SearchCorpus> corpora;
    std::vector<std::vector<std::string>> prefixes;  // per pick, never logged
    std::vector<std::string> words;                  // per pick, never logged
    // The typing, on main.
    size_t corpusAt = 0;
    size_t passAt = 0;
    size_t pickAt = 0;
    size_t prefixAt = 0;
    SearchTaskPtr current;
    unsigned keys = 0;
    unsigned keysAborted = 0;
    unsigned keysErrors = 0;
    // The worker's own: the narrowing pass's last completed keystroke.
    std::string lastText;
    fb2k::arrayRef lastArr;
    metadb_handle_list lastList;
    bool lastValid = false;
    // What a worker block found, read on main after its hop.
    bool workFailed = false;
    double workMs = 0;
    search_index::ptr built;
    std::vector<SearchSort> sorts;
    std::vector<SearchBare> bare;
    std::vector<SearchQuote> quotes;
    // The tag-edit check's.
    metadb_handle_ptr tagTrack;
    search_index::ptr tagIndex;
    int tagBefore = -1;
    int tagSeen = -1;
    int tagStale = -1;
    int tagFresh = -1;
    int tagLive = -1;
    // The abort storm's, on main.
    std::vector<size_t> abortCorpora;
    size_t abortCorpusAt = 0;
    size_t abortSample = 0;
    size_t syntaxCorpusAt = 0;
    size_t syntaxAt = 0;
};
using SearchRunPtr = std::shared_ptr<SearchRun>;

// Main's: the running trial, for a quit.
std::weak_ptr<SearchRun> g_searchRun;

void searchFinish(const SearchRunPtr &run, const char *status);

// At on_quit: the running search and the run's longer work abort, so the worker leaves the gate soon.
void searchQuit() {
    if (SearchRunPtr run = g_searchRun.lock()) {
        run->quit.abort();
        if (run->current) run->current->abort.abort();
    }
}

// As fieldsGuard: libdispatch isn't exception-transparent.
void searchGuard(const SearchRunPtr &run, void (^body)(void)) {
    if (run->finished) return;
    try {
        body();
    } catch (const std::exception &e) {
        note("trial_error", "index=%lu reason=%s", (unsigned long)run->index, e.what());
        searchFinish(run, "error");
    }
}

double searchMs(uint64_t ns) {
    return (double)ns / 1e6;
}

double searchUs(uint64_t ns) {
    return (double)ns / 1e3;
}

// What a worker block owns, all of it let go inside the block's place in the gate: the run, the work (whose captures may
// hold host objects) and the hop's block, which holds the run too.
struct SearchJob {
    SearchRunPtr run;
    void (^work)(SearchRun &) = nil;
    dispatch_block_t then = nil;
};

// Work on the trial's queue, inside a place in the shutdown gate, then the next step on main. A throw on the worker, or a
// place refused, marks the run's workFailed; the next step decides what that means. With no work, a drain: the next step
// once everything queued before it has run, workFailed left as it is.
void searchWork(const SearchRunPtr &run, void (^work)(SearchRun &), dispatch_block_t then) {
    auto ticket = std::make_shared<simplaylist::GateHeld<SearchJob>>(simplaylist::hostShutdownGate(), SearchJob{run, work, then});
    dispatch_async(run->queue, ^{
        SearchJob &job = ticket->value();
        if (job.work) {
            job.run->workFailed = !*ticket;
            if (*ticket) {
                try {
                    job.work(*job.run);
                } catch (const std::exception &) {
                    job.run->workFailed = true;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), job.then);
    });
}

void searchDrain(const SearchRunPtr &run, dispatch_block_t then) {
    searchWork(run, nil, then);
}

bool searchSameOrder(const pfc::list_base_const_t<metadb_handle_ptr> &a, const pfc::list_base_const_t<metadb_handle_ptr> &b) {
    const size_t count = a.get_count();
    if (count != b.get_count()) return false;
    for (size_t i = 0; i < count; i++) {
        if (a.get_item(i) != b.get_item(i)) return false;
    }
    return true;
}

bool searchSameSet(metadb_handle_list a, metadb_handle_list b) {
    metadb_handle_list_helper::sort_by_pointer(a);
    metadb_handle_list_helper::sort_by_pointer(b);
    return searchSameOrder(a, b);
}

// Whether two lists read the same, track by track, by a pattern: equal orders but for ties.
bool searchSameKeys(const pfc::list_base_const_t<metadb_handle_ptr> &a, const pfc::list_base_const_t<metadb_handle_ptr> &b,
                    const titleformat_object::ptr &script) {
    const size_t count = a.get_count();
    if (count != b.get_count()) return false;
    pfc::string8 left;
    pfc::string8 right;
    for (size_t i = 0; i < count; i++) {
        a.get_item(i)->format_title(nullptr, left, script, nullptr);
        b.get_item(i)->format_title(nullptr, right, script, nullptr);
        if (strcmp(left.c_str(), right.c_str()) != 0) return false;
    }
    return true;
}

// Plan B: test_multi_ex over the source kSearchPlanBChunk tracks at a time, the abort looked at between chunks.
void searchPlanB(const search_filter_v2::ptr &filter, const metadb_handle_list &source, metadb_handle_list &out,
                 abort_callback &abort) {
    const size_t count = source.get_count();
    pfc::array_t<bool> mask;
    mask.set_size(spl_probe::kSearchPlanBChunk);
    for (size_t start = 0; start < count; start += spl_probe::kSearchPlanBChunk) {
        abort.check();
        const size_t length = std::min(spl_probe::kSearchPlanBChunk, count - start);
        const pfc::list_partial_ref_t<metadb_handle_ptr> chunk(source, start, length);
        filter->test_multi_ex(chunk, mask.get_ptr(), abort);
        for (size_t i = 0; i < length; i++) {
            if (mask[i]) out.add_item(source[start + i]);
        }
    }
}

search_filter_v2::ptr searchFilter(SearchRun &run, const char *query) {
    return run.sfm->create_ex(query, nullptr,
                              search_filter_manager_v2::KFlagSuppressNotify | search_filter_manager_v2::KFlagAllowSort);
}

// One search on the worker: create_ex, then the corpus's own search, each timed. Throws nothing: the task says what
// happened. A task aborted, or its place in the gate refused, before the worker took it up never starts. In the narrowing
// pass it searches only the last completed keystroke's hits when searchNarrows says so, and keeps its own as the next one's.
void searchOnWorker(SearchRun &run, SearchTask &task, bool entered) {
    task.workerNs = nowNs();
    if (entered && task.firstOfPick) {
        run.lastValid = false;
        run.lastText.clear();
        run.lastArr.release();
        run.lastList.remove_all();
    }
    if (!entered || task.abort.is_aborting() || task.corpus >= run.corpora.size()) {
        task.aborted = true;
        task.endNs = nowNs();
        return;
    }
    task.started = true;
    const SearchCorpus &corpus = run.corpora[task.corpus];
    const uint64_t parseStart = nowNs();
    search_filter_v2::ptr filter;
    try {
        filter = searchFilter(run, task.text.c_str());
    } catch (const std::exception &) {
        task.error = true;
    }
    const uint64_t searchStart = nowNs();
    task.parseNs = searchStart - parseStart;
    if (task.error || filter.is_empty()) {
        task.error = true;
        task.endNs = searchStart;
        return;
    }
    try {
        const bool useSubset = task.narrow && run.lastValid && spl_probe::searchNarrows(run.lastText, task.text);
        task.subset = useSubset;
        switch (corpus.kind) {
            case SearchKind::Index: {
                fb2k::arrayRef found = useSubset
                                           ? corpus.index->search(filter, &run.lastArr->as_list_of<metadb_handle>(), 0, task.abort)
                                           : corpus.index->search(filter, nullptr, 0, task.abort);
                task.searchNs = nowNs() - searchStart;
                task.hits = found.is_valid() ? found->count() : 0;
                if (task.narrow && found.is_valid()) {
                    run.lastArr = found;
                    run.lastText = task.text;
                    run.lastValid = true;
                }
                break;
            }
            case SearchKind::PerPlaylist: {
                metadb_handle_list merged;
                for (const search_index::ptr &list : corpus.playlists) {
                    fb2k::arrayRef found = list->search(filter, nullptr, 0, task.abort);
                    if (found.is_valid()) merged.add_items(found->as_list_of<metadb_handle>());
                }
                metadb_handle_list_helper::sort_by_pointer_remove_duplicates(merged);
                task.searchNs = nowNs() - searchStart;
                task.hits = merged.get_count();
                break;
            }
            case SearchKind::PlanB: {
                metadb_handle_list found;
                searchPlanB(filter, useSubset ? run.lastList : run.unionList, found, task.abort);
                task.searchNs = nowNs() - searchStart;
                task.hits = found.get_count();
                if (task.narrow) {
                    run.lastList = found;
                    run.lastText = task.text;
                    run.lastValid = true;
                }
                break;
            }
        }
    } catch (const exception_aborted &) {
        task.aborted = true;
    } catch (const std::exception &) {
        task.error = true;
    }
    if (task.searchNs == 0) task.searchNs = nowNs() - searchStart;
    task.endNs = nowNs();
}

SearchTaskPtr searchTask(size_t corpus, const std::string &text, const char *pass, const char *kind, long pick) {
    auto task = std::make_shared<SearchTask>();
    task->corpus = corpus;
    task->text = text;
    task->pass = pass;
    task->kind = kind;
    task->pick = pick;
    task->queuedNs = nowNs();
    return task;
}

// What a search's worker block owns, let go inside its place in the gate, as SearchJob.
struct SearchTaskJob {
    SearchRunPtr run;
    SearchTaskPtr task;
    void (^done)(SearchTaskPtr) = nil;
};

// The task on the worker, then done with it on main. It becomes the run's current search, the one a quit aborts.
void searchRunTask(const SearchRunPtr &run, const SearchTaskPtr &task, void (^done)(SearchTaskPtr)) {
    run->current = task;
    auto ticket = std::make_shared<simplaylist::GateHeld<SearchTaskJob>>(simplaylist::hostShutdownGate(),
                                                                           SearchTaskJob{run, task, done});
    dispatch_async(run->queue, ^{
        SearchTaskJob &job = ticket->value();
        searchOnWorker(*job.run, *job.task, bool(*ticket));
        // The hop's own references, never the ticket.
        SearchRunPtr held = job.run;
        SearchTaskPtr heldTask = job.task;
        void (^heldDone)(SearchTaskPtr) = job.done;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!held->finished) heldDone(heldTask);
        });
    });
}

const SearchCorpus &searchCorpusOf(const SearchRun &run, const SearchTask &task) {
    return run.corpora[task.corpus];
}

std::string searchHits(const SearchTask &task) {
    return task.aborted || task.error ? std::string("-") : std::to_string(task.hits);
}

// One keystroke's line: its pick and its length, never its text.
void searchKeyLine(const SearchRunPtr &run, const SearchTaskPtr &task) {
    const SearchCorpus &corpus = searchCorpusOf(*run, *task);
    if (strcmp(task->kind, "typed") == 0) {
        run->keys++;
        if (task->aborted) run->keysAborted++;
        if (task->error) run->keysErrors++;
    }
    note("search_key",
         "index=%lu corpus=%s n=%zu pass=%s kind=%s pick=%ld qlen=%zu hits=%s parse_us=%.0f search_us=%.0f "
         "total_us=%.0f sorted=0 subset=%d aborted=%d err=%d started=%d",
         (unsigned long)run->index, corpus.name.c_str(), corpus.n, task->pass, task->kind, task->pick,
         spl_probe::searchTextLength(task->text), searchHits(*task).c_str(), searchUs(task->parseNs),
         searchUs(task->searchNs), searchUs(task->endNs - task->queuedNs), task->subset ? 1 : 0, task->aborted ? 1 : 0,
         task->error ? 1 : 0, task->started ? 1 : 0);
}

void searchBuildLine(const SearchRun &run, const char *corpus, size_t n, double buildMs, const char *cold, const char *where,
                     const std::string &extra = "") {
    note("search_build", "index=%lu corpus=%s n=%zu build_ms=%.2f cold=%s where=%s%s", (unsigned long)run.index, corpus, n,
         buildMs, cold, where, extra.c_str());
}

// 1. On main: which services resolve, the library's state and the library index's first call. Then Shape U's snapshot,
// timed whole as 5.5 budgets it: the library's items once it has loaded, every playlist's tracks, pointer-deduplicated, and
// the two merged. The probe pins Browsing off, so there's no role playlist to leave out. tryGet only: get() crashes for an
// extension that fails.
void searchCensus(SearchRun &run) {
    const bool sim = search_index_manager::tryGet(run.sim);
    const bool sfm2 = search_filter_manager_v2::tryGet(run.sfm);
    search_filter_manager_v3::ptr sfm3;
    const bool hasSfm3 = search_filter_manager_v3::tryGet(sfm3);
    library_manager_v4::ptr library;
    const bool lm4 = library_manager_v4::tryGet(library);
    std::string libEnabled = "-";
    std::string libInit = "-";
    std::string libCount = "-";
    bool libraryReady = false;
    if (lm4) {
        libEnabled = library->is_library_enabled() ? "1" : "0";
        libraryReady = library->is_initialized();
        libInit = libraryReady ? "1" : "0";
    }
    autoplaylist_manager_v2::ptr autoplaylists;
    const bool apm2 = autoplaylist_manager_v2::tryGet(autoplaylists);
    metadb_v2::ptr metadb2;
    const bool mdb2 = metadb_v2::tryGet(metadb2);
    std::string libidx = "-";
    std::string libidxMs = "-";
    if (sim) {
        const uint64_t start = nowNs();
        run.libraryIndex = run.sim->get_library_index();
        run.libraryIndexMs = searchMs(nowNs() - start);
        libidx = run.libraryIndex.is_valid() ? "1" : "0";
        libidxMs = formatted("%.2f", run.libraryIndexMs);
    }
    auto manager = playlist_manager::get();
    const size_t playlists = manager->get_playlist_count();
    metadb_handle_list libraryItems;
    const uint64_t snapStart = nowNs();
    if (libraryReady) library->get_all_items(libraryItems);
    const uint64_t unionStart = nowNs();
    metadb_handle_list items;
    for (size_t p = 0; p < playlists; p++) {
        manager->playlist_get_all_items(p, items);
        run.unionList.add_items(items);
    }
    metadb_handle_list_helper::sort_by_pointer_remove_duplicates(run.unionList);
    const uint64_t mergeStart = nowNs();
    const size_t playlistUnion = run.unionList.get_count();
    if (libraryItems.get_count() > 0) {
        run.unionList.add_items(libraryItems);
        metadb_handle_list_helper::sort_by_pointer_remove_duplicates(run.unionList);
    }
    const uint64_t snapEnd = nowNs();
    // A library still loading has no place in the snapshot: its count only, untimed.
    if (lm4 && !libraryReady) library->get_all_items(libraryItems);
    if (lm4) {
        run.libraryCount = libraryItems.get_count();
        libCount = std::to_string(run.libraryCount);
    }
    note("search_census",
         "index=%lu sim=%d sfm2=%d sfm3=%d lm4=%d lib_enabled=%s lib_init=%s lib_count=%s apm2=%d mdb2=%d libidx=%s "
         "libidx_ms=%s pl_union=%zu pl_union_ms=%.2f lib_items_ms=%.2f merge_ms=%.2f snap=%zu snap_ms=%.2f lib_added=%zu "
         "playlists=%zu",
         (unsigned long)run.index, sim ? 1 : 0, sfm2 ? 1 : 0, hasSfm3 ? 1 : 0, lm4 ? 1 : 0, libEnabled.c_str(),
         libInit.c_str(), libCount.c_str(), apm2 ? 1 : 0, mdb2 ? 1 : 0, libidx.c_str(), libidxMs.c_str(), playlistUnion,
         searchMs(mergeStart - unionStart), searchMs(unionStart - snapStart), searchMs(snapEnd - mergeStart),
         run.unionList.get_count(), searchMs(snapEnd - snapStart), run.unionList.get_count() - playlistUnion, playlists);
}

// 2. The picks: kSearchPicks tracks of the 10k fixture (the union's with none) by the fixed seed, each one's field text as
// formatTitle_v2_ gives it, and what typing it gives. A text with nothing to type, or whose first word is a query keyword,
// is passed over. Kept in memory only.
void searchPickTexts(SearchRun &run, size_t &keywordSkips) {
    metadb_handle_list source;
    const size_t f10k = playlistIndexOfGuidText(run.refs.f10k);
    if (f10k != SIZE_MAX) {
        playlist_manager::get()->playlist_get_all_items(f10k, source);
    } else {
        source = run.unionList;
    }
    titleformat_object::ptr scripts[spl_probe::kSearchFieldCount];
    for (size_t i = 0; i < spl_probe::kSearchFieldCount; i++) {
        scripts[i] = simplaylist::TitleFormatHelper::compileWithFallback(spl_probe::kSearchFields[i], nullptr);
    }
    const std::vector<size_t> candidates =
        spl_probe::searchPicks(source.get_count(), spl_probe::kSearchPicks * 4, spl_probe::kSearchSeed);
    pfc::string8 text;
    for (size_t candidate : candidates) {
        if (run.prefixes.size() >= spl_probe::kSearchPicks) break;
        const titleformat_object::ptr &script = scripts[run.prefixes.size() % spl_probe::kSearchFieldCount];
        if (script.is_empty()) continue;
        metadb_handle_ptr track = source[candidate];
        track->formatTitle_v2_(track->query_v2_(), nullptr, text, script, nullptr);
        if (!spl_probe::searchPickUsable(text.c_str())) {
            if (!spl_probe::searchPrefixes(text.c_str(), 1).empty()) keywordSkips++;
            continue;
        }
        run.prefixes.push_back(spl_probe::searchPrefixes(text.c_str(), spl_probe::kSearchMaxPrefix));
        run.words.push_back(spl_probe::searchFirstWord(text.c_str(), spl_probe::kSearchMaxPrefix));
    }
}

std::string searchFirstText(const SearchRun &run) {
    return run.prefixes.empty() ? std::string("a") : run.prefixes[0][0];
}

size_t searchCorpusNamed(const SearchRun &run, const char *name) {
    for (size_t i = 0; i < run.corpora.size(); i++) {
        if (run.corpora[i].name == name) return i;
    }
    return SIZE_MAX;
}

void searchFixtureIndexes(SearchRunPtr run);
void searchMainCorpora(SearchRunPtr run);
void searchSorts(SearchRunPtr run);
void searchType(SearchRunPtr run);
void searchSyntax(SearchRunPtr run);
void searchBare(SearchRunPtr run);
void searchQuote(SearchRunPtr run);
void searchTagEdit(SearchRunPtr run);
void searchAborts(SearchRunPtr run);

// 3. Shape U off main: its build from the snapshot, cold (os or app, the plan's), the launch's first search on it, and a
// second build, warm. The active fixture is warm before the cold build all the same: the panel showed it at the launch.
void searchUnion(SearchRunPtr run) {
    if (run->sim.is_empty()) {
        note("search_build", "index=%lu corpus=union skipped=no_sim", (unsigned long)run->index);
        searchMainCorpora(run);
        return;
    }
    searchWork(run, ^(SearchRun &r) {
        const uint64_t start = nowNs();
        r.built = r.sim->create_index(r.unionList, nullptr);
        r.workMs = searchMs(nowNs() - start);
    }, ^{
        searchGuard(run, ^{
            const bool ok = !run->workFailed && run->built.is_valid();
            searchBuildLine(*run, "union", run->unionList.get_count(), ok ? run->workMs : 0, run->cold.c_str(), "worker",
                            formatted(" ok=%d", ok ? 1 : 0));
            if (!ok) {
                run->built.release();
                searchFixtureIndexes(run);
                return;
            }
            SearchCorpus corpus;
            corpus.name = "union";
            corpus.n = run->unionList.get_count();
            corpus.index = run->built;
            run->built.release();
            run->corpora.push_back(std::move(corpus));
            SearchTaskPtr first = searchTask(run->corpora.size() - 1, searchFirstText(*run), "first", "typed", 0);
            searchRunTask(run, first, ^(SearchTaskPtr done) {
                searchGuard(run, ^{
                    note("search_first", "index=%lu corpus=union app_cold=1 os_cold=%d ms=%.2f parse_us=%.0f search_us=%.0f "
                         "hits=%s qlen=%zu aborted=%d err=%d",
                         (unsigned long)run->index, run->cold == "os" ? 1 : 0, searchMs(done->parseNs + done->searchNs),
                         searchUs(done->parseNs), searchUs(done->searchNs), searchHits(*done).c_str(),
                         spl_probe::searchTextLength(done->text), done->aborted ? 1 : 0, done->error ? 1 : 0);
                    searchWork(run, ^(SearchRun &r) {
                        const uint64_t start = nowNs();
                        search_index::ptr again = r.sim->create_index(r.unionList, nullptr);
                        r.workMs = searchMs(nowNs() - start);
                    }, ^{
                        searchGuard(run, ^{
                            searchBuildLine(*run, "union", run->unionList.get_count(), run->workMs, "warm", "worker",
                                            formatted(" ok=%d", run->workFailed ? 0 : 1));
                            searchFixtureIndexes(run);
                        });
                    });
                });
            });
        });
    });
}

// 4. Shape U's kind at 10k and 50k, for the fit: a custom index over each fixture's tracks, built off main, the tracks
// taken on main.
void searchFixtureIndexes(SearchRunPtr run) {
    searchGuard(run, ^{
        if (run->sim.is_empty()) {
            searchMainCorpora(run);
            return;
        }
        auto manager = playlist_manager::get();
        const std::pair<const char *, std::string> fixtures[] = {{"u10k", run->refs.f10k}, {"u50k", run->refs.f50k}};
        for (const auto &fixture : fixtures) {
            const size_t playlist = playlistIndexOfGuidText(fixture.second);
            if (playlist == SIZE_MAX) {
                note("search_build", "index=%lu corpus=%s skipped=no_fixture", (unsigned long)run->index, fixture.first);
                continue;
            }
            metadb_handle_list items;
            manager->playlist_get_all_items(playlist, items);
            run->fixtureItems.emplace_back(fixture.first, std::move(items));
        }
        searchWork(run, ^(SearchRun &r) {
            for (const auto &fixture : r.fixtureItems) {
                SearchBuilt built;
                built.name = fixture.first;
                built.n = fixture.second.get_count();
                const uint64_t start = nowNs();
                built.index = r.sim->create_index(fixture.second, nullptr);
                built.ms = searchMs(nowNs() - start);
                r.fixtureBuilt.push_back(std::move(built));
            }
        }, ^{
            searchGuard(run, ^{
                for (SearchBuilt &built : run->fixtureBuilt) {
                    const bool ok = built.index.is_valid();
                    searchBuildLine(*run, built.name, built.n, built.ms, "after_union", "worker", formatted(" ok=%d", ok ? 1 : 0));
                    if (!ok) continue;
                    SearchCorpus corpus;
                    corpus.name = built.name;
                    corpus.n = built.n;
                    corpus.index = built.index;
                    run->corpora.push_back(std::move(corpus));
                }
                if (run->workFailed) note("search_build", "index=%lu corpus=fixtures status=threw", (unsigned long)run->index);
                run->fixtureBuilt.clear();
                run->fixtureItems.clear();
                searchMainCorpora(run);
            });
        });
    });
}

// 5. The indexes made on main: each fixture's playlist index, the library index the census took, Shape P's, one per
// playlist, and plan B's list, which needs none. All after the union has touched their tracks.
void searchMainCorpora(SearchRunPtr run) {
    searchGuard(run, ^{
        auto manager = playlist_manager::get();
        const char *coldText = "after_union";
        if (run->sim.is_valid()) {
            const std::pair<const char *, std::string> fixtures[] = {{"f10k", run->refs.f10k}, {"f50k", run->refs.f50k}};
            for (const auto &fixture : fixtures) {
                const size_t playlist = playlistIndexOfGuidText(fixture.second);
                if (playlist == SIZE_MAX) {
                    note("search_build", "index=%lu corpus=%s skipped=no_fixture", (unsigned long)run->index, fixture.first);
                    continue;
                }
                SearchCorpus corpus;
                corpus.name = fixture.first;
                corpus.n = manager->playlist_get_item_count(playlist);
                const uint64_t start = nowNs();
                corpus.index = run->sim->create_playlist_index(pfc::GUID_from_text(fixture.second.c_str()));
                const double ms = searchMs(nowNs() - start);
                searchBuildLine(*run, corpus.name.c_str(), corpus.n, ms, coldText, "main");
                if (corpus.index.is_valid()) run->corpora.push_back(std::move(corpus));
            }
            if (run->libraryIndex.is_valid()) {
                SearchCorpus corpus;
                corpus.name = "library";
                corpus.n = run->libraryCount;
                corpus.index = run->libraryIndex;
                searchBuildLine(*run, "library", corpus.n, run->libraryIndexMs, coldText, "main");
                run->corpora.push_back(std::move(corpus));
            }
            playlist_manager_v5::ptr manager5;
            if (playlist_manager_v5::tryGet(manager5)) {
                SearchCorpus corpus;
                corpus.name = "perpl";
                corpus.kind = SearchKind::PerPlaylist;
                const size_t playlists = manager5->get_playlist_count();
                const uint64_t start = nowNs();
                for (size_t p = 0; p < playlists; p++) {
                    search_index::ptr list = run->sim->create_playlist_index(manager5->playlist_get_guid(p));
                    if (list.is_valid()) corpus.playlists.push_back(list);
                    corpus.n += manager5->playlist_get_item_count(p);
                }
                const double ms = searchMs(nowNs() - start);
                searchBuildLine(*run, "perpl", corpus.n, ms, coldText, "main",
                                formatted(" playlists=%zu indexes=%zu", playlists, corpus.playlists.size()));
                run->corpora.push_back(std::move(corpus));
            }
        }
        SearchCorpus planB;
        planB.name = "planb";
        planB.kind = SearchKind::PlanB;
        planB.n = run->unionList.get_count();
        searchBuildLine(*run, "planb", planB.n, 0, coldText, "-");
        run->corpora.push_back(std::move(planB));
        searchSorts(run);
    });
}

std::string searchMsList(const std::vector<double> &values) {
    std::string out;
    for (double value : values) out += formatted(out.empty() ? "%.2f" : ",%.2f", value);
    return out.empty() ? std::string("-") : out;
}

// 6. flag_sort at 10k and 50k hits, on the custom indexes the provider would sort on (every track): ALL SORT BY the
// library selection pattern with flag_sort, against ALL unsorted, after one untimed warm-up search, kSearchSortReps times
// each, alternating which goes first; then once each, ALL sorted by sort_by_format_v2 by the same pattern, and flag_sort on
// ALL alone, against the unsorted order, the pattern's and the path's.
void searchSortOne(SearchRunPtr run, size_t at) {
    if (at >= 2) {
        searchGuard(run, ^{
            for (const SearchSort &sort : run->sorts) {
                note("search_sort",
                     "index=%lu corpus=%s n=%zu plain_ms=%.2f flagsort_ms=%.2f reps=%zu plain_runs=%s flagsort_runs=%s "
                     "implicit_ms=%.2f pattern_ms=%.2f same_order=%d same_keys=%d explicit=%d implicit=%s query=%s cold=%s "
                     "err=%s",
                     (unsigned long)run->index, sort.corpus.c_str(), sort.n,
                     sort.plainMs.empty() ? -1.0 : spl_probe::searchMedian(sort.plainMs),
                     sort.flagsortMs.empty() ? -1.0 : spl_probe::searchMedian(sort.flagsortMs), sort.plainMs.size(),
                     searchMsList(sort.plainMs).c_str(), searchMsList(sort.flagsortMs).c_str(), sort.implicitMs,
                     sort.patternMs, sort.sameOrder, sort.sameKeys, sort.explicitSort, sort.implicit, sort.query,
                     run->cold.c_str(), sort.error.empty() ? "-" : sort.error.c_str());
            }
            searchType(run);
        });
        return;
    }
    const char *name = at == 0 ? "u10k" : "u50k";
    const size_t corpus = searchCorpusNamed(*run, name);
    if (corpus == SIZE_MAX) {
        searchSortOne(run, at + 1);
        return;
    }
    const std::string pattern = simplaylist_config::getConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                                                    simplaylist_config::kDefaultLibrarySelectionSortPattern);
    titleformat_object::ptr script = simplaylist::TitleFormatHelper::compile(pattern.c_str());
    searchWork(run, ^(SearchRun &r) {
        SearchSort sort;
        sort.corpus = name;
        const search_index::ptr &index = r.corpora[corpus].index;
        abort_callback &abort = r.quit;
        search_filter_v2::ptr all;
        search_filter_v2::ptr sorted;
        try {
            all = searchFilter(r, "ALL");
        } catch (const std::exception &) {
            sort.query = "tf";
        }
        // A core with no ALL: every track has a path.
        if (all.is_empty()) all = searchFilter(r, "\"$len(%path%)\" GREATER 0");
        const std::string sortedQuery = std::string(strcmp(sort.query, "all") == 0 ? "ALL" : "\"$len(%path%)\" GREATER 0") +
                                        " SORT BY " + pattern;
        sorted = searchFilter(r, sortedQuery.c_str());
        search_filter_v3::ptr sorted3;
        if (sorted->service_query_t(sorted3)) sort.explicitSort = sorted3->is_sort_explicit() ? 1 : 0;
        // The warm-up: whatever a first search on a fresh index pays, neither timing does.
        fb2k::arrayRef plain = index->search(all, nullptr, 0, abort);
        fb2k::arrayRef flagged;
        for (size_t rep = 0; rep < kSearchSortReps; rep++) {
            for (size_t turn = 0; turn < 2; turn++) {
                const bool flagTurn = (turn == 0) == (rep % 2 == 1);
                const uint64_t start = nowNs();
                if (flagTurn) {
                    flagged = index->search(sorted, nullptr, search_index::flag_sort, abort);
                    sort.flagsortMs.push_back(searchMs(nowNs() - start));
                } else {
                    plain = index->search(all, nullptr, 0, abort);
                    sort.plainMs.push_back(searchMs(nowNs() - start));
                }
            }
        }
        sort.n = plain->count();
        metadb_handle_list byPattern;
        byPattern.add_items(plain->as_list_of<metadb_handle>());
        uint64_t start = nowNs();
        metadb_handle_list_helper::sort_by_format_v2(byPattern, script, nullptr, 1, abort);
        sort.patternMs = searchMs(nowNs() - start);
        const auto &flaggedList = flagged->as_list_of<metadb_handle>();
        sort.sameOrder = searchSameOrder(flaggedList, byPattern) ? 1 : 0;
        sort.sameKeys = sort.sameOrder == 1 ? 1 : (searchSameKeys(flaggedList, byPattern, script) ? 1 : 0);
        start = nowNs();
        fb2k::arrayRef implicitSorted = index->search(all, nullptr, search_index::flag_sort, abort);
        sort.implicitMs = searchMs(nowNs() - start);
        const auto &implicitList = implicitSorted->as_list_of<metadb_handle>();
        metadb_handle_list byPath;
        byPath.add_items(plain->as_list_of<metadb_handle>());
        metadb_handle_list_helper::sort_by_path(byPath);
        if (searchSameOrder(implicitList, plain->as_list_of<metadb_handle>())) {
            sort.implicit = "input";
        } else if (searchSameKeys(implicitList, byPattern, script)) {
            sort.implicit = "pattern";
        } else if (searchSameOrder(implicitList, byPath)) {
            sort.implicit = "path";
        } else {
            sort.implicit = "other";
        }
        r.sorts.push_back(sort);
    }, ^{
        searchGuard(run, ^{
            if (run->workFailed) {
                SearchSort failed;
                failed.corpus = name;
                failed.error = "threw";
                run->sorts.push_back(failed);
            }
            searchSortOne(run, at + 1);
        });
    });
}

void searchSorts(SearchRunPtr run) {
    searchSortOne(run, 0);
}

// Whether pass p of a corpus with the given number of passes is the narrowing one, in the run's order.
bool searchPassNarrows(const SearchRun &run, size_t passes, size_t pass) {
    return passes == 2 && (pass == 0) == run.narrowFirst;
}

// 7. The typing: for each corpus, the full pass and the narrowing one, in the run's order (Shape P has only the full one),
// each pick typed a character every kSearchKeyMs, each keystroke aborting the one before, and after a pick's last
// keystroke is done, a pause.
void searchType(SearchRunPtr run) {
    searchGuard(run, ^{
        size_t passes = 0;
        while (true) {
            if (run->corpusAt >= run->corpora.size()) {
                searchSyntax(run);
                return;
            }
            passes = run->corpora[run->corpusAt].kind == SearchKind::PerPlaylist ? 1 : 2;
            if (run->passAt >= passes) {
                run->corpusAt++;
                run->passAt = 0;
                run->pickAt = 0;
                run->prefixAt = 0;
                continue;
            }
            if (run->pickAt >= run->prefixes.size()) {
                run->passAt++;
                run->pickAt = 0;
                run->prefixAt = 0;
                continue;
            }
            break;
        }
        const std::vector<std::string> &typed = run->prefixes[run->pickAt];
        if (run->prefixAt >= typed.size()) {
            searchDrain(run, ^{
                run->current.reset();
                run->pickAt++;
                run->prefixAt = 0;
                afterMs(kSearchPickGapMs, ^{
                    searchType(run);
                });
            });
            return;
        }
        const bool narrow = searchPassNarrows(*run, passes, run->passAt);
        SearchTaskPtr task = searchTask(run->corpusAt, typed[run->prefixAt], narrow ? "narrow" : "full", "typed",
                                        (long)run->pickAt);
        task->narrow = narrow;
        task->firstOfPick = run->prefixAt == 0;
        if (run->current) run->current->abort.abort();
        searchRunTask(run, task, ^(SearchTaskPtr done) {
            searchKeyLine(run, done);
        });
        run->prefixAt++;
        afterMs(spl_probe::kSearchKeyMs, ^{
            searchType(run);
        });
    });
}

// 8. The fixed queries, with no user text, on every corpus, one at a time.
void searchSyntax(SearchRunPtr run) {
    searchGuard(run, ^{
        if (run->syntaxCorpusAt >= run->corpora.size()) {
            searchBare(run);
            return;
        }
        if (run->syntaxAt >= spl_probe::kSearchSyntaxCount) {
            run->syntaxCorpusAt++;
            run->syntaxAt = 0;
            searchSyntax(run);
            return;
        }
        SearchTaskPtr task = searchTask(run->syntaxCorpusAt, spl_probe::kSearchSyntaxQueries[run->syntaxAt], "full",
                                        "syntax", -1);
        run->syntaxAt++;
        searchRunTask(run, task, ^(SearchTaskPtr done) {
            searchKeyLine(run, done);
            searchSyntax(run);
        });
    });
}

// 9. The bare-word rule (open question 2), on Shape U, or plan B with no index: each pick's first word alone, against
// "%artist% %album% %title%" HAS it, by the tracks each finds. Single words only: what a bare text of two words does is
// not tested here.
void searchBare(SearchRunPtr run) {
    size_t corpus = searchCorpusNamed(*run, "union");
    if (corpus == SIZE_MAX) corpus = searchCorpusNamed(*run, "planb");
    const size_t at = corpus;
    searchWork(run, ^(SearchRun &r) {
        abort_callback &abort = r.quit;
        const SearchCorpus &source = r.corpora[at];
        const auto find = [&](const std::string &query, std::string &count, metadb_handle_list &out) {
            search_filter_v2::ptr filter;
            try {
                filter = searchFilter(r, query.c_str());
            } catch (const std::exception &) {
                return false;
            }
            if (source.kind == SearchKind::Index) {
                fb2k::arrayRef found = source.index->search(filter, nullptr, 0, abort);
                out.add_items(found->as_list_of<metadb_handle>());
            } else {
                searchPlanB(filter, r.unionList, out, abort);
            }
            count = std::to_string(out.get_count());
            return true;
        };
        for (size_t pick = 0; pick < r.words.size(); pick++) {
            const std::string &word = r.words[pick];
            if (word.empty()) continue;
            SearchBare bare;
            bare.pick = (long)pick;
            bare.qlen = spl_probe::searchTextLength(word);
            metadb_handle_list byWord;
            metadb_handle_list byFields;
            const bool wordOk = find(word, bare.wordHits, byWord);
            const bool fieldsOk = find(spl_probe::searchFieldsQuery(word), bare.fieldsHits, byFields);
            if (wordOk && fieldsOk) bare.same = searchSameSet(byWord, byFields) ? 1 : 0;
            r.bare.push_back(bare);
        }
    }, ^{
        searchGuard(run, ^{
            const char *name = at < run->corpora.size() ? run->corpora[at].name.c_str() : "-";
            for (const SearchBare &bare : run->bare) {
                note("search_bare", "index=%lu corpus=%s pick=%ld qlen=%zu word_hits=%s fields_hits=%s same=%s",
                     (unsigned long)run->index, name, bare.pick, bare.qlen, bare.wordHits.c_str(), bare.fieldsHits.c_str(),
                     bare.same < 0 ? "-" : (bare.same ? "1" : "0"));
            }
            if (run->workFailed) note("search_bare", "index=%lu corpus=%s status=threw", (unsigned long)run->index, name);
            searchQuote(run);
        });
    });
}

// A location nowhere, as the shadow check's: in the profile folder, never opened, in no playlist.
metadb_handle_ptr searchProbeTrack(const char *tag) {
    const std::string path = "file://" + g_profilePath + "/simplaylist-search-probe-" + tag + ".flac";
    return metadb::get()->handle_create(path.c_str(), 0);
}

// Forced hints, on main: what a tag editor's hint after its write does, with no file written. False with no v3 hint list.
bool searchHint(const std::vector<std::pair<metadb_handle_ptr, std::vector<std::pair<const char *, const char *>>>> &tracks) {
    metadb_hint_list::ptr hints = metadb_io_v2::get()->create_hint_list();
    metadb_hint_list_v3::ptr hints3;
    if (hints.is_empty() || !hints->service_query_t(hints3)) return false;
    t_filestats stats;
    stats.m_size = 4096;
    stats.m_timestamp = pfc::fileTimeNow();
    for (const auto &track : tracks) {
        file_info_impl info;
        info.set_length(60);
        for (const auto &meta : track.second) info.meta_set(meta.first, meta.second);
        hints3->add_hint_forced(track.first, info, stats, true);
    }
    hints->on_done();
    return true;
}

// Whether the metadb holds this title for the track now: read here, never logged.
bool searchTitleIs(const metadb_handle_ptr &track, const char *title) {
    metadb_v2_rec_t rec = track->query_v2_();
    if (rec.info.is_empty()) return false;
    const char *value = rec.info->info().meta_get("title", 0);
    return value != nullptr && strcmp(value, title) == 0;
}

// Up to kSearchCheckRealTracks of the union, beside the probe's own, so a check's custom index isn't the probe's alone.
void searchAddReal(const SearchRun &run, metadb_handle_list &out) {
    const size_t count = std::min(kSearchCheckRealTracks, run.unionList.get_count());
    for (size_t i = 0; i < count; i++) out.add_item(run.unionList[i]);
}

// The quoting check's tracks' info, handed to the filter as a metadb callback hands a changed track's: the metadb is
// neither read nor written for them.
class SearchQuoteData : public metadb_io_callback_v2_data {
public:
    std::vector<metadb_v2_rec_t> recs;
    metadb_v2_rec_t get(size_t index) override {
        return index < recs.size() ? recs[index] : metadb_v2_rec_t();
    }
};

metadb_v2_rec_t searchQuoteRec(const char *albumArtist, const char *album) {
    auto container = fb2k::service_new<metadb_info_container_const_impl>();
    file_info_impl info;
    info.set_length(60);
    info.meta_set("album artist", albumArtist);
    info.meta_set("album", album);
    info.meta_set("title", spl_probe::kSearchQuoteDecoy);
    container->m_info = info;
    metadb_v2_rec_t rec;
    rec.info = container;
    return rec;
}

// 10. Quoting through an album query (LocalQuery::albumQuery's form, U1-2's to come; its artistQuery takes the same rule,
// untested here): three tracks at locations nowhere, their info the probe's own, tested by search_filter_v4::test_v4 with
// no metadb behind them. The album's album artist and album each hold an AND and a double quote; the decoy holds what a
// query cut at a quote or an AND would find; the plain album is one word. The control, the plain album's query unquoted,
// says the test sees the info given; quoted_plain, the same in quotes, says the core takes a quoted value at all. A rule
// passes when its query parses and matches the album's track alone.
void searchQuote(SearchRunPtr run) {
    searchGuard(run, ^{
        metadb_handle_list tracks;
        tracks.add_item(searchProbeTrack("quote-album"));
        tracks.add_item(searchProbeTrack("quote-decoy"));
        tracks.add_item(searchProbeTrack("quote-plain"));
        searchWork(run, ^(SearchRun &r) {
            SearchQuoteData data;
            data.recs.push_back(searchQuoteRec(spl_probe::kSearchQuoteAlbumArtist, spl_probe::kSearchQuoteAlbum));
            data.recs.push_back(searchQuoteRec(spl_probe::kSearchQuoteDecoy, spl_probe::kSearchQuoteDecoy));
            data.recs.push_back(searchQuoteRec(spl_probe::kSearchQuotePlain, spl_probe::kSearchQuotePlain));
            abort_callback &abort = r.quit;
            const auto test = [&](const char *rule, const std::string &query, bool control) {
                SearchQuote quote;
                quote.rule = rule;
                search_filter_v2::ptr filter;
                try {
                    filter = searchFilter(r, query.c_str());
                } catch (const std::exception &) {
                }
                quote.parsed = filter.is_valid();
                search_filter_v4::ptr filter4;
                if (quote.parsed && filter->service_query_t(filter4)) {
                    bool out[3] = {false, false, false};
                    filter4->test_v4(tracks, &data, out, abort);
                    quote.tested = true;
                    quote.album = out[0];
                    quote.decoy = out[1];
                    quote.plain = out[2];
                    quote.ok = control ? (out[2] && !out[0] && !out[1]) : (out[0] && !out[1] && !out[2]);
                }
                r.quotes.push_back(quote);
            };
            test("control",
                 spl_probe::searchAlbumQuery(spl_probe::SearchQuoteRule::Unquoted, spl_probe::kSearchQuotePlain,
                                             spl_probe::kSearchQuotePlain),
                 true);
            test("quoted_plain",
                 spl_probe::searchAlbumQuery(spl_probe::SearchQuoteRule::Bare, spl_probe::kSearchQuotePlain,
                                             spl_probe::kSearchQuotePlain),
                 true);
            for (spl_probe::SearchQuoteRule rule : spl_probe::kSearchQuoteRules) {
                test(spl_probe::searchQuoteRuleName(rule),
                     spl_probe::searchAlbumQuery(rule, spl_probe::kSearchQuoteAlbumArtist, spl_probe::kSearchQuoteAlbum), false);
            }
        }, ^{
            searchGuard(run, ^{
                for (const SearchQuote &quote : run->quotes) {
                    note("search_quote", "index=%lu rule=%s ok=%d parsed=%d tested=%d album=%d decoy=%d plain=%d via=test_v4",
                         (unsigned long)run->index, quote.rule, quote.ok ? 1 : 0, quote.parsed ? 1 : 0, quote.tested ? 1 : 0,
                         quote.album ? 1 : 0, quote.decoy ? 1 : 0, quote.plain ? 1 : 0);
                }
                if (run->workFailed) note("search_quote", "index=%lu status=threw", (unsigned long)run->index);
                searchTagEdit(run);
            });
        });
    });
}

// 11. Whether a custom index sees a tag edit: a location nowhere hinted with one title, a custom index over it and real
// tracks, the title hinted again, and the same index searched for both titles, against a fresh index (the control) and the
// metadb itself (live).
void searchTagEdit(SearchRunPtr run) {
    searchGuard(run, ^{
        if (run->sim.is_empty()) {
            note("search_tagedit", "index=%lu status=no_sim", (unsigned long)run->index);
            searchAborts(run);
            return;
        }
        run->tagTrack = searchProbeTrack("tagedit");
        if (!searchHint({{run->tagTrack, {{"title", spl_probe::kSearchTagBefore}, {"artist", spl_probe::kSearchQuoteDecoy}}}})) {
            note("search_tagedit", "index=%lu status=no_hint_list", (unsigned long)run->index);
            searchAborts(run);
            return;
        }
        afterMs(kSearchHintSettleMs, ^{
            const std::string before = std::string("title IS ") + spl_probe::kSearchTagBefore;
            const std::string after = std::string("title IS ") + spl_probe::kSearchTagAfter;
            const auto count = [](SearchRun &r, const search_index::ptr &index, const std::string &query) {
                fb2k::arrayRef found = index->search(searchFilter(r, query.c_str()), nullptr, 0, r.quit);
                return found.is_valid() ? (int)found->count() : -1;
            };
            searchWork(run, ^(SearchRun &r) {
                metadb_handle_list tracks;
                tracks.add_item(r.tagTrack);
                searchAddReal(r, tracks);
                r.tagIndex = r.sim->create_index(tracks, nullptr);
                r.tagBefore = count(r, r.tagIndex, before);
            }, ^{
                searchGuard(run, ^{
                    if (run->workFailed || run->tagIndex.is_empty()) {
                        note("search_tagedit", "index=%lu status=threw", (unsigned long)run->index);
                        searchAborts(run);
                        return;
                    }
                    searchHint({{run->tagTrack, {{"title", spl_probe::kSearchTagAfter}, {"artist", spl_probe::kSearchQuoteDecoy}}}});
                    afterMs(kSearchHintSettleMs, ^{
                        run->tagLive = searchTitleIs(run->tagTrack, spl_probe::kSearchTagAfter) ? 1 : 0;
                        searchWork(run, ^(SearchRun &r) {
                            r.tagSeen = count(r, r.tagIndex, after);
                            r.tagStale = count(r, r.tagIndex, before);
                            metadb_handle_list one;
                            one.add_item(r.tagTrack);
                            r.tagFresh = count(r, r.sim->create_index(one, nullptr), after);
                        }, ^{
                            searchGuard(run, ^{
                                note("search_tagedit", "index=%lu status=%s before=%d seen=%d stale=%d fresh=%d live=%d",
                                     (unsigned long)run->index, run->workFailed ? "threw" : "ok", run->tagBefore,
                                     run->tagSeen, run->tagStale, run->tagFresh, run->tagLive);
                                searchAborts(run);
                            });
                        });
                    });
                });
            });
        });
    });
}

// 12. The abort storm: on Shape U and plan B, kSearchAbortSamples searches of the first pick's first character, each
// aborted 1 to 5 ms after it was queued, by a timer on main. The latency is from the abort to the search's end on the
// worker; the line says when the abort landed, from the queueing and from the worker's start (negative when the worker took
// the search up after it), and whether the search had started.
void searchAbortNext(SearchRunPtr run);

void searchAbortLine(const SearchRunPtr &run, const SearchTaskPtr &task) {
    if (run->finished || !task->workerBack || !task->abortFired) return;
    const bool aborted = task->aborted && task->endNs >= task->abortNs;
    note("search_abort",
         "index=%lu corpus=%s n=%zu delay_ms=%lld offset_us=%.0f abort_at_us=%.0f started=%d latency_us=%s ended=%s run_us=%.0f",
         (unsigned long)run->index, searchCorpusOf(*run, *task).name.c_str(), searchCorpusOf(*run, *task).n,
         (long long)task->delayMs, searchUs(task->abortNs - task->queuedNs),
         ((double)task->abortNs - (double)task->workerNs) / 1e3, task->started ? 1 : 0,
         aborted ? formatted("%.0f", searchUs(task->endNs - task->abortNs)).c_str() : "-",
         task->aborted ? "aborted" : (task->error ? "error" : "done"), searchUs(task->endNs - task->queuedNs));
    run->abortSample++;
    searchAbortNext(run);
}

void searchAbortNext(SearchRunPtr run) {
    searchGuard(run, ^{
        if (run->abortSample >= spl_probe::kSearchAbortSamples) {
            run->abortCorpusAt++;
            run->abortSample = 0;
        }
        if (run->abortCorpusAt >= run->abortCorpora.size()) {
            searchFinish(run, "ok");
            return;
        }
        SearchTaskPtr task = searchTask(run->abortCorpora[run->abortCorpusAt], searchFirstText(*run), "abort", "typed", 0);
        task->delayMs = spl_probe::searchAbortDelayMs(run->abortSample);
        searchRunTask(run, task, ^(SearchTaskPtr done) {
            done->workerBack = true;
            searchAbortLine(run, done);
        });
        afterMs(task->delayMs, ^{
            task->abortNs = nowNs();
            task->abort.abort();
            task->abortFired = true;
            searchAbortLine(run, task);
        });
    });
}

void searchAborts(SearchRunPtr run) {
    searchGuard(run, ^{
        for (const char *name : {"union", "planb"}) {
            const size_t corpus = searchCorpusNamed(*run, name);
            if (corpus != SIZE_MAX) run->abortCorpora.push_back(corpus);
        }
        searchAbortNext(run);
    });
}

// The end, once everything queued has run: the SDK objects let go on main, then trial_end.
void searchFinish(const SearchRunPtr &run, const char *status) {
    if (run->finished) return;
    run->finished = true;
    g_searchRun.reset();
    dispatch_block_t next = run->next;
    run->next = nil;
    const std::string statusText = status;
    SearchRunPtr held = run;
    searchDrain(run, ^{
        note("trial_end", "index=%lu kind=search status=%s elapsed_ms=%llu keys=%u key_aborted=%u key_errors=%u corpora=%zu "
             "picks=%zu guard_stops=%u",
             (unsigned long)held->index, statusText.c_str(), (nowNs() - held->startNs) / NSEC_PER_MSEC, held->keys,
             held->keysAborted, held->keysErrors, held->corpora.size(), held->prefixes.size(), g_guardStops);
        held->current.reset();
        held->corpora.clear();
        held->libraryIndex.release();
        held->tagIndex.release();
        held->tagTrack.release();
        held->built.release();
        held->fixtureBuilt.clear();
        held->fixtureItems.clear();
        held->lastArr.release();
        held->lastList.remove_all();
        held->unionList.remove_all();
        held->sfm.release();
        held->sim.release();
        flush(nullptr);
        if (next) afterMs(kBetweenTrialsMs, next);
    });
}

void startSearch(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    auto run = std::make_shared<SearchRun>();
    run->index = index;
    run->next = next;
    run->startNs = nowNs();
    NSString *cold = stringField(spec, @"cold");
    if ([cold isEqualToString:@"os"] || [cold isEqualToString:@"app"]) run->cold = cold.UTF8String;
    run->narrowFirst = spl_probe::searchNarrowFirst(run->cold);
    run->queue = dispatch_queue_create(
        "jl.search.probe", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    g_searchRun = run;
    searchGuard(run, ^{
        std::string resolvedBy;
        id f10k = spec[@"f10k"];
        id f50k = spec[@"f50k"];
        if ([f10k isKindOfClass:[NSDictionary class]]) run->refs.f10k = playlistGuidText(resolvePlaylist(f10k, &resolvedBy));
        if ([f50k isKindOfClass:[NSDictionary class]]) run->refs.f50k = playlistGuidText(resolvePlaylist(f50k, &resolvedBy));
        note("trial_begin", "index=%lu kind=search cold=%s order=%s playlists=%zu f10k=%d f50k=%d", (unsigned long)index,
             run->cold.c_str(), run->narrowFirst ? "narrow_first" : "full_first",
             playlist_manager::get()->get_playlist_count(), run->refs.f10k.empty() ? 0 : 1, run->refs.f50k.empty() ? 0 : 1);
        searchCensus(*run);
        if (run->sfm.is_empty()) {
            searchFinish(run, "no_filter");
            return;
        }
        size_t keywordSkips = 0;
        searchPickTexts(*run, keywordSkips);
        size_t keys = 0;
        for (const auto &typed : run->prefixes) keys += typed.size();
        note("search_picks", "index=%lu picks=%zu keys=%zu keyword_skips=%zu", (unsigned long)index, run->prefixes.size(), keys,
             keywordSkips);
        searchUnion(run);
    });
}

void runSearchTrial(NSUInteger index, NSDictionary *spec, dispatch_block_t next) {
    waitForFirstDraw(^{
        waitForLaunchSettled(index, nowNs(), "search_settle", ^{
            startSearch(index, spec, next);
        });
    });
}

void finishPlan() {
    dispatch_block_t end = ^{
        waitForSampleBack(nowNs(), ^{
            endPlan();
        });
    };
    id last = g_trials.lastObject;
    NSString *kind = [last isKindOfClass:[NSDictionary class]] ? stringField(last, @"kind") : nil;
    if ([g_then isEqualToString:@"quit"] && kind && planEndWaitsForLoads(kind.UTF8String)) {
        waitForLoadsBack(nowNs(), ^{
            waitForRechecksBack(nowNs(), end);
        });
        return;
    }
    end();
}

void runNextTrial() {
    if (g_nextTrial >= g_trials.count) {
        finishPlan();
        return;
    }
    const NSUInteger index = g_nextTrial++;
    g_drawAnchorIndex = -1;  // a cold or switch trial sets its own
    id trial = g_trials[index];
    id kind = [trial isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)trial)[@"kind"] : nil;
    NSString *name = [kind isKindOfClass:[NSString class]] ? kind : @"";

    dispatch_block_t next = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            runNextTrial();
        });
    };
    if ([name isEqualToString:@"cold"]) {
        runColdTrial(index, trial, next);  // no flush: this is the startup path it times
        return;
    }
    flush([NSString stringWithFormat:@"index=%lu kind=%@", (unsigned long)index, name].UTF8String);
    if ([name isEqualToString:@"smoke"]) {
        runSmokeTrial(next);
    } else if ([name isEqualToString:@"probes"]) {
        runProbesTrial(next);
    } else if ([name isEqualToString:@"quiet"]) {
        runQuietTrial(next);
    } else if ([name isEqualToString:@"switch"]) {
        runSwitchTrial(index, trial, next);
    } else if ([name isEqualToString:@"flick"]) {
        runFlickTrial(index, trial, next);
    } else if ([name isEqualToString:@"edits"]) {
        runEditsTrial(index, trial, next);
    } else if ([name isEqualToString:@"return"]) {
        runReturnTrial(index, trial, next);
    } else if ([name isEqualToString:@"shadow"]) {
        runShadowTrial(index, trial, next);
    } else if ([name isEqualToString:@"inflight"]) {
        runInflightTrial(index, trial, next);
    } else if ([name isEqualToString:@"builder"]) {
        runBuilderTrial(index, trial, next);
    } else if ([name isEqualToString:@"estimated"]) {
        runEstimatedTrial(index, trial, next);
    } else if ([name isEqualToString:@"knob"]) {
        runKnobTrial(index, trial, next);
    } else if ([name isEqualToString:@"listops"]) {
        runListopsTrial(index, trial, next);
    } else if ([name isEqualToString:@"fixtures"]) {
        runFixturesTrial(index, trial, next);
    } else if ([name isEqualToString:@"shots"]) {
        runShotsTrial(index, trial, next);
    } else if ([name isEqualToString:@"panels"]) {
        runPanelsTrial(index, trial, next);
    } else if ([name isEqualToString:@"styles"]) {
        runStylesTrial(index, trial, next);
    } else if ([name isEqualToString:@"router"]) {
        runRouterTrial(index, trial, next);
    } else if ([name isEqualToString:@"roles"]) {
        runRolesTrial(index, trial, next);
    } else if ([name isEqualToString:@"browser"]) {
        runBrowserTrial(index, trial, next);
    } else if ([name isEqualToString:@"welcome"]) {
        runWelcomeTrial(index, trial, next);
    } else if ([name isEqualToString:@"browsing_hidden"]) {
        runBrowsingHiddenTrial(index, trial, next);
    } else if ([name isEqualToString:@"prefs"]) {
        runPrefsTrial(index, trial, next);
    } else if ([name isEqualToString:@"group_pattern"]) {
        runGroupPatternTrial(index, trial, next);
    } else if ([name isEqualToString:@"sort"]) {
        runSortTrial(index, trial, next);
    } else if ([name isEqualToString:@"shell_trial"]) {
        runShellTrialTrial(index, trial, next);
    } else if ([name isEqualToString:@"status"]) {
        runStatusTrial(index, trial, next);
    } else if ([name isEqualToString:@"decorated"]) {
        runDecoratedTrial(index, trial, next);
    } else if ([name isEqualToString:@"fields"]) {
        runFieldsTrial(index, trial, next);
    } else if ([name isEqualToString:@"search"]) {
        runSearchTrial(index, trial, next);
    } else {
        note("trial_error", "index=%lu unknown_kind=%s", (unsigned long)index, name.UTF8String);
        next();
    }
}

// D183: the run-wide pin of the display style keys. The sandbox clones the daily profile, so a style tried there would
// otherwise run every trial and every classic shot. The plan's pin_settings sets a key's pinned value, List's by default;
// a trial whose config overlay holds a key overrides it (ConfigOverlay). Any other key, or a value that isn't a whole
// number, is refused and logged, and that key keeps its default.
// D230 (W12): the suite switch jl.browsing.enabled too, 0 (Browsing off) unless the plan pins it, under its full name as
// simplaylist::browsingModeRead asks for it: whatever the daily profile holds, a run is in mode 0. A plan's null unpins it
// (--browsing-hidden, P9-1): then only the overlay could give a probe value, and the read is 0 while Browsing isn't offered.
// Z1 (p8-design L4): display_size too, Normal unless the plan pins it, so a row size changed in the daily profile can't move
// listops or the timings after a new clone. Base holds Normal, so every run draws as it did before.
// Z5 (p8-design P8-11): welcome_seen too, 1 (answered) unless the plan pins it, so no run sees the welcome sheet by chance.
// P13 S1: album_colors too, 0 (off) unless the plan pins it, so a daily profile with album colors on can't wash the shots,
// and a plan that pins it 1 runs with them on (the flick and return trials with colors on).
// A JSON null for any of these keys unpins it: that key reads the real store (logged key=real), as a welcome run needs for
// welcome_seen. The table and its rules are OpenPathProbeCore.h's applyPinSetting, with table tests.
void pinStyleSettings(id field) {
    std::vector<SettingPin> pins = {
        {simplaylist_config::kDisplayStyle, simplaylist_config::kDefaultDisplayStyle},
        {simplaylist_config::kRowsGroupHeaders, simplaylist_config::kDefaultRowsGroupHeaders},
        {simplaylist_config::kGridTileSize, simplaylist_config::kDefaultGridTileSize},
        {jl_router::kModeKey, 0},
        {simplaylist_config::kDisplaySize, simplaylist_config::kDefaultDisplaySize},
        {simplaylist_config::kWelcomeSeen, simplaylist::kWelcomeSheetVersion},
        {simplaylist_config::kAlbumColors, simplaylist_config::kDefaultAlbumColors ? 1 : 0},
    };
    NSDictionary *given = [field isKindOfClass:[NSDictionary class]] ? (NSDictionary *)field : nil;
    if (field && !given) note("pin_error", "reason=not_a_dictionary");
    for (id key in given) {
        std::string name = [key isKindOfClass:[NSString class]] ? ([(NSString *)key UTF8String] ?: "") : "";
        id value = given[key];
        NSNumber *number = [value isKindOfClass:[NSNumber class]] ? (NSNumber *)value : nil;
        PinGiven kind = PinGiven::Other;
        if ([value isKindOfClass:[NSNull class]]) {
            kind = PinGiven::Null;
        } else if (number && number.doubleValue == (double)number.longLongValue) {
            kind = PinGiven::WholeNumber;
        }
        const char *refused = applyPinSetting(pins, name, kind, number ? number.longLongValue : 0);
        if (!refused) continue;
        for (char &c : name) {
            if (!isalnum((unsigned char)c) && c != '-' && c != '_' && c != '.') c = '_';
        }
        note("pin_error", "reason=%s key=%s", refused, name.empty() ? "-" : name.c_str());
    }
    for (const SettingPin &pin : pins) {
        if (pin.pinned) {
            configOverlay().pinInt(pin.key, pin.value);
        } else {
            configOverlay().unpinInt(pin.key);
        }
    }
    note("pin_settings", "from=%s%s", given ? "plan" : "default", pinSettingsFields(pins).c_str());
}

// A plan's art_slots (G1): {"loads": n, "background": m}, whole numbers with 1 <= m <= n <= kArtSlotsMax. What it refuses
// keeps the build's slots, with a line that says why. Without the field the build's slots run, and nothing is noted.
constexpr long long kArtSlotsMax = 16;

void applyArtSlots(id field) {
    if (!field) return;
    NSDictionary *given = [field isKindOfClass:[NSDictionary class]] ? (NSDictionary *)field : nil;
    if (!given) {
        note("art_slots_error", "reason=not_a_dictionary");
        return;
    }
    auto whole = [](id value, long long *out) {
        NSNumber *number = [value isKindOfClass:[NSNumber class]] ? (NSNumber *)value : nil;
        if (!number || number.doubleValue != (double)number.longLongValue) return false;
        *out = number.longLongValue;
        return true;
    };
    long long loads = 0, background = 0;
    if (!whole(given[@"loads"], &loads) || !whole(given[@"background"], &background)) {
        note("art_slots_error", "reason=not_whole_numbers");
        return;
    }
    if (background < 1 || background > loads || loads > kArtSlotsMax) {
        note("art_slots_error", "reason=out_of_range loads=%lld background=%lld", loads, background);
        return;
    }
    [AlbumArtCache probeSetArtSlotsTotal:(NSUInteger)loads background:(NSUInteger)background];
    note("art_slots", "loads=%lld background=%lld", loads, background);
}

void startPlan() {
    NSDictionary *plan = readPlan(g_planPath);
    // First, before any panel reads its settings: on_init comes before any panel (D19).
    pinStyleSettings(plan[@"pin_settings"]);
    applyGroupPreset(plan[@"group_preset"]);
    id trials = plan[@"trials"];
    id then = plan[@"then"];
    g_trials = [trials isKindOfClass:[NSArray class]] ? trials : @[];
    g_then = [then isKindOfClass:[NSString class]] ? then : nil;
    g_planStartNs = nowNs();
    getloadavg(g_loadAtPlanStart, 3);
    takeStartScreenNote();
    g_sampleWanted = [plan[@"sample_load_view"] isEqual:@YES];
    // Off in an armed probe unless this says so, so no other trial or shot has it running (N1). A name, not a
    // label, but only ever the probe's own playlist's, and the file says only whether there was one.
    id builderField = plan[@"background_builder"];
    if ([builderField isEqual:@YES] || [builderField isKindOfClass:[NSDictionary class]]) {
        NSString *first = [builderField isKindOfClass:[NSDictionary class]] ? stringField(builderField, @"first") : nil;
        simplaylist::probeEnableBackgroundBuilder(first.length > 0 ? std::string(first.UTF8String) : std::string());
        note("background_builder", "on first=%s", first.length > 0 ? "given" : "none");
    }
    // Before anything has asked for art. A class of its own, as the panel may not exist yet.
    id artFault = plan[@"art_fault"];
    if ([artFault isKindOfClass:[NSDictionary class]]) {
        [AlbumArtCache probeSetArtFault:artFault];
        note("art_fault", "%s", [[artFault description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String ?: "");
    }
    applyArtSlots(plan[@"art_slots"]);
    // Z6's negative control (p8-design L5): Skip writes display_size too. Before any panel lands, so before any sheet.
    id welcomeFault = plan[@"welcome_fault"];
    if ([welcomeFault isEqual:@"extra_write"]) {
        g_welcomeFaultExtraWrite = true;
        note("welcome_fault", "extra_write");
    } else if (welcomeFault) {
        note("welcome_fault_error", "reason=unknown_fault");
    }
    // N11 (p9-design P9-1): the --browsing-hidden negative control, read before the router's start hop (a main-queue hop
    // after on_init), so its first read of the switch already has it.
    id browsingOffered = plan[@"browsing_offered"];
    if ([browsingOffered isEqual:@YES]) {
        g_browsingOfferedByPlan.store(true, std::memory_order_relaxed);
        note("browsing_offered", "on");
    } else if (browsingOffered && ![browsingOffered isEqual:@NO]) {
        note("browsing_offered_error", "reason=not_a_bool");
    }
    // P9-8 (N15): the header sort's A/B, before any panel can sort.
    id ownWindow = plan[@"own_window"];
    if ([ownWindow isEqual:@YES] || [ownWindow isEqual:@NO]) {
        g_ownWindowByPlan.store([ownWindow isEqual:@YES], std::memory_order_relaxed);
        note("own_window", "%s", [ownWindow isEqual:@YES] ? "on" : "off");
    } else if (ownWindow) {
        note("own_window_error", "reason=not_a_bool");
    }
    // S6 (p9s-design section 6, C4): the status trial's negative controls. Before any panel draws, so before the status line
    // host enumerates its providers, which is when it reads nocoalesce.
    id statusFault = plan[@"status_fault"];
    if ([statusFault isEqual:@"nocoalesce"]) {
        g_statusNocoalesce = true;
        note("status_fault", "nocoalesce");
    } else if ([statusFault isEqual:@"noguard"]) {
        g_statusFaultNoguard = true;
        note("status_fault", "noguard");
    } else if (statusFault) {
        note("status_fault_error", "reason=unknown_fault");
    }
    for (id trial in g_trials) {
        if ([trial isKindOfClass:[NSDictionary class]] && [stringField(trial, @"kind") isEqualToString:@"status"]) {
            g_statusTrialRan = true;
        }
    }
    // Here, not when the trial starts: that is a main-queue hop away, and the host's switch can
    // get in first.
    id firstTrial = g_trials.firstObject;
    g_watchHostSwitch = [firstTrial isKindOfClass:[NSDictionary class]] &&
                        [stringField(firstTrial, @"kind") isEqualToString:@"cold"];
    // Its callback writes a line per ensure-visible, so only for the trial that wants them.
    for (id trial in g_trials) {
        if ([trial isKindOfClass:[NSDictionary class]] &&
            [stringField(trial, @"kind") isEqualToString:@"probes"]) {
            g_playlistWatch = new probe_playlist_watch();
            break;
        }
    }
    // Each panel's draws, from its first: on_init comes before any panel (D19). Only for the trial that reads them.
    for (id trial in g_trials) {
        if ([trial isKindOfClass:[NSDictionary class]] && [stringField(trial, @"kind") isEqualToString:@"panels"]) {
            g_panelsWatch = true;
            break;
        }
    }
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
        startPlan();
    }

    void on_quit() override {
        if (!g_interlockPassed.load(std::memory_order_acquire)) return;
        delete g_playlistWatch;
        g_playlistWatch = nullptr;
        // A fields trial cut short by the quit: its provider's handles go now, on main, not at exit.
        if (g_probeFields) g_probeFields->takeHeld();
        // A search trial cut short by the quit: its running search and longer work abort, so its worker leaves the gate.
        searchQuit();
        recordWindows();
        flush("quit");
    }
};
FB2K_SERVICE_FACTORY(probe_initquit);

// The host can still save a window or a split view after on_quit, and those writes are
// diverted too. exit closes the events file only after this has run.
void writeOverlayAtExit() {
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;
    drainDivertedWrites(g_events);
    writeOverlayTotal(g_events);
    writeStatusExit(g_events);
}

// What mark() does for a cold trial's watch. Only while the plan's first trial is a cold one still
// waiting, so a switch-in's callbacks don't pay for it.
void watchFirstRebuild() {
    if (!g_watchHostSwitch || g_rebuildsBegun.load(std::memory_order_relaxed) != 0) return;
    g_firstRebuildPlaylist = playlist_manager::get()->get_active_playlist();
}

void watchHostSwitch(uint64_t t) {
    if (!g_watchHostSwitch || g_hostSwitched) return;
    if (g_rebuildsBegun.load(std::memory_order_relaxed) == 0) {
        g_switchFirst = true;
        g_hostSwitchNs = t;
        return;
    }
    if (playlist_manager::get()->get_active_playlist() == g_firstRebuildPlaylist) return;
    g_hostSwitched = true;
    g_hostSwitchNs = t;
    // The last look at what the panel opened with: its callback hops to the main queue, and its
    // rebuild saves where it is now under this playlist. Then a row seeded with no anchor has one.
    readSavedAnchor(g_firstRebuildPlaylist, &g_anchorAtSwitch, &g_anchorOffsetAtSwitch);
}

// A provider for the estimated trial, which asks what a real one would and answers every track and group, so a look at
// what's drawn can tell. Only in a launch with SPL_PROBE_DECORATOR=1, which measure_open_path.sh --estimated asks for,
// as a provider changes what a panel draws and asks for.
class probe_decorator : public jl_row_decorator_provider {
public:
    void decorate(metadb_handle_list_cref items, pfc::list_t<jl_row_decoration> &out) override {
        g_decorateCalls.fetch_add(1, std::memory_order_relaxed);
        out.set_count(items.get_count());
        for (t_size i = 0; i < items.get_count(); i++) {
            out[i].bg_tint = jl_rgba(0x4A, 0x90, 0xD9, 0x38);
            out[i].icon = jl_icon_circle_open;
        }
    }
    bool decorate_group(const jl_group_key &, metadb_handle_list_cref, jl_group_decoration &out) override {
        g_decorateGroupCalls.fetch_add(1, std::memory_order_relaxed);
        out.badge_text = "probe badge";
        out.icon = jl_icon_arrow_right;
        return true;
    }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &) override {}
    void execute_context_action(uint32_t, metadb_handle_list_cref) override {}
    void register_invalidate_callback(jl_decoration_invalidate_callback *) override {}
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override {}
};

// dlopen time: no SDK call works yet, and this touches nothing outside this process.
__attribute__((constructor)) void armFromEnvironment() {
    const char *plan = getenv("SPL_PROBE_PLAN");
    if (!plan || !plan[0]) return;
    g_planPath = strdup(plan);
    g_ring = new Ring();
    g_ring->allocate(kRingEntries);
    armed.store(true, std::memory_order_relaxed);

    // A local static, so without the variable the service never enters the chain, as in DebugDummyDecorator.mm.
    const char *decorator = getenv("SPL_PROBE_DECORATOR");
    if (decorator && strcmp(decorator, "1") == 0) {
        static service_factory_single_t<probe_decorator> factory;
        g_probeDecoratorRegistered = true;
    }
    // The same for the status trial's provider (S6, D12): only with SPL_PROBE_STATUS=1 (probe_sandbox.sh launch --status).
    const char *status = getenv("SPL_PROBE_STATUS");
    if (status && strcmp(status, "1") == 0) {
        static service_factory_single_t<probe_status> statusFactory;
    }
    // The same for the fields trial's field provider (P9S-F): only with SPL_PROBE_FIELDS=1 (probe_sandbox.sh launch --fields).
    // Here, at dlopen, as the host enumerates the field providers once.
    const char *fields = getenv("SPL_PROBE_FIELDS");
    if (fields && strcmp(fields, "1") == 0) {
        static service_factory_single_t<probe_fields> fieldsFactory;
    }
    // The same, armed only: the list-operations trial's console lines. It keeps nothing unless a step of that trial runs.
    static service_factory_single_t<probe_console_receiver> consoleReceiver;

    const uint64_t startedAt = processStartNs();
    if (startedAt != 0) {
        g_ring->write(proc_start, startedAt, currentThreadId(), 0, 0, 0);
    }
    mark(comp_loaded);

    // After the mark, so comp_loaded doesn't include this.
    installPrefsOverlay();
    atexit(writeOverlayAtExit);
    installGapWatch();
}

}  // namespace

namespace spl_probe {

void mark(uint16_t ev, int32_t a, int32_t b, int32_t c) {
    const uint64_t t = writeNow(*g_ring, ev, a, b, c);
    if (g_stylesCounting.load(std::memory_order_relaxed)) countForStyles(ev, a, t);
    if (g_fieldsWatch.on.load(std::memory_order_relaxed)) noteFieldsMark(ev, a, b, c, t);
    switch (ev) {
        case rebuild_b:
            watchFirstRebuild();
            g_rebuildsBegun.fetch_add(1, std::memory_order_relaxed);
            g_detectionOpen.store(true, std::memory_order_relaxed);
            g_drawsAtLastRebuild.store(g_drawCount, std::memory_order_relaxed);
            break;
        case rebuild_e:
            g_firstRebuildFinished = true;
            break;
        case groups_complete:
            g_completions.fetch_add(1, std::memory_order_relaxed);
            g_detectionOpen.store(false, std::memory_order_relaxed);
            break;
        case settings_applied:
            g_settingsApplied.fetch_add(1, std::memory_order_relaxed);
            g_settingsClassesSeen.fetch_or((uint32_t)a, std::memory_order_relaxed);
            break;
        case style_menu:
        case style_preview:
            noteStyleMenuMark(ev, a, b, c);
            break;
        case job_compile_b:
            g_jobsBegun.fetch_add(1, std::memory_order_relaxed);
            break;
        case art_redraw:
            g_artRedrawAwaitingDraw = a != 0;
            break;
        case load_view_b:
            if (g_loadViewNs == 0) {
                g_loadViewNs = t;
                if (g_sampleWanted) startSample();
            }
            break;
        case cb_switch:
            watchHostSwitch(t);
            break;
        case query_entered:
            // On one of the host's threads, inside its queryMultiParallel, or on the worker in the loop that
            // stands in for it, or on the background builder's thread, so only the hop is done here.
            if (b == g_inflightKind.load(std::memory_order_acquire) && g_inflightWaiting.load(std::memory_order_acquire)) {
                const int32_t query = a;
                dispatch_async(dispatch_get_main_queue(), ^{
                    quitIfStillInQuery(query);
                });
            }
            break;
        case query_returned:
            if (b == 1) g_queryBack.store(a, std::memory_order_release);
            if (b == 2) g_builderQueryBack.store(a, std::memory_order_release);
            break;
        case h_metadb:
        case h_modified:
        case h_added:
        case h_removed:
        case h_reordered:
        case b_edits:  // a bound panel's playlist's flush (D207): an edits step on it waits for it as for any other
            g_perturbations++;
            g_flushMarks.fetch_add(1, std::memory_order_relaxed);
            break;
        case finder_exit:
            if (a == finder_acted || a == finder_cleared) g_finderActs.fetch_add(1, std::memory_order_relaxed);
            break;
        case finder_detect:
            if (a == 1) g_finderDetects.fetch_add(1, std::memory_order_relaxed);
            break;
        // The sort trial's (P9-7): a sort past the commands' gate and lock, its order back on main with its result, its
        // work in the host (off main), and its reorder done on main.
        case sort_snapshot_b:
            g_sortSnapshots.fetch_add(1, std::memory_order_relaxed);
            break;
        case sort_apply_e:
            g_sortLastApply.store(a, std::memory_order_relaxed);
            g_sortApplies.fetch_add(1, std::memory_order_relaxed);
            break;
        case sort_order_b:
            g_sortOrdersBegun.fetch_add(1, std::memory_order_relaxed);
            break;
        case sort_reorder_e:
            g_sortReorderNs.store(t, std::memory_order_relaxed);
            break;
        case finder_role_skip:
            g_finderRoleSkips.fetch_add(1, std::memory_order_relaxed);
            break;
        case move_readback:
            (a != 0 ? g_readbacksFound : g_readbacksMissing).fetch_add(1, std::memory_order_relaxed);
            break;
        case metadb_cb_e:  // the fields trial's waits (P9S-F)
            g_metadbCallbacks.fetch_add(1, std::memory_order_relaxed);
            break;
        default:
            break;
    }
}

void setDetectedUpTo(int32_t n) {
    g_detectedUpTo = n;
}

void noteArt(NSImage *image) {
    if (image && image == [AlbumArtCache placeholderImage]) g_placeholders++;
}

void noteGroupBadgeAsked(SimPlaylistView *view, NSInteger group) {
    if (!g_estimatedSpy.on) return;
    if ([view isGroupDetected:group]) {
        g_estimatedSpy.badgeReal++;
    } else {
        g_estimatedSpy.badgeEstimated++;
    }
}

void noteGroupPrepared(SimPlaylistView *view, NSInteger group) {
    if (g_decoratedGroupSpy.on && (__bridge const void *)view == g_decoratedGroupSpy.view) g_decoratedGroupSpy.asked.insert(group);
    if (!g_estimatedSpy.on) return;
    if ([view isGroupDetected:group]) {
        g_estimatedSpy.prepareReal++;
    } else {
        g_estimatedSpy.prepareEstimated++;
    }
}

void holdDetectionWorker(const std::function<bool()> &cancelled) {
    if (!g_detectionHold.isArmed()) return;
    SPL_MARK(worker_held);
    const DetectionHold::End end = g_detectionHold.wait(cancelled);
    SPL_MARK(worker_released, end == DetectionHold::End::Released ? 1 : 0);
}

void noteArtRect(SimPlaylistView *view, NSInteger group, NSRect rect, NSImage *image) {
    if (g_estimatedSpy.on) {
        if ([view isGroupDetected:group]) {
            g_estimatedSpy.artReal++;
        } else {
            g_estimatedSpy.artEstimated++;
        }
    }
    g_drawnArt.push_back(DrawnArt{group, rect, image == [AlbumArtCache placeholderImage], image != nil});
    if (view != g_shotView) return;
    if (!image) {
        g_shotDraw.noImage++;
    } else if (image == [AlbumArtCache placeholderImage]) {
        g_shotDraw.loading++;
    } else {
        g_shotDraw.art++;
        for (NSImageRep *rep in image.representations) {
            g_shotDraw.artPixels = std::max({g_shotDraw.artPixels, (long)rep.pixelsWide, (long)rep.pixelsHigh});
        }
    }
    const NSRect clipped = NSIntersectionRect(rect, view.visibleRect);
    if (NSIsEmptyRect(clipped)) return;
    // The window's own coordinates, whose origin is at the bottom left and whose content view fills it.
    const NSRect inWindow = [view convertRect:clipped toView:nil];
    const PixelRect pixels = shotPixelRect(inWindow.origin.x, inWindow.origin.y, inWindow.size.width, inWindow.size.height,
                                           kShotHeightPt, kShotScale, (int)kShotWidthPt * kShotScale,
                                           (int)kShotHeightPt * kShotScale);
    if (pixels.w > 0) g_shotDraw.rects.push_back(pixels);
}

void noteRecorded(const char *tag, const std::string &text) {
    if (tag && std::strcmp(tag, "default_action") == 0) g_defaultActionsRecorded++;
    note(tag, "%s", text.c_str());
}

namespace {

// The welcome coordinator's lines, each kept with when it came and written by the next flush (Z5 review). The first comes
// at a panel's first landed(), inside a cold trial's open and before its first draw, where nothing waits for a file
// ("Timing trials"); the rest come as the coordinator checks, shows and ends the sheet. Main thread.
struct HeldWelcomeNote {
    std::string tag;
    uint64_t t = 0;
    std::string text;
};
std::vector<HeldWelcomeNote> g_heldWelcome;

void writeWelcomeNotes() {
    for (const HeldWelcomeNote &held : g_heldWelcome) noteAt(held.tag.c_str(), held.t, "%s", held.text.c_str());
    g_heldWelcome.clear();
}

}  // namespace

void noteWelcome(const char *tag, const std::string &text) {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;
    const uint64_t t = nowNs();
    const std::string name = tag ? tag : "";
    // Z6 (L5): the writes from the sheet's show to its end. The coordinator notes welcome_shown before it attaches the sheet
    // and welcome_end after its writes, on main, so every write the answer makes falls between the two.
    if (name == "welcome_shown") {
        std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
        g_welcomeWrites.clear();
        g_welcomeRecording.store(true, std::memory_order_relaxed);
    }
    g_heldWelcome.push_back({name, t, text});
    if (name == "welcome_end") {
        std::string keys;
        {
            std::lock_guard<std::mutex> lock(g_configWriteKeysMutex);
            g_welcomeRecording.store(false, std::memory_order_relaxed);
            for (const std::string &key : g_welcomeWrites) keys += (keys.empty() ? "" : ",") + key;
            g_welcomeWrites.clear();
        }
        g_heldWelcome.push_back({"welcome_writes", t, "keys=" + (keys.empty() ? std::string("-") : keys)});
    }
}

bool welcomeFaultExtraWrite() {
    return g_welcomeFaultExtraWrite;
}

bool ownWindowByPlan() {
    return g_ownWindowByPlan.load(std::memory_order_relaxed);
}

bool browsingOfferedByPlan() {
    return g_browsingOfferedByPlan.load(std::memory_order_relaxed);
}

bool statusNocoalesce() {
    return g_statusNocoalesce;
}

// Answers a pinned key whether the overlay is on or not (ConfigOverlay, pinStyleSettings).
bool configOverlayReadInt(const char *key, int64_t *out) {
    return configOverlay().readInt(key, out);
}

// The overlay's own strings only while it's on; a pinned string (a plan's group_preset) either way.
bool configOverlayReadString(const char *key, std::string *out) {
    return configOverlay().readString(key, out);
}

// Every write of the component's comes here first, diverted to the overlay or not: noteConfigWrite counts it (Y14).
bool configOverlayWriteInt(const char *key, int64_t value) {
    noteConfigWrite(key);
    ConfigOverlay &overlay = configOverlay();
    return overlay.isOn() && overlay.writeInt(key, value);
}

bool configOverlayWriteString(const char *key, const char *value) {
    noteConfigWrite(key);
    ConfigOverlay &overlay = configOverlay();
    return overlay.isOn() && overlay.writeString(key, value ? value : "");
}

// Takes what this draw looked up into what each cover's rect shows, then says how that leaves the view.
// By the rects the draw really painted: the dirty rect passed in is a union.
void noteArtShown(SimPlaylistView *view, NSRect dirtyRect, int32_t *outRects, int32_t *outShown, int32_t *outImages) {
    const uint64_t generation = [view probeLayoutGeneration];
    if (view != g_artShownView || generation != g_artShownGeneration) {
        g_artShown.clear();
        g_artShownView = view;
        g_artShownGeneration = generation;
    }
    const NSRect visible = view.visibleRect;
    foldDrawnArt(view, dirtyRect, g_artShown);
    g_drawnArt.clear();

    __block int32_t rects = 0;
    __block int32_t shownRects = 0;
    __block int32_t images = 0;
    [view probeEachArtRectInView:^(NSInteger group, NSRect rect) {
        const NSRect inView = NSIntersectionRect(rect, visible);
        if (NSIsEmptyRect(inView)) return;
        rects++;
        const auto found = g_artShown.find(group);
        if (found == g_artShown.end() || !artRectIsShown(found->second, NSMinY(inView), NSMaxY(inView))) return;
        shownRects++;
        if (found->second.image) images++;
    }];
    *outRects = rects;
    *outShown = shownRects;
    *outImages = images;
}

// The panel whose view this is, from the probe's own list of panels and not from what the view calls its delegate, which
// phase 4 splits. The first panel to draw stays known, so a shots trial's detaching it from the list leaves its draws read
// as before. nil for a view no panel has.
SimPlaylistController *panelOfView(SimPlaylistView *view) {
    SimPlaylistController *known = g_controller;
    if (known && known.playlistView == view) return known;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (controller.playlistView == view) return controller;
    }
    return nil;
}

void onDraw(SimPlaylistView *view, NSRect dirtyRect) {
    g_drawCount++;
    g_artRedrawAwaitingDraw = false;
    g_lastDrawNs = nowNs();
    noteStylesDraw(view, g_lastDrawNs);
    noteStatusDraw(view, dirtyRect);
    NSInteger firstRow = 0;
    NSInteger lastRow = 0;
    [view probeRowsInRect:dirtyRect first:&firstRow last:&lastRow];
    const int32_t groups = (int32_t)[view probeGroupCount];

    NSInteger topIndex = -1;
    double topOffset = 0;
    if (SimPlaylistController *controller = panelOfView(view)) {
        if (!g_controller) g_controller = controller;
        [controller probeAnchorIndex:&topIndex offset:&topOffset];
    }

    NSWindow *window = view.window;
    const NSWindowOcclusionState occlusion = window.occlusionState;
    int32_t flags = 0;
    if (NSContainsRect(dirtyRect, view.visibleRect)) flags |= draw_full_visible;
    if (window.isVisible) flags |= draw_window_visible;
    if (occlusion & NSWindowOcclusionStateVisible) flags |= draw_not_occluded;
    if ([view probeEstimatedGroupInView]) flags |= draw_estimated_in_view;

    mark(draw_r1, (int32_t)firstRow, (int32_t)lastRow, groups);
    mark(draw_r2, (int32_t)topIndex, (int32_t)lround(topOffset * 100.0), g_detectedUpTo);
    mark(draw_r3, g_placeholders, flags, (int32_t)occlusion);
    g_placeholders = 0;
    notePanelDraw(view, dirtyRect);
    int32_t artRects = 0;
    int32_t artShown = 0;
    int32_t artImages = 0;
    noteArtShown(view, dirtyRect, &artRects, &artShown, &artImages);
    mark(draw_r4, artRects, artShown, artImages);
    if (g_drawAnchorIndex >= 0 && [view probeDisplayStyle] == simplaylist::kDisplayStyleGrid) {
        // The anchor track's own item, as the styles trial reads it (stylesItemY): where top_index can't say, as Grid's
        // capture names the first track of the top tile row once the hint has lapsed (p6-design 2.4).
        const double y = stylesItemY(view, g_drawAnchorIndex);
        const NSInteger row = std::isnan(y) ? -1 : [view rowForPlaylistIndex:g_drawAnchorIndex];
        const double height = row >= 0 ? (double)NSHeight([view rectForRow:row]) : 0;
        mark(draw_r5, std::isnan(y) ? INT32_MIN : (int32_t)std::clamp(llround(y * 100.0), -(long long)INT32_MAX, (long long)INT32_MAX),
             (int32_t)std::clamp(llround(height * 100.0), 0LL, (long long)INT32_MAX), (int32_t)g_drawAnchorIndex);
    }
    if ((flags & draw_window_visible) && !g_firstDraw.taken) takeFirstDrawNote(window, occlusion);
    noteSortDraw(view, g_lastDrawNs);
}

void onScroll(SimPlaylistView *view) {
    if (g_preparedNote.taken || g_drawCount == 0) return;
    g_preparedNote.taken = true;
    g_preparedNote.t = nowNs();
    g_preparedNote.prepared = view.preparedContentRect;
    g_preparedNote.visible = view.visibleRect;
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
    // Once: it's about the whole launch, and it's what says an entry may be torn. # dropped can stay silent.
    static bool wrapNoted = false;
    if (!wrapNoted && g_ring->wrapped()) {
        wrapNoted = true;
        fprintf(g_events, "# ring_wrapped\t%llu\n", kRingEntries);
    }
    if (trialHeader || written > 0) fflush(g_events);
    writeFirstDrawNote();
    writeScreenNotes();
    writePreparedNote();
    writeSampleNote();
    writeWelcomeNotes();
    drainDivertedWrites(g_events);
}

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
