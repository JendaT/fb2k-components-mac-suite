//
//  KeychainCodecTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for the stored refresh-token format: JSON {"rt","kind"} round
//  trip, legacy plain values loading as DeviceCode, and an absent value
//  meaning no token. Pure: only the codec methods are called, never the
//  Keychain itself. The kind lives in the refresh-token item, so the item
//  deleteAllTokens removes takes the kind with it; the absent-value case
//  below is what the next load sees.
//

#import <Foundation/Foundation.h>
#import "../src/Core/KeychainHelper.h"
#include "TestHarness.h"

typedef JLTidalKeychainHelper KH;

static void testRoundTrip(void) {
    JLTidalClientKind kind = JLTidalClientKindDeviceCode;
    NSString *stored = [KH encodedRefreshValueForToken:@"rt-pkce" clientKind:JLTidalClientKindPKCE];
    CHECK([stored hasPrefix:@"{"], "stored as a JSON object");
    CHECK([stored containsString:@"\"kind\":\"pkce\""], "kind written as pkce");
    CHECK_STREQ([KH decodeRefreshValue:stored clientKind:&kind], @"rt-pkce", "PKCE token round trip");
    CHECK_EQ(kind, JLTidalClientKindPKCE, "PKCE kind round trip");

    kind = JLTidalClientKindPKCE;
    stored = [KH encodedRefreshValueForToken:@"rt-dev" clientKind:JLTidalClientKindDeviceCode];
    CHECK([stored containsString:@"\"kind\":\"device\""], "kind written as device");
    CHECK_STREQ([KH decodeRefreshValue:stored clientKind:&kind], @"rt-dev", "device token round trip");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "device kind round trip");

    // Tokens with JSON-significant characters survive.
    NSString *odd = @"a\"b\\c/d+e=";
    stored = [KH encodedRefreshValueForToken:odd clientKind:JLTidalClientKindPKCE];
    CHECK_STREQ([KH decodeRefreshValue:stored clientKind:&kind], odd, "escaping round trip");
}

static void testLegacyAndAbsent(void) {
    JLTidalClientKind kind = JLTidalClientKindPKCE;
    CHECK_STREQ([KH decodeRefreshValue:@"eyJhbGciOi.payload.sig" clientKind:&kind],
                @"eyJhbGciOi.payload.sig", "legacy plain value returned as is");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "legacy plain value is a device-code session");

    kind = JLTidalClientKindPKCE;
    CHECK([KH decodeRefreshValue:nil clientKind:&kind] == nil, "no stored value -> no token");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "no stored value -> DeviceCode (kind gone with the item)");

    kind = JLTidalClientKindPKCE;
    CHECK([KH decodeRefreshValue:@"" clientKind:&kind] == nil, "empty value -> no token");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "empty value -> DeviceCode");

    CHECK([KH decodeRefreshValue:@"{\"kind\":\"pkce\"}" clientKind:&kind] == nil,
          "JSON without rt -> no token");
    CHECK([KH decodeRefreshValue:@"{\"rt\":42}" clientKind:&kind] == nil, "non-string rt -> no token");

    kind = JLTidalClientKindPKCE;
    CHECK_STREQ([KH decodeRefreshValue:@"{\"rt\":\"x\",\"kind\":\"other\"}" clientKind:&kind], @"x",
                "unknown kind keeps the token");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "unknown kind -> DeviceCode");

    kind = JLTidalClientKindPKCE;
    CHECK_STREQ([KH decodeRefreshValue:@"{not json" clientKind:&kind], @"{not json",
                "unparseable brace value treated as a legacy token");
    CHECK_EQ(kind, JLTidalClientKindDeviceCode, "unparseable -> DeviceCode");
}

int main(void) {
    @autoreleasepool {
        testRoundTrip();
        testLegacyAndAbsent();
    }
    return testHarnessFinish("KeychainCodec");
}
