//
//  ScrobbleAccount.mm
//  foo_jl_scrobble_mac
//

#include "../fb2k_sdk.h"
#import "ScrobbleAccount.h"
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "ListenBrainzProtocol.h"
#import "RateLimiter.h"
#import "ScrobbleCache.h"
#import "TokenBackends.h"
#import "../Core/KeychainHelper.h"
#import "../Core/ScrobbleConfig.h"
#import "../Core/ScrobbleNotifications.h"
#import "../LastFm/LastFmAuth.h"
#import "../LastFm/LastFmBackend.h"
#import "../LastFm/LastFmClient.h"
#import "../LastFm/LastFmConstants.h"
#include "../../../../shared/version.h"

NSNotificationName const ScrobbleAccountDidChangeNotification = @"ScrobbleAccountDidChange";

// Which protocol a service speaks
typedef NS_ENUM(NSInteger, ServiceProtocol) {
    ProtocolLastFm,
    ProtocolGnuFm,
    ProtocolListenBrainz,
    ProtocolAtProto,
    ProtocolPleroma,
};

struct ServiceInfo {
    const char *serviceId;
    const char *name;
    ServiceProtocol protocol;
    const char *server;       // nullptr: the user enters it
    const char *pathSuffix;   // Appended to an entered address
    NSUInteger maxBatch;
    const char *secretLabel;
    const char *hint;
    const char *helpURL;
};

// ListenBrainz and Koito read whole batches. Rocksky skips them, and Maloja
// stops at the first play it already has, so those get one play at a time,
// as does a server we know nothing about.
static const ServiceInfo kServices[] = {
    {"lastfm", "Last.fm", ProtocolLastFm, "https://www.last.fm", nullptr, 0, nullptr, nullptr, nullptr},
    {"librefm", "Libre.fm", ProtocolGnuFm, "https://libre.fm", nullptr, 0, nullptr, nullptr, nullptr},
    {"listenbrainz", "ListenBrainz", ProtocolListenBrainz, "https://api.listenbrainz.org", nullptr, 50,
     "User token", "The token is on your ListenBrainz settings page.", "https://listenbrainz.org/settings/"},
    {"rocksky", "Rocksky", ProtocolListenBrainz, "https://audioscrobbler.rocksky.app", nullptr, 1,
     "API key", "Create an API key on Rocksky's API Applications page.", "https://rocksky.app/apikeys"},
    {"tealfm", "teal.fm", ProtocolAtProto, nullptr, nullptr, 0,
     "App password", "Plays are stored publicly in your Bluesky (AT Protocol) account. "
     "Use an app password, not your account password.", "https://bsky.app/settings/app-passwords"},
    {"maloja", "Maloja", ProtocolListenBrainz, nullptr, "/apis/listenbrainz", 1,
     "API key", "The address of your Maloja server and one of its API keys.", nullptr},
    {"koito", "Koito", ProtocolListenBrainz, nullptr, "/apis/listenbrainz", 50,
     "API key", "The address of your Koito server and an API key from its settings.", nullptr},
    {"pleroma", "Pleroma", ProtocolPleroma, nullptr, nullptr, 0,
     "Access token", "Pleroma takes no play time, so plays that can't be sent within 10 minutes are dropped.", nullptr},
    {"customlb", "Other ListenBrainz server", ProtocolListenBrainz, nullptr, nullptr, 1,
     "Token", "The ListenBrainz API address of the server, without the final /1.", nullptr},
    {"customgnufm", "Other GNU FM server", ProtocolGnuFm, nullptr, nullptr, 0,
     nullptr, "The address of a server running GNU FM.", nullptr},
};

static NSString *NSStringOrNil(const char *text) { return text ? @(text) : nil; }

@implementation ScrobbleAccount {
    const ServiceInfo *_info;
    ScrobbleConnection _connection;    // As saved; the submitter's is None while switched off
    id<ScrobbleTokenBackend> _tokenBackend;  // nil for browser services
    LastFmBackend *_browserBackend;          // nil for the others
    BOOL _checking;                          // Token check running
    NSUInteger _attempt;                     // Tells apart checks started one after another
    BOOL _unverified;
    BOOL _activating;                        // The queue question is on screen
}

+ (NSArray<ScrobbleAccount *> *)createAll {
    NSMutableArray *accounts = [NSMutableArray array];
    for (const ServiceInfo &info : kServices) {
        [accounts addObject:[[ScrobbleAccount alloc] initWithInfo:&info]];
    }
    return accounts;
}

