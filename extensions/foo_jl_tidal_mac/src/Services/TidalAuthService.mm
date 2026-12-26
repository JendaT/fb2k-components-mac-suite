//
//  TidalAuthService.mm
//  foo_jl_tidal_mac
//

#import "TidalAuthService.h"
#import "../../../../shared/mac/Services.h"
#import "../API/TidalAPI.h"
#import "../Core/SharedStreamCache.h"
#import "../Core/TidalConvert.h"
#import "../Core/TidalErrors.h"
#import <AppKit/AppKit.h>

using jl::ns;
using jl::str;
using tidal::Failure;
using tidal::nsOrNil;

NSNotificationName const JLTidalAuthStateDidChangeNotification = @"JLTidalAuthStateDidChange";

namespace {

class UserDefaultsStore final : public tidal::DetailStore {
public:
    std::optional<std::string> getString(const std::string &key) override {
        NSString *value = [NSUserDefaults.standardUserDefaults objectForKey:ns(key)];
        return [value isKindOfClass:[NSString class]] ? jl::optStr(value) : std::nullopt;
    }
    void setString(const std::string &key, const std::string &value) override {
        [NSUserDefaults.standardUserDefaults setObject:ns(value) forKey:ns(key)];
    }
    std::optional<jl::WallTime> getTime(const std::string &key) override {
        NSDate *value = [NSUserDefaults.standardUserDefaults objectForKey:ns(key)];
        return [value isKindOfClass:[NSDate class]] ? tidal::optWallTime(value) : std::nullopt;
    }
    void setTime(const std::string &key, jl::WallTime value) override {
        [NSUserDefaults.standardUserDefaults setObject:tidal::nsDate(value) forKey:ns(key)];
    }
    void erase(const std::string &key) override { [NSUserDefaults.standardUserDefaults removeObjectForKey:ns(key)]; }
};

tidal::AuthHost host() {
    return {.openUrl =
                [](const std::string &text) {
                    NSURL *url = [NSURL URLWithString:ns(text)];
                    return url != nil && [[NSWorkspace sharedWorkspace] openURL:url];
                },
            .systemCountry = [] { return jl::optStr(NSLocale.currentLocale.countryCode); },
            .secretPlace = "the Keychain"};
}

/// Called on any thread.
std::function<void(bool)> refreshed(void (^completion)(BOOL)) {
    if (!completion) return nullptr;
    void (^const kept)(BOOL) = [completion copy];
    return [kept](bool succeeded) { kept(succeeded); };
}

}

@implementation JLTidalAuthService {
    std::shared_ptr<tidal::AuthFlow> _flow;
    jl::ObserverList<>::Token _changed;
}

+ (instancetype)shared {
    static JLTidalAuthService *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[JLTidalAuthService alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _flow = tidal::AuthFlow::make([JLTidalAPI shared].core, jl::makeExecutor(), jl::makeClock(),
                                      jl::makeSecretStore(std::string(tidal::kKeychainService)), std::make_shared<UserDefaultsStore>(),
                                      // Owns nothing: that cache is never destroyed.
                                      std::shared_ptr<tidal::StreamCache>(std::shared_ptr<void>(), &tidal::sharedStreamCache()), host());
        __weak typeof(self) weakSelf = self;
        _changed = _flow->changed.add([weakSelf] {
            if (JLTidalAuthService *service = weakSelf) {
                [[NSNotificationCenter defaultCenter] postNotificationName:JLTidalAuthStateDidChangeNotification object:service];
            }
        });
    }
    return self;
}

- (std::shared_ptr<tidal::AuthFlow>)flow {
    return _flow;
}

#pragma mark - State

- (JLTidalAuthState)state {
    return static_cast<JLTidalAuthState>(_flow->state());
}

- (JLTidalSession *)session {
    const auto session = _flow->session();
    return session ? [[JLTidalSession alloc] initWithCore:*session] : nil;
}

- (NSString *)userCode {
    return nsOrNil(_flow->userCode());
}

- (NSURL *)verificationURL {
    const auto url = _flow->verificationUrl();
    return url ? [NSURL URLWithString:ns(*url)] : nil;
}

- (NSString *)errorMessage {
    return nsOrNil(_flow->errorMessage());
}

- (BOOL)isAuthenticated {
    return _flow->isAuthenticated();
}

- (BOOL)hasSession {
    return _flow->hasSession();
}

- (BOOL)lastRefreshWasTerminal {
    return _flow->lastRefresh().wasTerminal;
}

- (NSDate *)lastRefreshAttempt {
    return tidal::nsDate(_flow->lastRefresh().attempted);
}

- (NSString *)lastRefreshError {
    return nsOrNil(_flow->lastRefresh().error);
}

- (BOOL)browserSignInPending {
    return _flow->isBrowserPending();
}

- (BOOL)browserExchangeInFlight {
    return _flow->isExchanging();
}

- (NSString *)browserSignInMessage {
    return nsOrNil(_flow->browserMessage());
}

#pragma mark - Signing in and out

- (void)loadStoredSession {
    _flow->loadStoredSession();
}

- (void)startAuthenticationWithCompletion:(JLTidalAuthCompletion)completion {
    const JLTidalAuthCompletion kept = [completion copy];
    _flow->start([kept](const std::optional<Failure> &failure) {
        if (kept) kept(!failure, failure ? JLTidalErrorFrom(*failure) : nil);
    });
}

- (void)cancelAuthentication {
    _flow->cancel();
}

- (BOOL)beginBrowserSignIn {
    return _flow->beginBrowser();
}

- (void)finishBrowserSignInWithPastedText:(NSString *)text completion:(JLTidalBrowserSignInCompletion)completion {
    const JLTidalBrowserSignInCompletion kept = [completion copy];
    _flow->finishBrowser(str(text), [kept](bool succeeded, const std::optional<std::string> &message) {
        if (kept) kept(succeeded, nsOrNil(message));
    });
}

- (void)cancelBrowserSignIn {
    _flow->cancelBrowser();
}

- (void)signOut {
    _flow->signOut();
}

#pragma mark - Tokens

- (void)refreshTokenIfNeededWithCompletion:(void (^)(BOOL success))completion {
    [self refreshTokenForced:NO completion:completion];
}

- (void)refreshTokenForced:(BOOL)force completion:(void (^)(BOOL success))completion {
    _flow->refresh(force, refreshed(completion));
}

- (void)ensureValidTokenWithCompletion:(void (^)(NSError *error))completion {
    void (^const kept)(NSError *) = [completion copy];
    _flow->ensureValidToken([kept](const std::optional<Failure> &failure) { kept(failure ? JLTidalErrorFrom(*failure) : nil); });
}

@end
