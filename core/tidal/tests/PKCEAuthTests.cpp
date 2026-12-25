//
//  PKCEAuthTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for the browser sign-in's pure parts: verifier, S256
//  challenge (RFC 7636 appendix B), unique key, authorize URL, token form
//  fields, client selection per session kind, and the pasted-address parser.
//

#import <Foundation/Foundation.h>
#import "../src/Core/PKCEAuth.h"
#import "../src/API/TidalSession.h"
#include "TestHarness.h"

typedef JLTidalPKCEAuth PKCE;

static BOOL onlyCharacters(NSString *s, NSString *alphabet) {
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:alphabet] invertedSet];
    return [s rangeOfCharacterFromSet:bad].location == NSNotFound;
}

static NSString * const kB64URL =
    @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

static void testVerifier(void) {
    NSString *v1 = [PKCE generateCodeVerifier];
    NSString *v2 = [PKCE generateCodeVerifier];
    CHECK(v1 != nil, "verifier generated");
    CHECK_EQ(v1.length, (NSUInteger)43, "32 bytes base64url without padding is 43 characters");
    CHECK(onlyCharacters(v1, kB64URL), "verifier uses the base64url alphabet only");
    CHECK(![v1 isEqualToString:v2], "two verifiers differ");
}

static void testChallengeVector(void) {
    // RFC 7636 appendix B
    CHECK_STREQ([PKCE codeChallengeForVerifier:@"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"],
                @"E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
                "S256 challenge matches RFC 7636 appendix B");
    const uint8_t bytes[] = {0xfb, 0xff};
    CHECK_STREQ([PKCE base64URLEncode:[NSData dataWithBytes:bytes length:2]], @"-_8",
                "base64url maps + and / and drops padding");
}

static void testUniqueKey(void) {
    NSString *k = [PKCE generateClientUniqueKey];
    CHECK_EQ(k.length, (NSUInteger)16, "unique key is 16 characters");
    CHECK(onlyCharacters(k, @"0123456789abcdef"), "unique key is lowercase hex");
}

static JLTidalPKCEState *fixedState(NSDate *created) {
    return [[JLTidalPKCEState alloc] initWithCodeVerifier:@"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
                                          clientUniqueKey:@"0123456789abcdef"
                                                createdAt:created];
}

static void testFreshState(void) {
    JLTidalPKCEState *s = [JLTidalPKCEState freshState];
    CHECK(s != nil, "fresh state created");
    CHECK_STREQ(s.codeChallenge, [PKCE codeChallengeForVerifier:s.codeVerifier],
                "state carries the challenge of its verifier");
    CHECK(fabs([s.createdAt timeIntervalSinceNow]) < 5, "fresh state is dated now");
}

static void testAuthorizeURL(void) {
    JLTidalPKCEState *state = fixedState([NSDate date]);
    NSURL *url = [PKCE authorizeURLForState:state];
    CHECK(url != nil, "authorize URL builds");
    CHECK_STREQ(url.scheme, @"https", "https");
    CHECK_STREQ(url.host, @"login.tidal.com", "login host");
    CHECK_STREQ(url.path, @"/authorize", "authorize path");

    NSURLComponents *c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSArray<NSString *> *expectedNames = @[@"response_type", @"redirect_uri", @"client_id", @"lang",
                                           @"appMode", @"client_unique_key", @"code_challenge",
                                           @"code_challenge_method", @"restrict_signup"];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in c.queryItems) {
        [names addObject:item.name];
        values[item.name] = item.value;
    }
    CHECK([names isEqualToArray:expectedNames], "python-tidal's parameters, in its order, nothing else");
    CHECK_STREQ(values[@"response_type"], @"code", "response_type=code");
    CHECK_STREQ(values[@"redirect_uri"], @"https://tidal.com/android/login/auth", "redirect_uri");
    CHECK_STREQ(values[@"client_id"], @"6BDSRdpK9hqEBTgU", "PKCE client id");
    CHECK_STREQ(values[@"lang"], @"EN", "lang=EN");
    CHECK_STREQ(values[@"appMode"], @"android", "appMode=android");
    CHECK_STREQ(values[@"client_unique_key"], @"0123456789abcdef", "unique key");
    CHECK_STREQ(values[@"code_challenge"], @"E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "challenge");
    CHECK_STREQ(values[@"code_challenge_method"], @"S256", "S256");
    CHECK_STREQ(values[@"restrict_signup"], @"true", "restrict_signup=true");
    CHECK([url.absoluteString containsString:@"redirect_uri=https%3A%2F%2Ftidal.com%2Fandroid%2Flogin%2Fauth"],
          "redirect_uri strictly percent-encoded, like python's urlencode");
    CHECK(![url.absoluteString containsString:state.codeVerifier], "verifier never in the URL");
    CHECK(![url.absoluteString containsString:@"client_secret"], "no secret in the URL");
}