- (instancetype)initWithInfo:(const ServiceInfo *)info {
    self = [super init];
    if (!self) return nil;

    _info = info;
    _serviceId = @(info->serviceId);
    _name = @(info->name);
    _secretLabel = NSStringOrNil(info->secretLabel);
    _hint = NSStringOrNil(info->hint);
    _helpURL = NSStringOrNil(info->helpURL);

    NSString *version = @(SCROBBLE_VERSION);
    id<ScrobbleBackend> backend = nil;
    switch (info->protocol) {
        case ProtocolLastFm:
        case ProtocolGnuFm:
            _signInKind = ScrobbleSignInBrowser;
            backend = _browserBackend = [[LastFmBackend alloc] init];
            break;
        case ProtocolListenBrainz:
            _signInKind = ScrobbleSignInToken;
            backend = _tokenBackend = [[ListenBrainzBackend alloc] initWithMaxBatch:info->maxBatch
                                                                      clientVersion:version];
            break;
        case ProtocolAtProto:
            _signInKind = ScrobbleSignInHandlePassword;
            backend = _tokenBackend = [[AtProtoBackend alloc] initWithClientVersion:version];
            break;
        case ProtocolPleroma:
            _signInKind = ScrobbleSignInToken;
            backend = _tokenBackend = [[PleromaBackend alloc] init];
            break;
    }
    _needsServer = info->server == nullptr && info->protocol != ProtocolAtProto;

    BOOL isLastFm = info->protocol == ProtocolLastFm;
    RateLimiter *limiter = isLastFm
        ? [[RateLimiter alloc] initWithTokensPerSecond:LastFm::kTokensPerSecond burstCapacity:LastFm::kBurstCapacity]
        // Libre.fm blocks clients after a few quick requests
        // Rocksky silently skips a second play of a track within 30 seconds
        : strcmp(info->serviceId, "rocksky") == 0 ? [[RateLimiter alloc] initWithTokensPerSecond:1 / 31.0 burstCapacity:1]
        : info->protocol == ProtocolGnuFm ? [[RateLimiter alloc] initWithTokensPerSecond:0.2 burstCapacity:2]
        : [[RateLimiter alloc] initWithTokensPerSecond:1 burstCapacity:20];
    ScrobbleCache *cache = [[ScrobbleCache alloc] initWithFileURL:[self queueFileURL]];
    _submitter = [[ScrobbleSubmitter alloc] initWithBackend:backend cache:cache rateLimiter:limiter];
    [self observeSubmitter];
    return self;
}

- (NSURL *)queueFileURL {
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [library URLByAppendingPathComponent:@"foobar2000-v2" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    // Last.fm keeps the file it had before there were other services
    NSString *file = _info->protocol == ProtocolLastFm
        ? @"scrobble_cache.plist" : [NSString stringWithFormat:@"scrobble_queue_%@.plist", _serviceId];
    return [folder URLByAppendingPathComponent:file];
}

- (void)observeSubmitter {
    __weak __typeof__(self) weakSelf = self;
    _submitter.onStateChange = ^{ [weakSelf submitterDidChange]; };
    _submitter.onNeedsSignIn = ^{ [weakSelf credentialsRejected]; };
    _submitter.onAccepted = ^(NSInteger accepted, NSInteger ignored) {
        __typeof__(self) account = weakSelf;
        if (!account) return;
        account->_unverified = NO;
        FB2K_console_formatter() << "[Scrobble] " << account.name.UTF8String << ": " << (int)accepted
                                 << " accepted, " << (int)ignored << " ignored";
        // The widget counts these, and it shows Last.fm only
        if (account->_info->protocol == ProtocolLastFm) {
            [NSNotificationCenter.defaultCenter postNotificationName:ScrobbleServiceDidScrobbleNotification
                                                              object:account
                                                            userInfo:@{@"accepted": @(accepted), @"ignored": @(ignored)}];
            [NSNotificationCenter.defaultCenter postNotificationName:ScrobbleDidSubmitNotification object:account];
        }
        [account notify];
    };
    _submitter.onDropped = ^(NSUInteger count, NSError *error) {
        FB2K_console_formatter() << "[Scrobble] " << weakSelf.name.UTF8String << ": " << (unsigned)count
                                 << " dropped: " << (error ? error.localizedDescription.UTF8String : "too old");
    };
}

- (void)submitterDidChange {
    ScrobbleSubmitterState state = _submitter.state;
    if ((state == ScrobbleSubmitterStateSleeping || state == ScrobbleSubmitterStatePaused) && _submitter.lastError) {
        FB2K_console_formatter() << "[Scrobble] " << _name.UTF8String << ": will try again: "
                                 << _submitter.lastError.localizedDescription.UTF8String;
    }
    [self notify];
}

- (void)notify {
    [NSNotificationCenter.defaultCenter postNotificationName:ScrobbleAccountDidChangeNotification object:self];
}

#pragma mark - Saved settings

- (std::string)key:(const char *)suffix {
    return std::string("service_") + _info->serviceId + "_" + suffix;
}

- (NSString *)savedString:(const char *)suffix {
    std::string value = scrobble_config::getConfigString([self key:suffix].c_str(), "");
    return value.empty() ? nil : [NSString stringWithUTF8String:value.c_str()];
}

- (void)saveString:(NSString *)value as:(const char *)suffix {
    scrobble_config::setConfigString([self key:suffix].c_str(), value ? value.UTF8String : "");
}

- (NSString *)secretAccount { return [_serviceId stringByAppendingString:@"_token"]; }

- (void)setConnection:(ScrobbleConnection)connection {
    _connection = connection;
    scrobble_config::setConfigInt([self key:"connection"].c_str(), connection);
    [self applyConnection];
}

- (void)applyConnection {
    _submitter.connection = _enabled ? _connection : ScrobbleConnectionNone;
}

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    _enabled = enabled;
    scrobble_config::setConfigBool([self key:"enabled"].c_str(), enabled);
    [self applyConnection];
}

