//
//  AuthServiceTests.mm
//  foo_jl_tidal_mac
//
//  JLTidalAuthService in the scenarios of core/tidal/tests/AuthScenarios.h:
//  signing in and out, renewing, and what is kept. The Keychain, the user
//  defaults, the browser, the timers, the clock and the network are stand-ins;
//  nothing outside this process is read or changed.
//
//  With an argument, writes what it saw to that file.
//

#import <AppKit/AppKit.h>
#import <Security/Security.h>
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/Core/SharedStreamCache.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalErrors.h"
#import "../src/Services/TidalAuthService.h"
#include "../../../core/tidal/tests/AuthScenarios.h"
#include "../../../shared/mac/Services.h"
#include "TestHarness.h"
#include <dlfcn.h>
#include <objc/runtime.h>
#include <thread>

using namespace jl::tidal::signin;

static Rig *g_rig = nullptr;
static JLTidalAPI *g_api = nil;

static double now(void) { return jl::unixSeconds(g_rig->clock->wall()); }

#pragma mark - Keychain

static NSString *itemOf(CFDictionaryRef query) {
    NSDictionary *d = (__bridge NSDictionary *)query;
    CHECK([d[(__bridge id)kSecClass] isEqual:(__bridge id)kSecClassGenericPassword], "keychain: a password");
    CHECK_STREQ(d[(__bridge id)kSecAttrService], @"com.foobar2000.tidal", "keychain: the service");
    return d[(__bridge id)kSecAttrAccount];
}

static OSStatus save(CFDictionaryRef query, CFDictionaryRef values) {
    NSData *secret = ((__bridge NSDictionary *)values)[(__bridge id)kSecValueData];
    return g_rig->save(jl::str(itemOf(query)), std::string(static_cast<const char *>(secret.bytes), secret.length)).value_or(errSecSuccess);
}

// In place of Security's.
extern "C" OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef values) {
    return g_rig->secrets.contains(jl::str(itemOf(query))) ? save(query, values) : errSecItemNotFound;
}

extern "C" OSStatus SecItemAdd(CFDictionaryRef item, CFTypeRef *) {
    CHECK([((__bridge NSDictionary *)item)[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleWhenUnlocked],
          "keychain: readable while unlocked");
    return save(item, item);
}

extern "C" OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *found) {
    if (g_rig->isLocked) return kRefusedCode;
    const auto it = g_rig->secrets.find(jl::str(itemOf(query)));
    if (it == g_rig->secrets.end()) return errSecItemNotFound;
    *found = CFBridgingRetain([NSData dataWithBytes:it->second.data() length:it->second.size()]);
    return errSecSuccess;
}

extern "C" OSStatus SecItemDelete(CFDictionaryRef query) {
    const std::string name = jl::str(itemOf(query));
    const bool isThere = g_rig->secrets.contains(name);
    g_rig->erase(name);
    return isThere ? errSecSuccess : errSecItemNotFound;
}

#pragma mark - User defaults

@interface FakeDefaults : NSUserDefaults
@end

@implementation FakeDefaults
- (id)objectForKey:(NSString *)key {
    if (![key hasPrefix:@"com.foobar2000.tidal."]) return [super objectForKey:key];
    const auto it = g_rig->details.find(jl::str(key).substr(std::string(kDetailPrefix).size()));
    if (it == g_rig->details.end()) return nil;
    const auto *time = std::get_if<jl::WallTime>(&it->second);
    return time ? (id)tidal::nsDate(*time) : (id)jl::ns(std::get<std::string>(it->second));
}
- (void)setObject:(id)value forKey:(NSString *)key {
    if (!value) return [self removeObjectForKey:key];
    if ([value isKindOfClass:[NSDate class]]) g_rig->setDetail(jl::str(key), tidal::wallTime((NSDate *)value));
    else g_rig->setDetail(jl::str(key), jl::str(value));
}
- (void)removeObjectForKey:(NSString *)key { g_rig->eraseDetail(jl::str(key)); }
@end

#pragma mark - Timers

struct Timer {
    double due = 0, interval = 0;  // 0: once
    CFRunLoopTimerRef timer = nullptr;
    void (^fire)(CFRunLoopTimerRef) = nil;
};
static std::vector<Timer> g_timers;

// In place of Core Foundation's: the service's timers are the shared executor's.
extern "C" CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) { return now() - kCFAbsoluteTimeIntervalSince1970; }

