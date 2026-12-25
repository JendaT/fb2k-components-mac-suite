//
//  LastFmAuth.mm
//  foo_scrobble_mac
//
//  Browser-based authentication implementation
//

#import "LastFmAuth.h"
#import "../Services/ScrobblePolicy.h"
#import "LastFmClient.h"
#import "LastFmConstants.h"
#import "LastFmErrors.h"
#import "../Core/KeychainHelper.h"
#import "../Core/ScrobbleNotifications.h"
#import <AppKit/AppKit.h>

@interface LastFmAuth ()
@property (nonatomic, readwrite) LastFmAuthState state;
@property (nonatomic, strong, readwrite, nullable) LastFmSession* session;
@property (nonatomic, copy, readwrite, nullable) NSString* errorMessage;
@property (nonatomic, copy, readwrite, nullable) NSURL* profileImageURL;
@property (nonatomic, strong, readwrite, nullable) NSImage* profileImage;

@property (nonatomic, strong, nullable) NSTimer* pollTimer;
@property (nonatomic, strong, nullable) NSTimer* timeoutTimer;
@property (nonatomic, copy, nullable) NSString* pendingToken;
@property (nonatomic, copy, nullable) LastFmAuthCompletion pendingCompletion;
@property (nonatomic, assign) BOOL isExchangeInFlight;
@end

@implementation LastFmAuth {
    NSUInteger _attempt;  // Tells apart sign-ins started one after another
}

#pragma mark - Singleton

+ (instancetype)shared {
    static LastFmAuth* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LastFmAuth alloc] initWithClient:[LastFmClient shared]];
    });
    return instance;
}

- (instancetype)initWithClient:(LastFmClient*)client {
    self = [super init];
    if (self) {
        _client = client;
        _state = LastFmAuthStateNotAuthenticated;
    }
    return self;
}

#pragma mark - Properties

- (BOOL)isAuthenticated {
    return _state == LastFmAuthStateAuthenticated && _session != nil && _session.isValid;
}

- (NSString*)username {
    return _session.username;
}

- (void)setState:(LastFmAuthState)state {
    if (_state != state) {
        _state = state;
        [[NSNotificationCenter defaultCenter] postNotificationName:LastFmAuthStateDidChangeNotification
                                                            object:self];
    }
}

#pragma mark - Session Storage

- (NSString*)sessionAccount {
    return [_client.endpoint.keychainPrefix stringByAppendingString:@"_session"];
}

- (NSString*)usernameAccount {
    return [_client.endpoint.keychainPrefix stringByAppendingString:@"_username"];
}

- (void)loadStoredSession {
    NSString* sessionKey = [KeychainHelper loadPassword:self.sessionAccount];
    NSString* username = [KeychainHelper loadPassword:self.usernameAccount];

    if (sessionKey.length > 0 && username.length > 0) {
        _session = [[LastFmSession alloc] initWithSessionKey:sessionKey
                                                    username:username
                                                isSubscriber:NO];
        _client.session = _session;
        self.state = LastFmAuthStateAuthenticated;

        // Fetch profile image
        [self fetchProfileImage];
    }
}

- (BOOL)storeSession:(LastFmSession*)session {
    return [KeychainHelper savePassword:session.sessionKey forAccount:self.sessionAccount] &&
           [KeychainHelper savePassword:session.username forAccount:self.usernameAccount];
}

- (void)clearStoredSession {
    [KeychainHelper deletePassword:self.sessionAccount];
    [KeychainHelper deletePassword:self.usernameAccount];
}

#pragma mark - Authentication Flow

- (void)startAuthenticationWithCompletion:(LastFmAuthCompletion)completion {
    // Cancel any existing auth attempt
    [self cancelAuthentication];

    _pendingCompletion = [completion copy];
    self.errorMessage = nil;
    self.state = LastFmAuthStateRequestingToken;

    // Request auth token
    NSUInteger attempt = _attempt;
    [_client requestAuthTokenWithCompletion:^(NSString* token, NSError* error) {
        if (attempt != self->_attempt) return;  // Cancelled or started again
        if (error) {
            [self handleAuthError:error];
            return;
        }

        self.pendingToken = token;
        self.state = LastFmAuthStateWaitingForApproval;

        // Open browser for user to approve
        NSURL* authURL = [_client authorizationURLWithToken:token];
        [[NSWorkspace sharedWorkspace] openURL:authURL];

        // Start polling for approval
        [self startPolling];

        // Set timeout
        [self startTimeout];
    }];
}

- (void)startPolling {
    __weak typeof(self) weakSelf = self;

    // Libre.fm blocks clients that ask more often than every few seconds
    NSTimeInterval interval = _client.endpoint.isLastFm ? LastFm::kAuthPollInterval : 10;
    _pollTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                 repeats:YES
                                                   block:^(NSTimer* timer) {
        [weakSelf checkTokenApproval];
    }];
}