#pragma mark - Start

- (void)start {
    [_submitter.cache loadFromDisk];
    _enabled = scrobble_config::getConfigBool([self key:"enabled"].c_str(), true);
    _connection = (ScrobbleConnection)scrobble_config::getConfigInt([self key:"connection"].c_str(), -1);
    _server = _info->server ? @(_info->server) : [self savedString:"server"];
    _username = [self savedString:"username"];

    BOOL isLastFm = _info->protocol == ProtocolLastFm;
    BOOL hasCredentials = NO;
    if (_browserBackend && (isLastFm || _connection > ScrobbleConnectionNone)) {
        if (_server) [self useAuthForServer:_server];
        [_auth loadStoredSession];
        hasCredentials = _auth.isAuthenticated;
        if (hasCredentials) _username = _auth.username;
    } else if (_tokenBackend && _connection > ScrobbleConnectionNone) {
        NSString *secret = [KeychainHelper loadPassword:self.secretAccount];
        [self useServer:_server username:_username secret:secret];
        _tokenBackend.accountId = [self savedString:"account_id"];
        hasCredentials = secret.length > 0 && _server.length > 0;
    }

    if ((NSInteger)_connection < 0) {
        // First run with separate services: keep what Last.fm had
        _connection = hasCredentials ? ScrobbleConnectionActive
                    : _submitter.cache.pendingCount > 0 ? ScrobbleConnectionNeedsSignIn : ScrobbleConnectionNone;
        if (hasCredentials) [self saveString:self.accountKey as:"queue_owner"];
    } else if (hasCredentials && self.queuedCount > 0 && !self.ownsQueue) {
        // foobar2000 ended while asking whose queue this is
        self.connection = ScrobbleConnectionNeedsSignIn;
        [self activate];
        return;
    } else if (hasCredentials) {
        // Rejected ones are deleted, so these are good even if the Keychain
        // could not be read at the last launch
        _connection = ScrobbleConnectionActive;
    } else if (_connection == ScrobbleConnectionActive) {
        _connection = ScrobbleConnectionNeedsSignIn;
    }
    self.connection = _connection;

    // Only Last.fm answers this for a session of ours
    if (isLastFm && hasCredentials) {
        [_auth validateSessionWithCompletion:^(BOOL valid) {}];
    }
}

- (void)useServer:(NSString *)server username:(NSString *)username secret:(NSString *)secret {
    _server = [server copy];
    _username = [username copy];
    _tokenBackend.server = server;
    _tokenBackend.username = username;
    _tokenBackend.secret = secret;
}

