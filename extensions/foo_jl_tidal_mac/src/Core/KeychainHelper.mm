//
//  KeychainHelper.mm
//  foo_jl_tidal_mac
//
//  Secure storage for Tidal OAuth tokens using macOS Keychain
//

#import "KeychainHelper.h"
#include "TidalNamespace.h"
#include "tidal/TidalLog.h"
#import "../API/TidalConstants.h"
#import <Security/Security.h>

// UserDefaults keys (not secret, can be in defaults)
static NSString * const kTokenExpiryKey = @"com.foobar2000.tidal.token_expiry";
static NSString * const kUserIdKey = @"com.foobar2000.tidal.user_id";
static NSString * const kUsernameKey = @"com.foobar2000.tidal.username";
static NSString * const kEmailKey = @"com.foobar2000.tidal.email";
static NSString * const kCountryCodeKey = @"com.foobar2000.tidal.country_code";

@implementation JLTidalKeychainHelper

#pragma mark - Private Helpers

// Update in place, add only when there is nothing to update. The previous
// delete-then-add left no item at all when the add failed, which signed the
// user out at the next launch; a failed update keeps the old value.
+ (BOOL)storeValue:(NSString *)value forAccount:(NSString *)account {
    if (!value || !account) {
        return NO;
    }
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];

    NSDictionary *match = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kTidalKeychainService,
        (__bridge id)kSecAttrAccount: account,
    };
    NSDictionary *update = @{
        (__bridge id)kSecValueData: data,
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)match,
                                    (__bridge CFDictionaryRef)update);
    if (status == errSecSuccess) {
        return YES;
    }
    if (status != errSecItemNotFound) {
        tidal::logError([[NSString stringWithFormat:@"Keychain: SecItemUpdate failed for account %@ (OSStatus %d)",
                          account, (int)status] UTF8String]);
        return NO;
    }

    NSDictionary *add = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kTidalKeychainService,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleWhenUnlocked,
    };
    status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (status != errSecSuccess) {
        tidal::logError([[NSString stringWithFormat:@"Keychain: SecItemAdd failed for account %@ (OSStatus %d)",
                          account, (int)status] UTF8String]);
    }
    return status == errSecSuccess;
}

+ (nullable NSString *)loadValueForAccount:(NSString *)account {
    if (!account) {
        return nil;
    }

    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kTidalKeychainService,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };

    CFDataRef dataRef = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&dataRef);

    if (status == errSecSuccess && dataRef) {
        NSData *data = (__bridge_transfer NSData *)dataRef;
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }

    return nil;
}

+ (BOOL)deleteValueForAccount:(NSString *)account {
    if (!account) {
        return NO;
    }

    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kTidalKeychainService,
        (__bridge id)kSecAttrAccount: account,
    };

    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    return status == errSecSuccess || status == errSecItemNotFound;
}

#pragma mark - Token Storage

+ (BOOL)storeAccessToken:(NSString *)token {
    return [self storeValue:token forAccount:kTidalKeychainAccessTokenKey];
}

+ (nullable NSString *)loadAccessToken {
    return [self loadValueForAccount:kTidalKeychainAccessTokenKey];
}

+ (BOOL)storeRefreshToken:(NSString *)token clientKind:(JLTidalClientKind)clientKind {
    if (token.length == 0) return NO;
    return [self storeValue:[self encodedRefreshValueForToken:token clientKind:clientKind]
                 forAccount:kTidalKeychainRefreshTokenKey];
}

+ (nullable NSString *)loadRefreshToken {
    JLTidalClientKind ignored;
    return [self loadRefreshTokenWithClientKind:&ignored];
}

+ (nullable NSString *)loadRefreshTokenWithClientKind:(JLTidalClientKind *)outClientKind {
    return [self decodeRefreshValue:[self loadValueForAccount:kTidalKeychainRefreshTokenKey]
                         clientKind:outClientKind];
}

#pragma mark - Refresh value format

static NSString * const kRefreshValueTokenKey = @"rt";
static NSString * const kRefreshValueKindKey = @"kind";
static NSString * const kRefreshKindPKCE = @"pkce";
static NSString * const kRefreshKindDevice = @"device";

+ (NSString *)encodedRefreshValueForToken:(NSString *)token
                               clientKind:(JLTidalClientKind)clientKind {
    NSDictionary *object = @{
        kRefreshValueTokenKey: token ?: @"",
        kRefreshValueKindKey: clientKind == JLTidalClientKindPKCE ? kRefreshKindPKCE : kRefreshKindDevice,
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:object
                                                   options:NSJSONWritingSortedKeys
                                                     error:nil];
    return json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"";
}

