//
//  BCCredentials.mm
//

#import "BCCredentials.h"
#import <Security/Security.h>

static NSString *const kService = @"foo_jl_bandcamp";
static NSString *const kAccountUser = @"username";
static NSString *const kAccountPass = @"password";

static NSLock *Lock(void) {
    static NSLock *l;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ l = [[NSLock alloc] init]; });
    return l;
}

static NSString *gUser, *gPass;
static BOOL gLoaded;
static NSUInteger gVersion;

static NSString *Load(NSString *account) {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kService,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFDataRef ref = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&ref) != errSecSuccess || !ref) return nil;
    NSData *data = (__bridge_transfer NSData *)ref;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static void Delete(NSString *account) {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kService,
        (__bridge id)kSecAttrAccount: account,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

static BOOL Store(NSString *account, NSString *value) {
    Delete(account);
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kService,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecValueData: [value dataUsingEncoding:NSUTF8StringEncoding],
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleWhenUnlocked,
    };
    return SecItemAdd((__bridge CFDictionaryRef)query, NULL) == errSecSuccess;
}

// Lock held.
static void EnsureLoaded(void) {
    if (gLoaded) return;
    gUser = Load(kAccountUser);
    gPass = Load(kAccountPass);
    gLoaded = YES;
}

@implementation BCCredentials

+ (NSString *)username {
    [Lock() lock]; EnsureLoaded(); NSString *v = gUser; [Lock() unlock];
    return v;
}

+ (NSString *)password {
    [Lock() lock]; EnsureLoaded(); NSString *v = gPass; [Lock() unlock];
    return v;
}

+ (BOOL)isConfigured {
    [Lock() lock]; EnsureLoaded();
    BOOL ok = gUser.length > 0 && gPass.length > 0;
    [Lock() unlock];
    return ok;
}

+ (NSUInteger)version {
    [Lock() lock]; NSUInteger v = gVersion; [Lock() unlock];
    return v;
}

+ (BOOL)saveUsername:(NSString *)username password:(NSString *)password {
    [Lock() lock];
    BOOL ok = Store(kAccountUser, username) && Store(kAccountPass, password);
    if (ok) { gUser = [username copy]; gPass = [password copy]; gLoaded = YES; }
    else gLoaded = NO;  // partial write: re-read the real Keychain state next time
    gVersion++;
    [Lock() unlock];
    return ok;
}

+ (void)clear {
    [Lock() lock];
    Delete(kAccountUser);
    Delete(kAccountPass);
    gUser = nil; gPass = nil;
    gLoaded = YES;
    gVersion++;
    [Lock() unlock];
}

@end