- (void)useAuthForServer:(NSString *)server {
    if (_auth) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:LastFmAuthStateDidChangeNotification object:_auth];
        [_auth cancelAuthentication];
    }
    if (_info->protocol == ProtocolLastFm) {
        _auth = [LastFmAuth shared];
    } else {
        LastFmEndpoint *endpoint = [LastFmEndpoint gnuFmAtServer:server keychainPrefix:_serviceId];
        _auth = [[LastFmAuth alloc] initWithClient:[[LastFmClient alloc] initWithEndpoint:endpoint]];
    }
    _browserBackend.auth = _auth;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(authDidChange:)
                                               name:LastFmAuthStateDidChangeNotification object:_auth];
}

#pragma mark - Connecting

/// Whose plays these are: account and server
- (NSString *)accountKey {
    return [NSString stringWithFormat:@"%@@%@", _username.lowercaseString ?: @"", _server ?: @""];
}

/// Recognises the same token without storing it; for servers that don't name the account
- (NSString *)secretKey {
    if (_tokenBackend.secret.length == 0) return nil;
    NSData *data = [_tokenBackend.secret dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSString stringWithFormat:@"%02x%02x%02x%02x%02x%02x", digest[0], digest[1], digest[2],
            digest[3], digest[4], digest[5]];
}

- (BOOL)ownsQueue {
    NSString *owner = [self savedString:"queue_owner"];
    if (!owner) return YES;  // Collected before owners were recorded
    if (_username.length > 0 && [owner isEqualToString:self.accountKey]) return YES;
    return [self.secretKey isEqualToString:[self savedString:"queue_secret"]];
}

/// Credentials are in place: settle whose queue it is, then submit
- (void)activate {
    if (_activating) return;  // Sign-in notifications keep arriving meanwhile
    _activating = YES;
    // Not from here: this runs on the main dispatch queue, which would stand
    // still while the alert is open
    [self performSelector:@selector(finishActivating) withObject:nil afterDelay:0];
}

- (void)finishActivating {
    if (self.queuedCount > 0 && !self.ownsQueue && ![self askToSendQueue]) [_submitter discardQueue];
    _activating = NO;
    // Disconnected meanwhile
    if (_browserBackend ? !_auth.isAuthenticated : _tokenBackend.secret.length == 0) return;

    if (_connection == ScrobbleConnectionNone && !_enabled) {
        _enabled = YES;
        scrobble_config::setConfigBool([self key:"enabled"].c_str(), true);
    }
    [self saveString:self.accountKey as:"queue_owner"];
    [self saveString:self.secretKey as:"queue_secret"];
    [self saveString:_username as:"username"];
    if (!_info->server) [self saveString:_server as:"server"];
    self.connection = ScrobbleConnectionActive;
}

/// The queue was collected for another account: send it to this one?
- (BOOL)askToSendQueue {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"%lu queued scrobbles may belong to another %@ account.",
                         (unsigned long)self.queuedCount, _name];
    alert.informativeText = [NSString stringWithFormat:@"Send them to %@, or discard them?",
                             _username.length > 0 ? _username : @"the account you just connected"];
    [alert addButtonWithTitle:@"Send"];
    [alert addButtonWithTitle:@"Discard"];
    return [alert runModal] == NSAlertFirstButtonReturn;
}

