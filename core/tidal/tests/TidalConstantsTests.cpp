#include "tidal/BrowserState.h"
#include "tidal/TidalConstants.h"
#include "tidal/TidalErrors.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(qualityNumbersAreStored) {
    CHECK_EQ(int(Quality::Low), 0);
    CHECK_EQ(int(Quality::High), 1);
    CHECK_EQ(int(Quality::Lossless), 2);
    CHECK_EQ(int(Quality::HiRes), 3);
    CHECK_EQ(int(Quality::HiResLossless), 4);
}

TEST(qualityNames) {
    const char* const names[] = {"LOW", "HIGH", "LOSSLESS", "HI_RES", "HI_RES_LOSSLESS"};
    for (int i = 0; i < 5; ++i) {
        CHECK_EQ(qualityName(Quality(i)), names[i]);
        CHECK(qualityFromName(names[i]) == Quality(i));
    }
    CHECK_EQ(qualityName(Quality(5)), "");
    CHECK_EQ(qualityName(Quality(-1)), "");
    for (const char* other : {"", "low", "LOW ", "HI_RES_", "MASTER"}) CHECK(!qualityFromName(other));
}

TEST(clientsStayTogether) {
    CHECK_EQ(int(ClientKind::DeviceCode), 0);
    CHECK_EQ(int(ClientKind::Pkce), 1);
    CHECK_EQ(clientId(ClientKind::DeviceCode), kClientId);
    CHECK_EQ(clientSecret(ClientKind::DeviceCode), kClientSecret);
    CHECK_EQ(clientLogName(ClientKind::DeviceCode), "device code");
    CHECK_EQ(clientId(ClientKind::Pkce), kPkceClientId);
    CHECK_EQ(clientSecret(ClientKind::Pkce), kPkceClientSecret);
    CHECK_EQ(clientLogName(ClientKind::Pkce), "browser (PKCE)");
}

// Another service or account name signs every user out.
TEST(keychainNames) {
    CHECK_EQ(kKeychainService, "com.foobar2000.tidal");
    CHECK_EQ(kKeychainAccessTokenKey, "access_token");
    CHECK_EQ(kKeychainRefreshTokenKey, "refresh_token");
}

TEST(metadataFields) {
    CHECK_EQ(kMetadataQuality, "TIDAL_QUALITY");
    CHECK_EQ(kMetadataTrackId, "TIDAL_TRACK_ID");
}

TEST(addresses) {
    CHECK_EQ(kAuthBaseUrl, "https://auth.tidal.com");
    CHECK_EQ(kDeviceAuthPath, "/v1/oauth2/device_authorization");
    CHECK_EQ(kTokenPath, "/v1/oauth2/token");
    CHECK_EQ(kApiBaseUrl, "https://api.tidal.com");
    CHECK_EQ(kApiV2BaseUrl, "https://api.tidal.com/v2");
    CHECK_EQ(kOpenApiBaseUrl, "https://openapi.tidal.com/v2");
}

TEST(timings) {
    CHECK_EQ(kDeviceCodePollInterval, 5.0);
    CHECK_EQ(kStreamCacheTtl, 900.0);
    CHECK_EQ(kTokenRefreshBuffer, 300.0);
}

TEST(errorsThatEndTheSession) {
    int terminal = 0, retryable = 0;
    for (int code = 0; code < 1000; ++code) {
        terminal += isTerminalAuthFailure(ErrorCode(code));
        retryable += isRetryable(ErrorCode(code));
    }
    CHECK_EQ(terminal, 2);
    CHECK_EQ(retryable, 4);
    CHECK(isTerminalAuthFailure(ErrorCode(103)));
    CHECK(isTerminalAuthFailure(ErrorCode(105)));
    for (int code : {200, 202, 203, 302}) CHECK(isRetryable(ErrorCode(code)));
}

TEST(segmentsOfThePanel) {
    CHECK_EQ(int(PanelMode::Library), 1);
    CHECK_EQ(int(SearchType::Tracks), 0);
    CHECK_EQ(int(SearchType::Albums), 1);
    CHECK_EQ(int(SearchType::Artists), 2);
    CHECK_EQ(int(LibrarySection::Playlists), 2);
}
