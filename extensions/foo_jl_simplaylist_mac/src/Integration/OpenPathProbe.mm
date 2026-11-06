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
//  Armed, the constructor also keeps this process's defaults writes in memory, because
//  the sandbox shares its prefs domain with the daily instance. See "Prefs overlay" below.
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
#include <objc/message.h>
#include <objc/runtime.h>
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
        writeRefusal(outDir, refusal, sandbox, profile, home);
        FB2K_console_formatter() << "[SimPlaylist probe] Refused: " << refusal;
        return;
    }

    fprintf(g_events, "# spl_probe\t1\n# pid\t%d\n# plan\t%s\n# sandbox\t%s\n# profile\t%s\n# home\t%s\n# ring_entries\t%llu\n",
            getpid(), g_planPath, sandbox.c_str(), profile.c_str(), home.c_str(), kRingEntries);
    fprintf(g_events, "t_ns\tevent\tthread\ta\tb\tc\n");
    writeOverlayStatus(g_events);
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

// M8: the title walk Cmd+F does in SimPlaylistView's performKeyEquivalent:, up to the
// point of running anything. Every match, because the walk takes the first enabled one, so
// a stale state can make it skip to another item. All as-is states are read before any
// update changes them. The context is logged because menu validation follows the
// responder chain, and a sandbox launched in the background has no key window. The key
// equivalent is logged because if the walk finds nothing it returns NO, and AppKit goes on
// to the menu bar, which validates for itself and takes the item if Cmd+F is its key.
void searchMenuWalkStep() {
    NSMutableArray<NSMenuItem *> *matches = [NSMutableArray array];
    NSMutableArray<NSNumber *> *enabledAsIs = [NSMutableArray array];
    for (NSMenuItem *topItem in NSApp.mainMenu.itemArray) {
        NSMenu *submenu = topItem.submenu;
        if (!submenu) continue;
        for (NSMenuItem *item in submenu.itemArray) {
            if ([item.title localizedCaseInsensitiveContainsString:@"search"] && item.action) {
                [matches addObject:item];
                [enabledAsIs addObject:@(item.isEnabled)];
            }
        }
    }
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

// The host can still save a window or a split view after on_quit, and those writes are
// diverted too. exit closes the events file only after this has run.
void writeOverlayAtExit() {
    if (!g_interlockPassed.load(std::memory_order_acquire)) return;
    drainDivertedWrites(g_events);
    writeOverlayTotal(g_events);
}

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

    // After the mark, so comp_loaded doesn't include this.
    installPrefsOverlay();
    atexit(writeOverlayAtExit);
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
    drainDivertedWrites(g_events);
}

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