- (void)connectWithServer:(NSString *)typedServer username:(NSString *)username secret:(NSString *)secret
               completion:(void (^)(NSString *))completion {
    NSString *server = _info->server ? @(_info->server) : nil;
    if (_needsServer) {
        server = ScrobbleNormalizedServer(typedServer ?: @"", NSStringOrNil(_info->pathSuffix));
        if (!server) return completion(@"Enter the full address, starting with https:// or http://.");
        if (ScrobbleServerIsInsecure(server)) {
            return completion(@"macOS allows unencrypted http:// only on the local network. Use https:// for this address.");
        }
    }

    if (_browserBackend) {
        if (!_auth || ![server isEqualToString:_server]) {
            [self dropCredentials];
            _server = [server copy];
            [self useAuthForServer:server];
        }
        [_auth startAuthenticationWithCompletion:nil];
        return completion(nil);
    }

    secret = [secret stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (secret.length == 0) return completion([NSString stringWithFormat:@"Enter the %@.", _secretLabel.lowercaseString]);

    NSUInteger attempt = ++_attempt;
    _checking = YES;
    [self notify];
    [_tokenBackend checkServer:server username:username secret:secret completion:^(ScrobbleSignInResult *result) {
        if (attempt != self->_attempt) return;  // Cancelled
        self->_checking = NO;
        NSString *message = result.errorMessage;
        if (!message && ![KeychainHelper savePassword:secret forAccount:self.secretAccount]) {
            message = @"The token could not be saved in the Keychain.";
        }
        if (message) {
            [self notify];
            return completion(message);
        }
        self->_unverified = result.unverified;
        [self useServer:result.server ?: server username:result.username secret:secret];
        self->_tokenBackend.accountId = result.accountId;
        [self saveString:result.accountId as:"account_id"];
        // teal.fm's server is looked up, not typed, but has to be kept
        [self saveString:self->_server as:"server"];
        [self activate];
        completion(nil);
    }];
}

- (void)cancelSignIn {
    _attempt++;
    _checking = NO;
    [_auth cancelAuthentication];
    [self notify];
}

- (void)authDidChange:(NSNotification *)notification {
    if (_auth.isAuthenticated) {
        // Also posted when only the profile picture changed
        if (_connection != ScrobbleConnectionActive || ![_username isEqualToString:_auth.username]) {
            _username = [_auth.username copy];
            [self activate];
            return;
        }
    } else if (_auth.state == LastFmAuthStateNotAuthenticated && _connection == ScrobbleConnectionActive) {
        // Signed out by a rejected session; an explicit sign-out clears _connection first
        self.connection = ScrobbleConnectionNeedsSignIn;
        return;
    }
    [self notify];
}

- (void)credentialsRejected {
    _connection = ScrobbleConnectionNeedsSignIn;
    scrobble_config::setConfigInt([self key:"connection"].c_str(), _connection);
    [self dropCredentials];
    [self notify];
}

- (void)dropCredentials {
    [_auth signOut];
    if (_tokenBackend) {
        [KeychainHelper deletePassword:self.secretAccount];
        _tokenBackend.secret = nil;
    }
}

- (void)disconnectDiscardingQueue:(BOOL)discard {
    [self cancelSignIn];
    self.connection = ScrobbleConnectionNone;
    [self dropCredentials];
    if (discard) [_submitter discardQueue];
    _unverified = NO;
    [self notify];
}

#pragma mark - Status

- (BOOL)isConnected { return _connection == ScrobbleConnectionActive; }
- (BOOL)needsSignIn { return _connection == ScrobbleConnectionNeedsSignIn; }

- (BOOL)isSigningIn {
    if (_checking) return YES;
    LastFmAuthState state = _auth.state;
    return _auth && (state == LastFmAuthStateRequestingToken || state == LastFmAuthStateWaitingForApproval ||
                     state == LastFmAuthStateExchangingToken);
}

- (NSUInteger)queuedCount {
    return _submitter.cache.pendingCount + _submitter.cache.inFlightCount;
}

- (NSString *)statusText {
    if (_checking || _auth.state == LastFmAuthStateRequestingToken) return @"Connecting...";
    if (self.isSigningIn) return @"Approve in the browser";
    if (_auth.state == LastFmAuthStateError) return _auth.errorMessage ?: @"Sign-in failed";
    if (_connection == ScrobbleConnectionNone) return @"Not connected";

    NSUInteger waiting = self.queuedCount;
    NSString *queued = waiting > 0 ? [NSString stringWithFormat:@", %lu queued", (unsigned long)waiting] : @"";
    if (_connection == ScrobbleConnectionNeedsSignIn) {
        NSString *reason = _submitter.lastError.localizedDescription;
        return [NSString stringWithFormat:@"Sign-in needed%@%@", queued,
                reason ? [@": " stringByAppendingString:reason] : @""];
    }
    if (!_enabled) return [@"Off" stringByAppendingString:queued];
    if (_submitter.state == ScrobbleSubmitterStatePaused || _submitter.state == ScrobbleSubmitterStateSleeping) {
        NSString *reason = _submitter.lastError.localizedDescription;
        if (reason) return [NSString stringWithFormat:@"%@%@", reason, queued];
    }
    NSString *who = _username.length > 0 ? [@"Connected as " stringByAppendingString:_username] : @"Connected";
    if (_unverified) who = @"Saved; checked with the next scrobble";
    if (_submitter.sessionCount > 0) {
        who = [who stringByAppendingFormat:@", %lu sent", (unsigned long)_submitter.sessionCount];
    }
    return [who stringByAppendingString:queued];
}

@end