static void testExchangeFields(void) {
    JLTidalPKCEState *state = fixedState([NSDate date]);
    NSArray *fields = [PKCE exchangeFormFieldsForCode:@"the-code" state:state];
    NSArray *expected = @[@"code", @"the-code",
                          @"client_id", @"6BDSRdpK9hqEBTgU",
                          @"grant_type", @"authorization_code",
                          @"redirect_uri", @"https://tidal.com/android/login/auth",
                          @"scope", @"r_usr+w_usr+w_sub",
                          @"code_verifier", @"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
                          @"client_unique_key", @"0123456789abcdef"];
    CHECK([fields isEqualToArray:expected], "exchange form fields exactly as python-tidal sends them");
    CHECK(![fields containsObject:@"client_secret"], "no client_secret in the exchange");
}

static void testRefreshFieldsPerKind(void) {
    NSArray *pkce = [PKCE refreshFormFieldsForRefreshToken:@"rt" clientKind:JLTidalClientKindPKCE];
    NSArray *expectedPKCE = @[@"grant_type", @"refresh_token",
                              @"refresh_token", @"rt",
                              @"client_id", @"6BDSRdpK9hqEBTgU",
                              @"client_secret", @"xeuPmY7nbpZ9IIbLAcQ93shka1VNheUAqN6IcszjTG8="];
    CHECK([pkce isEqualToArray:expectedPKCE], "PKCE refresh: python-tidal's four fields, no scope");

    NSArray *device = [PKCE refreshFormFieldsForRefreshToken:@"rt" clientKind:JLTidalClientKindDeviceCode];
    NSArray *expectedDevice = @[@"client_id", @"fX2JxdmntZWK0ixT",
                                @"client_secret", @"1Nn9AfDAjxrgJFJbKNWLeAyKGVGmINuXPPLHVXAvxAg=",
                                @"refresh_token", @"rt",
                                @"grant_type", @"refresh_token",
                                @"scope", @"r_usr w_usr w_sub"];
    CHECK([device isEqualToArray:expectedDevice], "device-code refresh: unchanged fields, with scope");

    // Client selection follows the session's kind.
    JLTidalSession *browser = [[JLTidalSession alloc] initWithAccessToken:@"a" refreshToken:@"r1"
                                                                expiresIn:3600 userId:@"1" username:nil
                                                                    email:nil countryCode:@"CZ"
                                                               clientKind:JLTidalClientKindPKCE];
    JLTidalSession *legacy = [[JLTidalSession alloc] initWithAccessToken:@"a" refreshToken:@"r2"
                                                               expiresIn:3600];
    NSArray *f1 = [PKCE refreshFormFieldsForRefreshToken:browser.refreshToken clientKind:browser.clientKind];
    NSArray *f2 = [PKCE refreshFormFieldsForRefreshToken:legacy.refreshToken clientKind:legacy.clientKind];
    CHECK([f1 containsObject:@"6BDSRdpK9hqEBTgU"] && ![f1 containsObject:@"fX2JxdmntZWK0ixT"],
          "browser session refreshes with the PKCE client");
    CHECK([f2 containsObject:@"fX2JxdmntZWK0ixT"] && ![f2 containsObject:@"6BDSRdpK9hqEBTgU"],
          "legacy session refreshes with the device-code client");

    CHECK_EQ([PKCE otherClientKind:JLTidalClientKindPKCE], JLTidalClientKindDeviceCode, "other of PKCE");
    CHECK_EQ([PKCE otherClientKind:JLTidalClientKindDeviceCode], JLTidalClientKindPKCE, "other of device");
    CHECK_STREQ(JLTidalClientKindLogName(JLTidalClientKindPKCE), @"browser (PKCE)", "log name PKCE");
    CHECK_STREQ(JLTidalClientKindLogName(JLTidalClientKindDeviceCode), @"device code", "log name device");
}

static JLTidalPastedCodeStatus parse(NSString *text, JLTidalPKCEState *state, NSDate *now, NSString **code) {
    return [PKCE parsePastedText:text pendingState:state now:now code:code];
}

