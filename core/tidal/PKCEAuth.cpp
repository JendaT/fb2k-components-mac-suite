//
//  PKCEAuth.mm
//  foo_jl_tidal_mac
//

#import "PKCEAuth.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/SecRandom.h>

static BOOL JLTidalRandomBytes(uint8_t *buffer, size_t count) {
    return SecRandomCopyBytes(kSecRandomDefault, count, buffer) == errSecSuccess;
}

// RFC 3986 unreserved characters only. Matches what python's urlencode does
// for every value the authorize URL carries (it escapes ':' and '/' too).
static NSString *JLTidalStrictPercentEncode(NSString *value) {
    static NSCharacterSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
                   @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

@implementation JLTidalPKCEState

- (instancetype)initWithCodeVerifier:(NSString *)codeVerifier
                     clientUniqueKey:(NSString *)clientUniqueKey
                           createdAt:(NSDate *)createdAt {
    self = [super init];
    if (self) {
        _codeVerifier = [codeVerifier copy];
        _codeChallenge = [JLTidalPKCEAuth codeChallengeForVerifier:codeVerifier];
        _clientUniqueKey = [clientUniqueKey copy];
        _createdAt = createdAt;
    }
    return self;
}

+ (instancetype)freshState {
    NSString *verifier = [JLTidalPKCEAuth generateCodeVerifier];
    NSString *uniqueKey = [JLTidalPKCEAuth generateClientUniqueKey];
    if (!verifier || !uniqueKey) return nil;
    return [[self alloc] initWithCodeVerifier:verifier
                              clientUniqueKey:uniqueKey
                                    createdAt:[NSDate date]];
}

@end

@implementation JLTidalPKCEAuth

+ (NSString *)base64URLEncode:(NSData *)data {
    NSString *b64 = [data base64EncodedStringWithOptions:0];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [b64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

+ (NSString *)generateCodeVerifier {
    uint8_t bytes[32];
    if (!JLTidalRandomBytes(bytes, sizeof(bytes))) return nil;
    return [self base64URLEncode:[NSData dataWithBytes:bytes length:sizeof(bytes)]];
}

+ (NSString *)codeChallengeForVerifier:(NSString *)verifier {
    NSData *ascii = [verifier dataUsingEncoding:NSASCIIStringEncoding] ?: [NSData data];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(ascii.bytes, (CC_LONG)ascii.length, digest);
    return [self base64URLEncode:[NSData dataWithBytes:digest length:sizeof(digest)]];
}

+ (NSString *)generateClientUniqueKey {
    uint8_t bytes[8];
    if (!JLTidalRandomBytes(bytes, sizeof(bytes))) return nil;
    NSMutableString *hex = [NSMutableString stringWithCapacity:16];
    for (size_t i = 0; i < sizeof(bytes); i++) {
        [hex appendFormat:@"%02x", bytes[i]];
    }
    return [hex copy];
}

+ (NSURL *)authorizeURLForState:(JLTidalPKCEState *)state {
    NSArray<NSString *> *pairs = @[
        @"response_type", @"code",
        @"redirect_uri", kTidalPKCERedirectURI,
        @"client_id", kTidalPKCEClientID,
        @"lang", @"EN",
        @"appMode", @"android",
        @"client_unique_key", state.clientUniqueKey,
        @"code_challenge", state.codeChallenge,
        @"code_challenge_method", @"S256",
        @"restrict_signup", @"true",
    ];
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:pairs.count / 2];
    for (NSUInteger i = 0; i + 1 < pairs.count; i += 2) {
        [parts addObject:[NSString stringWithFormat:@"%@=%@",
                          pairs[i], JLTidalStrictPercentEncode(pairs[i + 1])]];
    }
    NSString *urlString = [NSString stringWithFormat:@"%@?%@",
                           kTidalPKCEAuthorizeURL, [parts componentsJoinedByString:@"&"]];
    return [NSURL URLWithString:urlString];
}

+ (NSArray<NSString *> *)exchangeFormFieldsForCode:(NSString *)code
                                             state:(JLTidalPKCEState *)state {
    return @[
        @"code", code,
        @"client_id", kTidalPKCEClientID,
        @"grant_type", @"authorization_code",
        @"redirect_uri", kTidalPKCERedirectURI,
        @"scope", kTidalPKCEScopes,
        @"code_verifier", state.codeVerifier,
        @"client_unique_key", state.clientUniqueKey,
    ];
}

+ (NSArray<NSString *> *)refreshFormFieldsForRefreshToken:(NSString *)refreshToken
                                               clientKind:(JLTidalClientKind)kind {
    if (kind == JLTidalClientKindPKCE) {
        return @[
            @"grant_type", @"refresh_token",
            @"refresh_token", refreshToken,
            @"client_id", JLTidalClientIDForKind(kind),
            @"client_secret", JLTidalClientSecretForKind(kind),
        ];
    }
    // Unchanged from before the browser sign-in existed.
    return @[
        @"client_id", JLTidalClientIDForKind(kind),
        @"client_secret", JLTidalClientSecretForKind(kind),
        @"refresh_token", refreshToken,
        @"grant_type", @"refresh_token",
        @"scope", kTidalOAuthScopes,
    ];
}

+ (JLTidalClientKind)otherClientKind:(JLTidalClientKind)kind {
    return kind == JLTidalClientKindPKCE ? JLTidalClientKindDeviceCode : JLTidalClientKindPKCE;
}

#pragma mark - Pasted text

static NSString *JLTidalTrimPasted(NSString *text) {
    NSCharacterSet *junk = [NSCharacterSet characterSetWithCharactersInString:@"\"'<>`"];
    NSString *s = [text stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    s = [s stringByTrimmingCharactersInSet:junk];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL JLTidalIsTidalHost(NSString *host) {
    NSString *h = host.lowercaseString;
    if (h.length == 0) return NO;
    return [h isEqualToString:@"tidal.com"] || [h hasSuffix:@".tidal.com"];
}

// First non-empty "code" in a query string (no leading '?'). Split by hand:
// NSURLComponents' percent-encoded setters throw on a malformed escape, and
// pasted text is exactly where those turn up.
static NSString *JLTidalCodeFromQuery(NSString *query) {
    if (query.length == 0) return nil;
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *rawName = [pair substringToIndex:eq.location];
        NSString *name = [rawName stringByRemovingPercentEncoding] ?: rawName;
        if (![name isEqualToString:@"code"]) continue;
        NSString *raw = [pair substringFromIndex:eq.location + 1];
        NSString *value = [raw stringByRemovingPercentEncoding] ?: raw;
        if (value.length > 0) return value;
    }
    return nil;
}

static BOOL JLTidalIsPlausibleCode(NSString *code) {
    if (code.length == 0 || code.length > 4096) return NO;
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n"];
    if ([code rangeOfCharacterFromSet:bad].location != NSNotFound) return NO;
    return [code rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location == NSNotFound;
}

+ (JLTidalPastedCodeStatus)parsePastedText:(NSString *)text
                              pendingState:(JLTidalPKCEState *)state
                                       now:(NSDate *)now
                                      code:(NSString **)outCode {
    if (outCode) *outCode = nil;

    NSString *s = text ? JLTidalTrimPasted(text) : @"";
    if (s.length == 0) return JLTidalPastedCodeEmpty;
    if (!state) return JLTidalPastedCodeNoPendingSignIn;
    NSTimeInterval age = [now timeIntervalSinceDate:state.createdAt];
    if (age > kTidalPKCEMaxPendingAge || age < -60) return JLTidalPastedCodeExpired;

    // A whole address pasted percent-encoded once (from some share sheets).
    if (![s containsString:@"://"] && [s.lowercaseString hasPrefix:@"https%3a%2f%2f"]) {
        s = [s stringByRemovingPercentEncoding] ?: s;
    }

    NSString *query = nil;
    NSString *fragment = nil;
    // An address (with or without its scheme) has a host or path before any
    // '?'; a bare query ("code=...", "?code=...") has a '=' there or nothing.
    NSRange qmark = [s rangeOfString:@"?"];
    NSString *head = qmark.location == NSNotFound ? s : [s substringToIndex:qmark.location];
    BOOL headIsAddress = head.length > 0 &&
        [head rangeOfString:@"="].location == NSNotFound &&
        ([head containsString:@"/"] || [head containsString:@"."]);

    if (![s containsString:@"://"] && !headIsAddress) {
        NSString *q = s;
        while ([q hasPrefix:@"?"] || [q hasPrefix:@"&"]) q = [q substringFromIndex:1];
        query = q;
    } else {
        NSString *urlString = [s containsString:@"://"] ? s : [@"https://" stringByAppendingString:s];
        NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
        if (!components) {
            // Spaces or other stray characters: escape them and retry once.
            NSString *escaped = [urlString stringByAddingPercentEncodingWithAllowedCharacters:
                                 [NSCharacterSet URLFragmentAllowedCharacterSet]];
            components = escaped ? [NSURLComponents componentsWithString:escaped] : nil;
        }
        if (!components) return JLTidalPastedCodeMissingCode;
        if (!JLTidalIsTidalHost(components.host)) return JLTidalPastedCodeWrongHost;
        query = components.percentEncodedQuery;
        fragment = components.percentEncodedFragment;
    }

    NSString *code = JLTidalCodeFromQuery(query);
    if (!code && fragment.length > 0) code = JLTidalCodeFromQuery(fragment);
    if (!JLTidalIsPlausibleCode(code)) return JLTidalPastedCodeMissingCode;

    if (outCode) *outCode = code;
    return JLTidalPastedCodeOK;
}

+ (NSString *)messageForPastedCodeStatus:(JLTidalPastedCodeStatus)status {
    switch (status) {
        case JLTidalPastedCodeOK:
            return @"";
        case JLTidalPastedCodeEmpty:
            return @"Paste the address of the page TIDAL opened after you signed in.";
        case JLTidalPastedCodeNoPendingSignIn:
            return @"No browser sign-in is waiting. Start again with the browser sign-in button.";
        case JLTidalPastedCodeExpired:
            return @"This sign-in was started more than 10 minutes ago. "
                   @"Start again with the browser sign-in button.";
        case JLTidalPastedCodeWrongHost:
            return @"That address is not on tidal.com. Copy the address of the page TIDAL "
                   @"opened after you signed in.";
        case JLTidalPastedCodeMissingCode:
            return @"That address has no sign-in code. Copy the whole address of the page "
                   @"TIDAL opened after you signed in.";
    }
    return @"";
}

@end
