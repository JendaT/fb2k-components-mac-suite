// The stored format of the refresh token, and what is where. Which stored thing is written, kept or cleared when is in
// AuthFlowTests.cpp.
#include "tidal/SessionStore.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::tidal;

namespace {

struct Details final : DetailStore {
    std::map<std::string, std::string> strings;
    std::map<std::string, WallTime> times;

    std::optional<std::string> getString(const std::string &key) override {
        return strings.contains(key) ? std::optional(strings.at(key)) : std::nullopt;
    }
    void setString(const std::string &key, const std::string &value) override { strings[key] = value; }
    std::optional<WallTime> getTime(const std::string &key) override { return times.contains(key) ? std::optional(times.at(key)) : std::nullopt; }
    void setTime(const std::string &key, WallTime value) override { times[key] = value; }
    void erase(const std::string &key) override {
        strings.erase(key);
        times.erase(key);
    }
};

struct Fixture {
    std::shared_ptr<MemorySecrets> secrets = std::make_shared<MemorySecrets>();
    std::shared_ptr<Details> details = std::make_shared<Details>();
    SessionStore store{secrets, details, "the safe"};
    WallTime now = fromUnixSeconds(1'700'000'000);

    std::optional<Session> load() {
        return store.load([] { return std::optional<std::string>("NZ"); }, now);
    }
};

Session session() {
    return {.accessToken = "a1",
            .refreshToken = "r1",
            .expiry = fromUnixSeconds(1'700'003'600),
            .userId = "7",
            .username = "ada",
            .email = "ada@example.com",
            .countryCode = "CZ",
            .clientKind = ClientKind::Pkce};
}

/// The token and "pkce" or "device"; "-" for none.
std::string read(std::string_view secret) {
    const auto token = readRefreshSecret(secret);
    return token ? token->token + (token->clientKind == ClientKind::Pkce ? " pkce" : " device") : "-";
}

}

TEST(refreshSecretIsWrittenAsBefore) {
    CHECK_EQ(refreshSecret("rt-pkce", ClientKind::Pkce), R"({"kind":"pkce","rt":"rt-pkce"})");
    CHECK_EQ(refreshSecret("rt-dev", ClientKind::DeviceCode), R"({"kind":"device","rt":"rt-dev"})");
    CHECK_EQ(refreshSecret("a\"b\\c/d+e=", ClientKind::Pkce), R"({"kind":"pkce","rt":"a\"b\\c\/d+e="})");
}

TEST(refreshSecretRoundTrip) {
    CHECK_EQ(read(refreshSecret("rt-pkce", ClientKind::Pkce)), "rt-pkce pkce");
    CHECK_EQ(read(refreshSecret("rt-dev", ClientKind::DeviceCode)), "rt-dev device");
    for (const char *odd : {"a\"b\\c/d+e=", "\n\t\x01", "\xC5\x99\xF0\x9F\x8E\xB5", "{\"rt\":\"x\"}"}) {
        CHECK_EQ(read(refreshSecret(odd, ClientKind::Pkce)), std::string(odd) + " pkce");
    }
}

TEST(plainTokenIsOfTheDeviceCodeClient) {
    CHECK_EQ(read("eyJhbGciOi.payload.sig"), "eyJhbGciOi.payload.sig device");
    CHECK_EQ(read("{not json"), "{not json device");
    CHECK_EQ(read(" {\"rt\":\"x\"}"), " {\"rt\":\"x\"} device");
    CHECK_EQ(read("[1]"), "[1] device");
}

TEST(noUsableToken) {
    CHECK_EQ(read(""), "-");
    CHECK_EQ(read(R"({"kind":"pkce"})"), "-");
    CHECK_EQ(read(R"({"rt":42})"), "-");
    CHECK_EQ(read(R"({"rt":""})"), "-");
    CHECK_EQ(read(R"({"rt":null,"kind":"pkce"})"), "-");
    CHECK_EQ(read("{}"), "-");
}

TEST(unknownClientIsTheDeviceCodeOne) {
    CHECK_EQ(read(R"({"rt":"x","kind":"other"})"), "x device");
    CHECK_EQ(read(R"({"rt":"x","kind":1})"), "x device");
    CHECK_EQ(read(R"({"rt":"x"})"), "x device");
    CHECK_EQ(read(R"({"rt":"x","kind":"PKCE"})"), "x device");
}

// Another name signs every user out.
TEST(whatIsWhere) {
    Fixture f;
    CHECK(f.store.save(session()));
    CHECK_EQ(f.secrets->load("access_token").value(), "a1");
    CHECK_EQ(f.secrets->load("refresh_token").value(), R"({"kind":"pkce","rt":"r1"})");
    CHECK(f.details->times == (std::map<std::string, WallTime>{{"com.foobar2000.tidal.token_expiry", fromUnixSeconds(1'700'003'600)}}));
    CHECK(f.details->strings == (std::map<std::string, std::string>{{"com.foobar2000.tidal.user_id", "7"},
                                                                    {"com.foobar2000.tidal.username", "ada"},
                                                                    {"com.foobar2000.tidal.email", "ada@example.com"},
                                                                    {"com.foobar2000.tidal.country_code", "CZ"}}));
}

TEST(sessionComesBack) {
    Fixture f;
    CHECK(f.store.save(session()));
    const auto loaded = f.load();
    CHECK(loaded.has_value());
    if (!loaded) return;
    CHECK_EQ(loaded->accessToken, "a1");
    CHECK_EQ(loaded->refreshToken, "r1");
    CHECK(loaded->expiry == session().expiry);
    CHECK_EQ(loaded->userId.value_or("-"), "7");
    CHECK_EQ(loaded->username.value_or("-"), "ada");
    CHECK_EQ(loaded->email.value_or("-"), "ada@example.com");
    CHECK_EQ(loaded->countryCode.value_or("-"), "CZ");
    CHECK(loaded->clientKind == ClientKind::Pkce);

    f.now = fromUnixSeconds(1'700'009'000);
    CHECK(f.load()->expiry == f.now);  // over long ago: over now
    f.store.clear();
    CHECK(!f.load());
    CHECK(f.details->times.empty());
    CHECK_EQ(f.details->strings.size(), 1u);  // the system's country again
}

TEST(brokenSecretIsNone) {
    Fixture f;
    CHECK(f.store.save(session()));
    CHECK(f.secrets->save("access_token", "a\xFF"));
    CHECK(!f.load());
    CHECK(f.secrets->save("access_token", "a1"));
    CHECK(f.load().has_value());
    CHECK(f.secrets->save("refresh_token", "r\xFF"));
    CHECK(!f.load());
    f.secrets->setLocked(true);
    CHECK(!f.load());
}

TEST(emptyAccessTokenErasesNothing) {
    Fixture f;
    CHECK(f.store.save(session()));
    Session next = session();
    next.accessToken = "";
    CHECK(f.store.save(next));
    CHECK_EQ(f.secrets->load("access_token").value(), "a1");
    next.refreshToken = "";
    CHECK(!f.store.save(next));
    CHECK_EQ(f.secrets->load("refresh_token").value(), R"({"kind":"pkce","rt":"r1"})");
}
