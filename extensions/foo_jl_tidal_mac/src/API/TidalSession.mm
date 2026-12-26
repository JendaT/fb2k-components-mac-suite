//
//  TidalSession.mm
//  foo_jl_tidal_mac
//
//  OAuth token container implementation
//

#import "TidalSession.h"
#import "../Core/TidalConvert.h"

using jl::ns;
using jl::optStr;
using jl::str;

@implementation JLTidalSession {
    tidal::Session _core;
}

- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn {
    return [self initWithAccessToken:accessToken
                        refreshToken:refreshToken
                           expiresIn:expiresIn
                              userId:nil
                            username:nil
                         countryCode:nil];
}

- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(NSString *)userId
                           username:(NSString *)username
                        countryCode:(NSString *)countryCode {
    return [self initWithAccessToken:accessToken
                        refreshToken:refreshToken
                           expiresIn:expiresIn
                              userId:userId
                            username:username
                               email:nil
                         countryCode:countryCode];
}

- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(NSString *)userId
                           username:(NSString *)username
                              email:(NSString *)email
                        countryCode:(NSString *)countryCode {
    return [self initWithAccessToken:accessToken
                        refreshToken:refreshToken
                           expiresIn:expiresIn
                              userId:userId
                            username:username
                               email:email
                         countryCode:countryCode
                          clientKind:JLTidalClientKindDeviceCode];
}

- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(NSString *)userId
                           username:(NSString *)username
                              email:(NSString *)email
                        countryCode:(NSString *)countryCode
                         clientKind:(JLTidalClientKind)clientKind {
    return [self initWithCore:{.accessToken = str(accessToken),
                               .refreshToken = str(refreshToken),
                               .expiry = tidal::expiryAfter(expiresIn, tidal::wallNow()),
                               .userId = optStr(userId),
                               .username = optStr(username),
                               .email = optStr(email),
                               .countryCode = optStr(countryCode),
                               .clientKind = static_cast<tidal::ClientKind>(clientKind)}];
}

- (instancetype)initWithCore:(tidal::Session)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (const tidal::Session &)core { return _core; }

- (NSString *)accessToken { return ns(_core.accessToken); }
- (NSString *)refreshToken { return ns(_core.refreshToken); }
- (NSDate *)expiryDate { return tidal::nsDate(_core.expiry); }
- (NSString *)userId { return tidal::nsOrNil(_core.userId); }
- (NSString *)username { return tidal::nsOrNil(_core.username); }
- (NSString *)email { return tidal::nsOrNil(_core.email); }
- (NSString *)countryCode { return tidal::nsOrNil(_core.countryCode); }
- (JLTidalClientKind)clientKind { return static_cast<JLTidalClientKind>(_core.clientKind); }

- (BOOL)isExpired { return _core.isExpired(tidal::wallNow()); }
- (BOOL)needsRefresh { return _core.needsRefresh(tidal::wallNow()); }
- (BOOL)isValid { return _core.isValid(tidal::wallNow()); }

- (JLTidalSession *)sessionByUpdatingAccessToken:(NSString *)newAccessToken
                                       expiresIn:(NSTimeInterval)expiresIn {
    return [[JLTidalSession alloc] initWithCore:_core.withAccessToken(str(newAccessToken), expiresIn, tidal::wallNow())];
}

- (JLTidalSession *)sessionByFillingUserId:(NSString *)userId
                               countryCode:(NSString *)countryCode {
    return [[JLTidalSession alloc] initWithCore:_core.filled(optStr(userId), optStr(countryCode))];
}

@end