extern "C" CFRunLoopTimerRef CFRunLoopTimerCreateWithHandler(CFAllocatorRef allocator, CFAbsoluteTime due, CFTimeInterval interval,
                                                             CFOptionFlags flags, CFIndex order, void (^handler)(CFRunLoopTimerRef)) {
    static const auto create = reinterpret_cast<decltype(&CFRunLoopTimerCreateWithHandler)>(dlsym(RTLD_NEXT, "CFRunLoopTimerCreateWithHandler"));
    const double seconds = due - CFAbsoluteTimeGetCurrent();
    g_rig->timerSet(interval > 0 ? interval : seconds, interval > 0);
    // Never due by itself.
    CFRunLoopTimerRef timer = create(allocator, 1e10, interval > 0 ? 1e9 : 0, flags, order, ^(CFRunLoopTimerRef) {});
    g_timers.push_back({now() + seconds, interval, (CFRunLoopTimerRef)CFRetain(timer), [handler copy]});
    return timer;
}

static void stop(const Timer &t) { CFRunLoopTimerInvalidate(t.timer); }

static void replace(Class c, SEL selector, BOOL isClassMethod, id block) {
    Method method = isClassMethod ? class_getClassMethod(c, selector) : class_getInstanceMethod(c, selector);
    method_setImplementation(method, imp_implementationWithBlock(block));
}

static void replaceSystem(void) {
    replace([JLTidalAPI class], @selector(shared), YES, ^(id) { return g_api; });
    FakeDefaults *const defaults = [[FakeDefaults alloc] initWithSuiteName:nil];
    replace([NSUserDefaults class], @selector(standardUserDefaults), YES, ^(id) { return defaults; });
    NSLocale *const locale = [NSLocale localeWithLocaleIdentifier:@"en_NZ"];
    replace([NSLocale class], @selector(currentLocale), YES, ^(id) { return locale; });
    replace([NSWorkspace class], @selector(openURL:), NO, ^BOOL(id, NSURL *url) { return g_rig->open(jl::str(url.absoluteString)); });
}

std::shared_ptr<jl::Clock> jl::makeClock() { return g_rig->clock; }

// The real one, renamed by the build.
namespace jl { std::shared_ptr<SecretStore> makeKeychain(std::string service); }

// What happens before a secret is saved happens before the store is at it: it
// does one thing at a time.
class Secrets final : public jl::SecretStore {
public:
    explicit Secrets(std::shared_ptr<jl::SecretStore> keychain) : keychain_(std::move(keychain)) {}
    jl::Result<std::string> load(const std::string &name) override { return keychain_->load(name); }
    jl::Status save(const std::string &name, const std::string &secret) override {
        g_rig->runBeforeSaving(name);
        return keychain_->save(name, secret);
    }
    jl::Status erase(const std::string &name) override { return keychain_->erase(name); }

private:
    const std::shared_ptr<jl::SecretStore> keychain_;
};

std::shared_ptr<jl::SecretStore> jl::makeSecretStore(std::string service) {
    return std::make_shared<Secrets>(makeKeychain(std::move(service)));
}

#pragma mark - The service

class MacRig final : public Rig {
public:
    MacRig() {
        g_rig = this;
        observer_ = [[NSNotificationCenter defaultCenter] addObserverForName:JLTidalAuthStateDidChangeNotification
                                                                      object:nil
                                                                       queue:nil
                                                                  usingBlock:^(NSNotification *notification) {
            CHECK([NSThread isMainThread] && notification.object == service_, "told on main, by the service");
            changed();
        }];
    }
    ~MacRig() override {
        [[NSNotificationCenter defaultCenter] removeObserver:observer_];
        end();
    }

