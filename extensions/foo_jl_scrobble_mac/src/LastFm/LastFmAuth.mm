//
//  LastFmAuth.mm
//  foo_jl_scrobble_mac
//
//  Browser-based authentication for the views
//

#import "LastFmAuth.h"
#import "LastFmNSError.h"
#import "../Core/CoreBridge.h"

#include "scrobble/Scrobbler.h"

using jl::scrobble::AuthFlow, jl::scrobble::AuthState, jl::scrobble::scrobbler;

static_assert((NSInteger)AuthState::NotAuthenticated == LastFmAuthStateNotAuthenticated &&
              (NSInteger)AuthState::RequestingToken == LastFmAuthStateRequestingToken &&
              (NSInteger)AuthState::WaitingForApproval == LastFmAuthStateWaitingForApproval &&
              (NSInteger)AuthState::ExchangingToken == LastFmAuthStateExchangingToken &&
              (NSInteger)AuthState::Authenticated == LastFmAuthStateAuthenticated &&
              (NSInteger)AuthState::Error == LastFmAuthStateError);

@implementation LastFmAuth {
    jl::SharedBytes _decoded;
    NSImage* _image;                                // of _decoded
}

+ (instancetype)shared {
    static LastFmAuth* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LastFmAuth alloc] init];
    });
    return instance;
}

- (LastFmAuthState)state {
    return (LastFmAuthState)scrobbler().auth.state();
}

- (BOOL)isAuthenticated {
    return scrobbler().auth.isAuthenticated();
}

- (NSString*)username {
    const auto& session = scrobbler().auth.session();
    return session ? jl::ns(session->username) : nil;
}

- (NSURL*)profileImageURL {
    return ScrobbleURL(scrobbler().auth.pictureUrl());
}

- (NSImage*)profileImage {
    const jl::SharedBytes& data = scrobbler().auth.picture();
    if (data != _decoded) {
        _decoded = data;
        _image = data ? [[NSImage alloc] initWithData:jl::data(data)] : nil;
    }
    return _image;
}

- (NSString*)errorMessage {
    const auto& message = scrobbler().auth.errorMessage();
    return message ? jl::ns(*message) : nil;
}

- (void)startAuthenticationWithCompletion:(LastFmAuthCompletion)completion {
    scrobbler().auth.start([completion](const std::optional<jl::scrobble::ApiError>& error) {
        if (completion) completion(!error, LastFmNSError(error));
    });
}

- (void)cancelAuthentication {
    scrobbler().auth.cancel();
}

- (void)signOut {
    scrobbler().auth.signOut();
}

@end