+ (nullable NSString *)decodeRefreshValue:(nullable NSString *)value
                               clientKind:(JLTidalClientKind *)outClientKind {
    if (outClientKind) *outClientKind = JLTidalClientKindDeviceCode;
    if (value.length == 0) return nil;

    // Refresh tokens are opaque strings or JWTs, never a JSON object, so a
    // leading '{' is what tells the two formats apart.
    if (![value hasPrefix:@"{"]) {
        return value;  // legacy plain token: issued by the device-code client
    }
    id object = [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding]
                                                options:0
                                                  error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return value;
    }
    id token = ((NSDictionary *)object)[kRefreshValueTokenKey];
    if (![token isKindOfClass:[NSString class]] || ((NSString *)token).length == 0) {
        return nil;
    }
    id kind = ((NSDictionary *)object)[kRefreshValueKindKey];
    if (outClientKind && [kind isKindOfClass:[NSString class]] &&
        [(NSString *)kind isEqualToString:kRefreshKindPKCE]) {
        *outClientKind = JLTidalClientKindPKCE;
    }
    return token;
}

+ (BOOL)deleteAllTokens {
    BOOL accessDeleted = [self deleteValueForAccount:kTidalKeychainAccessTokenKey];
    BOOL refreshDeleted = [self deleteValueForAccount:kTidalKeychainRefreshTokenKey];

    // Also clear expiry and user profile from UserDefaults
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:kTokenExpiryKey];
    [defaults removeObjectForKey:kUserIdKey];
    [defaults removeObjectForKey:kUsernameKey];
    [defaults removeObjectForKey:kEmailKey];
    [defaults removeObjectForKey:kCountryCodeKey];

    return accessDeleted && refreshDeleted;
}

#pragma mark - Token Expiry

+ (void)storeTokenExpiry:(NSDate *)expiryDate {
    [[NSUserDefaults standardUserDefaults] setObject:expiryDate forKey:kTokenExpiryKey];
}

+ (nullable NSDate *)loadTokenExpiry {
    return [[NSUserDefaults standardUserDefaults] objectForKey:kTokenExpiryKey];
}

+ (BOOL)isAccessTokenExpired {
    NSDate *expiry = [self loadTokenExpiry];
    if (!expiry) {
        return YES;  // No expiry stored, assume expired
    }

    // Add refresh buffer - refresh before actual expiry
    NSDate *bufferDate = [NSDate dateWithTimeIntervalSinceNow:kTidalTokenRefreshBuffer];
    return [expiry compare:bufferDate] != NSOrderedDescending;
}

+ (BOOL)hasStoredCredentials {
    NSString *accessToken = [self loadAccessToken];
    NSString *refreshToken = [self loadRefreshToken];
    return (accessToken != nil || refreshToken != nil);
}

#pragma mark - User Profile

+ (void)storeUserId:(nullable NSString *)userId {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (userId) {
        [defaults setObject:userId forKey:kUserIdKey];
    } else {
        [defaults removeObjectForKey:kUserIdKey];
    }
}

+ (void)storeUsername:(nullable NSString *)username {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (username) {
        [defaults setObject:username forKey:kUsernameKey];
    } else {
        [defaults removeObjectForKey:kUsernameKey];
    }
}

+ (void)storeEmail:(nullable NSString *)email {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (email) {
        [defaults setObject:email forKey:kEmailKey];
    } else {
        [defaults removeObjectForKey:kEmailKey];
    }
}

+ (void)storeCountryCode:(nullable NSString *)countryCode {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (countryCode) {
        [defaults setObject:countryCode forKey:kCountryCodeKey];
    } else {
        [defaults removeObjectForKey:kCountryCodeKey];
    }
}

+ (nullable NSString *)loadUserId {
    return [[NSUserDefaults standardUserDefaults] objectForKey:kUserIdKey];
}

+ (nullable NSString *)loadUsername {
    return [[NSUserDefaults standardUserDefaults] objectForKey:kUsernameKey];
}

+ (nullable NSString *)loadEmail {
    return [[NSUserDefaults standardUserDefaults] objectForKey:kEmailKey];
}

+ (nullable NSString *)loadCountryCode {
    return [[NSUserDefaults standardUserDefaults] objectForKey:kCountryCodeKey];
}

@end