- (void)startTimeout {
    __weak typeof(self) weakSelf = self;

    _timeoutTimer = [NSTimer scheduledTimerWithTimeInterval:LastFm::kAuthTimeout
                                                    repeats:NO
                                                      block:^(NSTimer* timer) {
        [weakSelf handleTimeout];
    }];
}

- (void)checkTokenApproval {
    if (!_pendingToken) {
        [self stopTimers];
        return;
    }

    // Prevent overlapping exchange requests
    if (_isExchangeInFlight) return;
    _isExchangeInFlight = YES;
    NSUInteger attempt = _attempt;

    self.state = LastFmAuthStateExchangingToken;

    __weak typeof(self) weakSelf = self;
    [_client requestSessionWithToken:_pendingToken
                                        completion:^(LastFmSession* session, NSError* error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || attempt != strongSelf->_attempt) return;
        strongSelf.isExchangeInFlight = NO;

        if (!strongSelf.pendingToken) return;

        if (session) {
            [strongSelf handleAuthSuccess:session];
        } else if (error.code == LastFmErrorNotAuthorized ||
                   ScrobbleActionForError(error) == ScrobbleErrorActionRetry) {
            // Not approved yet, or a passing problem: the timeout ends it
            strongSelf.state = LastFmAuthStateWaitingForApproval;
        } else {
            [strongSelf handleAuthError:error];
        }
    }];
}

- (void)handleAuthSuccess:(LastFmSession*)session {
    [self stopTimers];

    if (![self storeSession:session]) {
        [self clearStoredSession];
        [self handleAuthError:LastFmMakeError(LastFmErrorOperationFailed,
                                              @"The sign-in could not be saved in the Keychain.")];
        return;
    }
    _session = session;
    _client.session = session;

    self.state = LastFmAuthStateAuthenticated;
    _pendingToken = nil;

    // Fetch user profile info including image
    [self fetchProfileImage];

    LastFmAuthCompletion completion = _pendingCompletion;
    _pendingCompletion = nil;
    if (completion) {
        completion(YES, nil);
    }
}

- (void)fetchProfileImage {
    if (!_client.endpoint.isLastFm) return;  // Only Last.fm's is shown
    [_client fetchUserInfoWithCompletion:^(NSString* username, NSURL* imageURL, NSError* error) {
        if (imageURL) {
            self.profileImageURL = imageURL;
            [self downloadProfileImage:imageURL];
        }
    }];
}

- (void)downloadProfileImage:(NSURL*)url {
    // Validate URL scheme
    NSString* scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) {
        return;
    }

    NSURLSessionDataTask* task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                             completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        if (data && !error) {
            NSImage* image = [[NSImage alloc] initWithData:data];
            if (image) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.profileImage = image;
                    [[NSNotificationCenter defaultCenter] postNotificationName:LastFmAuthStateDidChangeNotification
                                                                        object:self];
                });
            }
        }
    }];
    [task resume];
}

- (void)handleAuthError:(NSError*)error {
    [self stopTimers];

    self.errorMessage = error.localizedDescription;
    self.state = LastFmAuthStateError;
    _pendingToken = nil;

    LastFmAuthCompletion completion = _pendingCompletion;
    _pendingCompletion = nil;
    if (completion) {
        completion(NO, error);
    }
}

- (void)handleTimeout {
    [self stopTimers];

    self.errorMessage = @"Authentication timed out. Please try again.";
    self.state = LastFmAuthStateError;
    _pendingToken = nil;

    LastFmAuthCompletion completion = _pendingCompletion;
    _pendingCompletion = nil;
    if (completion) {
        NSError* error = LastFmMakeError(LastFmErrorOperationFailed, self.errorMessage);
        completion(NO, error);
    }
}

- (void)stopTimers {
    [_pollTimer invalidate];
    _pollTimer = nil;
    [_timeoutTimer invalidate];
    _timeoutTimer = nil;
}

/// Replies still on their way will be ignored
- (void)abandonAttempt {
    [self stopTimers];
    _attempt++;
    _isExchangeInFlight = NO;
}

- (void)cancelAuthentication {
    [self abandonAttempt];
    _pendingToken = nil;
    _pendingCompletion = nil;

    if (_state != LastFmAuthStateAuthenticated) {
        self.state = LastFmAuthStateNotAuthenticated;
    }
}

- (void)signOut {
    [self abandonAttempt];
    [self clearStoredSession];

    _session = nil;
    _client.session = nil;
    _pendingToken = nil;
    _pendingCompletion = nil;
    self.errorMessage = nil;
    self.profileImageURL = nil;
    self.profileImage = nil;
    self.state = LastFmAuthStateNotAuthenticated;
}

#pragma mark - Session Validation

- (void)validateSessionWithCompletion:(void(^)(BOOL valid))completion {
    if (!self.isAuthenticated) {
        if (completion) completion(NO);
        return;
    }

    [_client validateSessionWithCompletion:^(BOOL valid, NSString* username, NSError* error) {
        if (!valid && LastFmErrorRequiresReauth((LastFmErrorCode)error.code)) {
            // Session is invalid - sign out
            [self signOut];
        }
        if (completion) completion(valid);
    }];
}

@end
