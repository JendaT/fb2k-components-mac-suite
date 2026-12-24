//
//  LastFmEndpoint.mm
//  foo_jl_scrobble_mac
//

#import "LastFmEndpoint.h"
#import "LastFmConstants.h"

@implementation LastFmEndpoint

- (instancetype)initWithAPI:(NSString *)api auth:(NSString *)auth key:(NSString *)key
                     secret:(NSString *)secret prefix:(NSString *)prefix {
    self = [super init];
    if (self) {
        _apiURL = [api copy];
        _authURL = [auth copy];
        _apiKey = [key copy];
        _apiSecret = [secret copy];
        _keychainPrefix = [prefix copy];
    }
    return self;
}

+ (instancetype)lastFm {
    return [[self alloc] initWithAPI:@(LastFm::kBaseUrl) auth:@(LastFm::kAuthUrl)
                                 key:@(LastFm::kApiKey) secret:@(LastFm::kApiSecret) prefix:@"lastfm"];
}

+ (instancetype)gnuFmAtServer:(NSString *)server keychainPrefix:(NSString *)prefix {
    return [[self alloc] initWithAPI:[server stringByAppendingString:@"/2.0/"]
                                auth:[server stringByAppendingString:@"/api/auth/"]
                                 key:@"foo0jl0scrobble0foobar20000mac00"
                              secret:@"foo0jl0scrobble0foobar20000mac00"
                              prefix:prefix];
}

- (BOOL)isLastFm { return [_keychainPrefix isEqualToString:@"lastfm"]; }

@end