static void testPastedText(void) {
    NSDate *t0 = [NSDate dateWithTimeIntervalSince1970:1700000000];
    NSDate *now = [t0 dateByAddingTimeInterval:30];
    JLTidalPKCEState *state = fixedState(t0);
    NSString *code = nil;

    CHECK_EQ(parse(@"https://tidal.com/android/login/auth?code=abc123&state=na", state, now, &code),
             JLTidalPastedCodeOK, "full URL accepted");
    CHECK_STREQ(code, @"abc123", "code extracted from full URL");

    CHECK_EQ(parse(@"https://tidal.com/android/login/auth?appMode=android&lang=EN&code=XyZ-9_&x=1",
                   state, now, &code), JLTidalPastedCodeOK, "extra params ignored");
    CHECK_STREQ(code, @"XyZ-9_", "only code is taken");

    CHECK_EQ(parse(@"code=q1&state=s", state, now, &code), JLTidalPastedCodeOK, "query only");
    CHECK_STREQ(code, @"q1", "code from bare query");
    CHECK_EQ(parse(@"?code=q2", state, now, &code), JLTidalPastedCodeOK, "query with leading ?");
    CHECK_STREQ(code, @"q2", "code from ?query");

    CHECK_EQ(parse(@"tidal.com/android/login/auth?code=q3", state, now, &code), JLTidalPastedCodeOK,
             "address without scheme");
    CHECK_STREQ(code, @"q3", "code from scheme-less address");

    CHECK_EQ(parse(@"https://tidal.com/android/login/auth?code=ab%2Bc%3D", state, now, &code),
             JLTidalPastedCodeOK, "percent-encoded code value");
    CHECK_STREQ(code, @"ab+c=", "code value percent-decoded");

    CHECK_EQ(parse(@"https%3A%2F%2Ftidal.com%2Fandroid%2Flogin%2Fauth%3Fcode%3Dxyz", state, now, &code),
             JLTidalPastedCodeOK, "whole address percent-encoded once");
    CHECK_STREQ(code, @"xyz", "code from encoded address");

    CHECK_EQ(parse(@"  <https://tidal.com/android/login/auth?code=ws1>\n", state, now, &code),
             JLTidalPastedCodeOK, "whitespace and angle brackets trimmed");
    CHECK_STREQ(code, @"ws1", "code after trimming");

    CHECK_EQ(parse(@"https://listen.TIDAL.com/login/auth?code=sub", state, now, &code),
             JLTidalPastedCodeOK, "subdomain of tidal.com, any case");
    CHECK_EQ(parse(@"https://tidal.com/android/login/auth#code=frag", state, now, &code),
             JLTidalPastedCodeOK, "code in the fragment");
    CHECK_STREQ(code, @"frag", "fragment code");

    CHECK_EQ(parse(@"code=abc%zz", state, now, &code), JLTidalPastedCodeOK,
             "malformed escape does not crash");
    CHECK_STREQ(code, @"abc%zz", "malformed escape kept raw");

    code = @"stale";
    CHECK_EQ(parse(@"https://evil.example/?code=abc", state, now, &code), JLTidalPastedCodeWrongHost,
             "other host rejected");
    CHECK(code == nil, "no code handed out on rejection");
    CHECK_EQ(parse(@"https://tidal.com.evil.example/?code=abc", state, now, &code),
             JLTidalPastedCodeWrongHost, "tidal.com as a prefix of another host rejected");
    CHECK_EQ(parse(@"https://nottidal.com/?code=abc", state, now, &code), JLTidalPastedCodeWrongHost,
             "host merely ending in tidal.com rejected");

    CHECK_EQ(parse(@"https://tidal.com/android/login/auth?state=x", state, now, &code),
             JLTidalPastedCodeMissingCode, "address without code");
    CHECK_EQ(parse(@"code=", state, now, &code), JLTidalPastedCodeMissingCode, "empty code");
    CHECK_EQ(parse(@"https://tidal.com/android/login/auth?code=a%20b", state, now, &code),
             JLTidalPastedCodeMissingCode, "code with whitespace rejected");

    CHECK_EQ(parse(@"   ", state, now, &code), JLTidalPastedCodeEmpty, "blank text");
    CHECK_EQ(parse(nil, state, now, &code), JLTidalPastedCodeEmpty, "nil text");

    CHECK_EQ(parse(@"code=abc", nil, now, &code), JLTidalPastedCodeNoPendingSignIn, "no pending state");
    CHECK_EQ(parse(@"code=abc", state, [t0 dateByAddingTimeInterval:601], &code),
             JLTidalPastedCodeExpired, "over 10 minutes old");
    CHECK_EQ(parse(@"code=abc", state, [t0 dateByAddingTimeInterval:599], &code),
             JLTidalPastedCodeOK, "just under 10 minutes is fine");

    const JLTidalPastedCodeStatus failures[] = {
        JLTidalPastedCodeEmpty, JLTidalPastedCodeNoPendingSignIn, JLTidalPastedCodeExpired,
        JLTidalPastedCodeWrongHost, JLTidalPastedCodeMissingCode};
    for (JLTidalPastedCodeStatus st : failures) {
        CHECK([PKCE messageForPastedCodeStatus:st].length > 0, "message for status %ld", (long)st);
    }
}

int main(void) {
    @autoreleasepool {
        testVerifier();
        testChallengeVector();
        testUniqueKey();
        testFreshState();
        testAuthorizeURL();
        testExchangeFields();
        testRefreshFieldsPerKind();
        testPastedText();
    }
    return testHarnessFinish("PKCEAuth");
}