    void restart() override {
        end();
        newClient();
        g_api = [[JLTidalAPI alloc] initWithSessionConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]];
        const Ivar client = class_getInstanceVariable([JLTidalAPI class], "_client");
        auto *place = reinterpret_cast<std::unique_ptr<const jl::tidal::ApiClient> *>(static_cast<char *>((__bridge void *)g_api) + ivar_getOffset(client));
        *place = std::make_unique<const jl::tidal::ApiClient>(*api);
        service_ = [[JLTidalAuthService alloc] init];
    }
    void load() override { [service_ loadStoredSession]; }
    void signIn(Answered done) override {
        [service_ startAuthenticationWithCompletion:^(BOOL success, NSError *error) { done(success, JLTidalFailure(error)); }];
    }
    void cancel() override { [service_ cancelAuthentication]; }
    void signOut() override { [service_ signOut]; }
    bool beginBrowser() override { return [service_ beginBrowserSignIn]; }
    void finishBrowser(const std::string &pasted, std::function<void(bool, const std::optional<std::string> &)> done) override {
        [service_ finishBrowserSignInWithPastedText:jl::ns(pasted)
                                         completion:^(BOOL success, NSString *message) { done(success, jl::optStr(message)); }];
    }
    void cancelBrowser() override { [service_ cancelBrowserSignIn]; }
    void refresh(bool force, std::function<void(bool)> done) override {
        [service_ refreshTokenForced:force completion:^(BOOL success) { done(success); }];
    }
    void ensure(std::function<void(const std::optional<jl::tidal::Failure> &)> done) override {
        [service_ ensureValidTokenWithCompletion:^(NSError *error) { done(JLTidalFailure(error)); }];
    }

    Shown shown() override {
        JLTidalSession *session = service_.session;
        NSString *link = service_.verificationURL.absoluteString;
        return {.state = (int)service_.state,
                .session = session ? std::optional<jl::tidal::Session>(session.core) : std::nullopt,
                .userCode = jl::optStr(service_.userCode),
                .link = jl::optStr(link),
                .error = jl::optStr(service_.errorMessage),
                .isAuthenticated = (bool)service_.isAuthenticated,
                .hasSession = (bool)service_.hasSession,
                .isPending = (bool)service_.browserSignInPending,
                .isExchanging = (bool)service_.browserExchangeInFlight,
                .message = jl::optStr(service_.browserSignInMessage),
                .lastAttempt = tidal::optWallTime([service_ lastRefreshAttempt]),
                .lastError = jl::optStr(service_.lastRefreshError),
                .wasTerminal = (bool)service_.lastRefreshWasTerminal,
                .clearedStreams = tidal::sharedStreamCache().currentEpoch() - cleared_};
    }

    void runMain() override {
        // Each round also does what the one before it posted.
        for (int i = 0; i < 8; ++i) {
            __block bool isDone = false;
            dispatch_async(dispatch_get_main_queue(), ^{ isDone = true; });
            while (!isDone) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
            executor->runAll();
        }
    }
    void pass(int seconds) override {
        runMain();
        const double end = now() + seconds;
        for (;;) {
            std::erase_if(g_timers, [](const Timer &t) {
                if (CFRunLoopTimerIsValid(t.timer)) return false;
                CFRelease(t.timer);
                return true;
            });
            const auto next = std::min_element(g_timers.begin(), g_timers.end(), [](const Timer &a, const Timer &b) { return a.due < b.due; });
            if (next == g_timers.end() || next->due > end) break;
            passTo(next->due);
            const Timer timer = *next;
            if (timer.interval > 0) next->due += timer.interval;
            else stop(timer);
            timer.fire(timer.timer);
            runMain();
        }
        passTo(end);
    }
    void onWorker(const std::function<void()> &body) override {
        std::thread([&] { @autoreleasepool { body(); } }).join();
    }
    bool isOnMain() override { return [NSThread isMainThread]; }

private:
    void passTo(double time) { clock->advance(std::chrono::microseconds(std::llround((time - now()) * 1e6))); }
    void end() {
        for (const Timer &t : g_timers) {
            stop(t);
            CFRelease(t.timer);
        }
        g_timers.clear();
        service_ = nil;
    }

    JLTidalAuthService *service_ = nil;
    id observer_ = nil;
    const std::uint64_t cleared_ = tidal::sharedStreamCache().currentEpoch();
};

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        replaceSystem();
        tidal::setLogBackend([](tidal::LogLevel level, const char *line) { g_rig->logged(level, line); });
        tidal::debugLoggingCacheRef() = true;

        std::ofstream record;
        if (argc > 1) {
            record.open(argv[1], std::ios::binary);
            record << "# What the sign-in does, scenario by scenario. See ../AuthScenarios.h. Recorded, never edited.\n";
        }
        const auto recorded = readRecorded(JL_FIXTURES "/signin_flow.txt");
        for (const Scenario &scenario : scenarios()) {
            MacRig rig;
            Script user{rig};
            scenario.run(rig, user);
            rig.runMain();
            if (argc > 1) {
                record << "== " << scenario.name << "\n" << rig.written;
                continue;
            }
            const auto expected = recorded.find(scenario.name);
            CHECK(expected != recorded.end(), "%s: recorded", scenario.name);
            if (expected == recorded.end()) continue;
            const auto lines = linesOf(rig.written);
            CHECK_EQ(lines.size(), expected->second.size(), "%s: %zu lines, not %zu", scenario.name, lines.size(), expected->second.size());
            for (std::size_t i = 0; i < std::min(lines.size(), expected->second.size()); ++i) {
                CHECK(lines[i] == expected->second[i], "%s, line %zu:\n    %s\n    not\n    %s", scenario.name, i + 1, lines[i].c_str(),
                      expected->second[i].c_str());
            }
        }
        CHECK_EQ(recorded.size(), scenarios().size(), "every scenario recorded");
    }
    return testHarnessFinish("AuthService");
}
