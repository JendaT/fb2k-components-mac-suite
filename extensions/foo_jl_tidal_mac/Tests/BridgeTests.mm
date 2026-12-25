//
//  BridgeTests.mm
//  foo_jl_tidal_mac
//
//  The Foundation names of core's constants, and text on its way between both.
//

#import "../src/API/TidalConstants.h"
#import "../src/Core/BrowserState.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalErrors.h"
#include "TestHarness.h"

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
    CHECK_STREQ(([NSString stringWithFormat:kTidalPlaybackInfoEndpoint, @"77"]),
                 @"/v1/tracks/77/playbackinfopostpaywall", "playback info path");
    CHECK_STREQ(([NSString stringWithFormat:kTidalTrackMetadataEndpoint, @"77"]), @"/v1/tracks/77", "track path");
    CHECK_STREQ(([NSString stringWithFormat:kTidalTrackRadioEndpoint, @"77"]), @"/v1/tracks/77/radio", "radio path");
    CHECK_STREQ(kTidalAPIv2BaseURL, @"https://api.tidal.com/v2", "v2 base");
    CHECK_STREQ(kTidalAPIBaseURL, @"https://api.tidal.com", "v1 base");
    CHECK_STREQ(kTidalOpenAPIBaseURL, @"https://openapi.tidal.com/v2", "public API base");
    CHECK_STREQ(kTidalAuthBaseURL, @"https://auth.tidal.com", "sign-in base");
    CHECK_STREQ(kTidalDeviceAuthEndpoint, @"/v1/oauth2/device_authorization", "device code path");
    CHECK_STREQ(kTidalTokenEndpoint, @"/v1/oauth2/token", "token path");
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

int main(void) {
    @autoreleasepool {
        testDates();
        testLists();
        testConstants();
        testQuality();
        testErrors();
    }
    return testHarnessFinish("Bridge");
}
