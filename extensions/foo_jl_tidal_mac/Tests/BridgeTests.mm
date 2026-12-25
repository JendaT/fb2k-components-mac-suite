//
//  BridgeTests.mm
//  foo_jl_tidal_mac
//
//  The Foundation names of core's constants, and text on its way between both.
//

#import "../src/API/TidalConstants.h"
#import "../src/API/TidalSession.h"
#import "../src/Core/BrowserState.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalErrors.h"
#include "TestHarness.h"
#include "tidal/TidalSourceMapping.h"

static void testDates(void) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1700000000.25];
    CHECK([jl::tidal::nsDate(jl::tidal::wallTime(date)) isEqualToDate:date], "a date survives");
    CHECK(jl::tidal::nsDate(jl::tidal::optWallTime(nil)) == nil, "no date stays none");
}

static void testLists(void) {
    CHECK(!jl::tidal::optStrs(nil).has_value(), "no list stays none");
    CHECK(jl::tidal::optStrs(@[])->empty(), "an empty list is one");
    CHECK(jl::tidal::nsOrNil(std::optional<std::string>()) == nil, "no text stays none");
    CHECK_STREQ(jl::tidal::nsOrNil(std::optional<std::string>("")), @"", "empty text is one");
}

static void testConstants(void) {
    CHECK_STREQ(kTidalMetadataQuality, @"TIDAL_QUALITY", "quality field");
    CHECK_STREQ(kTidalMetadataTrackID, @"TIDAL_TRACK_ID", "track id field");
    CHECK_STREQ(kTidalKeychainService, @"com.foobar2000.tidal", "Keychain service");
    CHECK_STREQ(kTidalKeychainAccessTokenKey, @"access_token", "Keychain access token");
    CHECK_STREQ(kTidalKeychainRefreshTokenKey, @"refresh_token", "Keychain refresh token");
}

static void testQuality(void) {
    CHECK_STREQ(JLTidalQualityToString(JLTidalQualityHiResLossless), @"HI_RES_LOSSLESS", "name");
    JLTidalQuality quality = JLTidalQualityLow;
    CHECK(JLTidalQualityFromString(@"LOSSLESS", &quality) && quality == JLTidalQualityLossless, "from a name");
    CHECK(!JLTidalQualityFromString(@"lossless", &quality), "exact names only");
    CHECK(!JLTidalQualityFromString(nil, &quality), "nil is no name");
    CHECK(quality == JLTidalQualityLossless, "a refused name leaves the output alone");
}

static void testErrors(void) {
    CHECK_STREQ(JLTidalErrorDomain, @"com.foobar2000.tidal.error", "domain");
    NSError *foreign = [NSError errorWithDomain:@"other" code:105 userInfo:nil];
    CHECK(JLTidalErrorIsTerminalAuthFailure(foreign), "the terminal check looks at the code alone");
    NSError *none = nil;
    CHECK(!JLTidalErrorIsTerminalAuthFailure(none), "no error is not terminal");
    CHECK(!JLTidalErrorIsRetryable([NSError errorWithDomain:@"other" code:200 userInfo:nil]), "foreign: not retryable");
    CHECK(JLTidalErrorIsRetryable(JLTidalError(JLTidalErrorRateLimited, nil)), "rate limited: retryable");
}

// As TidalAPI.mm makes a network failure.
static NSError *networkFailure(id underlying) {
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: @"the message"} mutableCopy];
    if (underlying) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:JLTidalErrorDomain code:JLTidalErrorNetworkFailure userInfo:info];
}

static jl::tidal::ts_status statusOf(NSError *error) {
    return jl::tidal::sourceStatus(JLTidalFailure(error), true, jl::tidal::TidalRefresh::ok).status;
}

static void testFailures(void) {
    using namespace jl::tidal;
    CHECK(!JLTidalFailure(nil).has_value(), "no error, no failure");
    CHECK_EQ(statusOf(nil), ts_status_ok, "nil is ok");

    const auto network = JLTidalFailure(networkFailure(nil));
    CHECK(network->code == ErrorCode::NetworkFailure && network->message == "the message" && !network->timedOut, "network");
    NSError *timedOut = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
    CHECK(JLTidalFailure(networkFailure(timedOut))->timedOut, "a timeout is told");
    CHECK_EQ(statusOf(networkFailure(timedOut)), ts_status_timeout, "timeout");
    for (id underlying in @[[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil],
                            [NSError errorWithDomain:@"other" code:NSURLErrorTimedOut userInfo:nil], @"not an error"]) {
        CHECK_EQ(statusOf(networkFailure(underlying)), ts_status_offline, "offline");
    }

    // The same number in another domain means nothing.
    const auto foreign = JLTidalFailure([NSError errorWithDomain:@"other" code:JLTidalErrorCancelled
                                                        userInfo:@{NSLocalizedDescriptionKey: @"foreign"}]);
    CHECK(!foreign->code.has_value() && foreign->message == "foreign", "a foreign error has no code");
}

