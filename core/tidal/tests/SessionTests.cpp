// Expiry and the time to refresh, and what a session keeps when its tokens change.
#include "tidal/Session.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

namespace {

const WallTime now = fromUnixSeconds(1778307200);

Session session(double expiresIn) { return {.accessToken = "tok", .refreshToken = "ref", .expiry = expiryAfter(expiresIn, now)}; }

}

TEST(fresh) {
    CHECK(!session(3600).isExpired(now));
    CHECK(!session(3600).needsRefresh(now));
    CHECK(session(3600).isValid(now));
}

TEST(nearExpiry) {
    CHECK(!session(100).isExpired(now));
    CHECK(session(100).needsRefresh(now));
    CHECK(session(100).isValid(now));
}

TEST(expired) {
    CHECK(session(-10).isExpired(now));
    CHECK(session(-10).needsRefresh(now));
    CHECK(!session(-10).isValid(now));
}

TEST(limits) {
    CHECK(session(0).isExpired(now));
    CHECK(!session(0.001).isExpired(now));
    CHECK(session(kTokenRefreshBuffer).needsRefresh(now));
    CHECK(!session(kTokenRefreshBuffer + 0.001).needsRefresh(now));
}

// WallTime ends after some 292,000 years; a longer lifetime must not wrap into the past.
TEST(absurdLifetime) {
    for (const double seconds : {1e13, 1e17, 1e30}) {
        CHECK(session(seconds).isValid(now));
        CHECK(!session(seconds).needsRefresh(now));
    }
    CHECK(session(1e17).expiry == session(1e30).expiry);
    CHECK(session(-1e30).isExpired(now));
}

TEST(emptyToken) {
    Session s = session(3600);
    s.accessToken.clear();
    CHECK(!s.isValid(now));
}

TEST(newTokenKeepsIdentity) {
    Session s = session(-10);
    s.userId = "u1";
    s.username = "name";
    s.countryCode = "CZ";
    const Session updated = s.withAccessToken("new", 3600, now);
    CHECK_EQ(updated.accessToken, "new");
    CHECK_EQ(updated.refreshToken, "ref");
    CHECK(updated.userId == "u1");
    CHECK(updated.username == "name");
    CHECK(updated.countryCode == "CZ");
    CHECK(updated.isValid(now));
    CHECK(!s.isValid(now));
}

TEST(clientKind) {
    CHECK(session(3600).clientKind == ClientKind::DeviceCode);
    Session browser = session(3600);
    browser.clientKind = ClientKind::Pkce;
    browser.userId = "u";
    browser.countryCode = "CZ";
    CHECK(browser.withAccessToken("t2", 3600, now).clientKind == ClientKind::Pkce);
    const Session filled = browser.filled("other", "US");
    CHECK(filled.clientKind == ClientKind::Pkce);
    CHECK(filled.userId == "u");
    CHECK(filled.countryCode == "CZ");
}

TEST(filling) {
    Session s = session(3600);
    s.userId = "";
    const Session filled = s.filled("id", std::nullopt);
    CHECK(filled.userId == "id");
    CHECK(!filled.countryCode);
    CHECK(filled.expiry == s.expiry);
}