static void testJson(void) {
    using jl::tidal::jsonFrom;
    CHECK(jsonFrom(nil).isNull() && jsonFrom(NSNull.null).isNull() && jsonFrom([NSDate date]).isNull(), "null");
    CHECK(jsonFrom(@YES).type() == jl::Json::Type::Bool && jsonFrom(@1).isNumber(), "a boolean is no number");
    CHECK_EQ(jsonFrom(@(INT64_MAX)).numberAsInt(), INT64_MAX, "large numbers stay exact");
    CHECK_EQ(jsonFrom(@1.5).numberAsDouble(), 1.5, "fractions");
    CHECK_EQ(jsonFrom([NSDecimalNumber decimalNumberWithString:@"0.1"]).numberAsDouble(), 0.1, "decimals");
    const jl::Json object = jsonFrom(@{@"a": @[@"x", @2], @3: @"no name"});
    CHECK_EQ(object.asObject()->size(), 1u, "members are named by text");
    CHECK(*object.find("a")->asArray()->front().asString() == "x", "text in a list");
}

// Out of the core and back in: a transport's code is all that stays of its error.
static void testFailuresAsErrors(void) {
    using namespace jl::tidal;
    NSError *plain = JLTidalErrorFrom({ErrorCode::RateLimited, "slow down"});
    CHECK([plain.domain isEqualToString:JLTidalErrorDomain] && plain.code == JLTidalErrorRateLimited, "code");
    CHECK([plain.userInfo isEqualToDictionary:@{NSLocalizedDescriptionKey: @"slow down"}], "message and nothing else");
    for (const NSInteger code : {NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet}) {
        const Failure failure{.code = ErrorCode::NetworkFailure, .message = "no", .timedOut = code == NSURLErrorTimedOut,
                              .transportCode = (int)code};
        NSError *underlying = JLTidalErrorFrom(failure).userInfo[NSUnderlyingErrorKey];
        CHECK([underlying.domain isEqualToString:NSURLErrorDomain] && underlying.code == code, "the transport's code");
        const auto back = JLTidalFailure(JLTidalErrorFrom(failure));
        CHECK(back->code == failure.code && back->message == failure.message && back->timedOut == failure.timedOut &&
              back->transportCode == failure.transportCode, "the same failure comes back");
    }
}

static void testJsonForFoundation(void) {
    NSString *text = @"{\"a\":[1,-2,1.5,true,false,null,\"\u00e9\"],\"big\":18446744073709551615,\"low\":-9223372036854775808,\"o\":{\"x\":{}},\"e\":[]}";
    id expected = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    id got = jl::tidal::foundationFrom(jl::parseJson(jl::str(text)).value());
    CHECK([got isEqual:expected], "as NSJSONSerialization reads it");
    CHECK(CFGetTypeID((__bridge CFTypeRef)got[@"a"][3]) == CFBooleanGetTypeID(), "true is a boolean");
    CHECK(got[@"a"][5] == NSNull.null, "null");
    CHECK([got[@"big"] unsignedLongLongValue] == UINT64_MAX, "the largest number");
    CHECK(jl::tidal::jsonFrom(got) == jl::tidal::jsonFrom(expected), "and back");
}

static void testSessions(void) {
    JLTidalSession *current = [[JLTidalSession alloc] initWithAccessToken:@"acc" refreshToken:@"ref" expiresIn:3600
                                                                   userId:nil username:nil email:nil countryCode:nil
                                                               clientKind:JLTidalClientKindDeviceCode];
    CHECK(current.isValid && !current.isExpired && !current.needsRefresh, "a fresh session");
    CHECK(fabs(current.expiryDate.timeIntervalSinceNow - 3600) < 60, "expires in an hour");
    CHECK(current.userId == nil && current.countryCode == nil, "no user stays none");
    JLTidalSession *filled = [current sessionByFillingUserId:@"5" countryCode:@"CZ"];
    CHECK_STREQ(filled.userId, @"5", "the user is filled in");
    CHECK_STREQ(filled.accessToken, @"acc", "with the same token");
}

int main(void) {
    @autoreleasepool {
        testDates();
        testLists();
        testConstants();
        testQuality();
        testErrors();
        testFailures();
        testFailuresAsErrors();
        testJson();
        testJsonForFoundation();
        testSessions();
    }
    return testHarnessFinish("Bridge");
}
