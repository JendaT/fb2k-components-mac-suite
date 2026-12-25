//
//  PKCEAuthTests.cpp
//
//  Unit tests for the browser sign-in's pure parts: verifier, S256
//  challenge (RFC 7636 appendix B), unique key, authorize URL, token form
//  fields, client selection per session kind, and the pasted-address parser.
//

#include "tidal/PKCEAuth.h"
#include "common/Codec.h"
#include "common/Url.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

static const WallTime t0 = fromUnixSeconds(1700000000);

static PkceState fixedState() {
    return {"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", "0123456789abcdef", t0};
}

static bool onlyCharacters(std::string_view s, std::string_view alphabet) {
    return s.find_first_not_of(alphabet) == std::string_view::npos;
}

static std::string valueOf(const FormFields &fields, std::string_view name) {
    for (const auto &[key, value] : fields) if (key == name) return value;
    return "(none)";
}

TEST(newState) {
    const auto first = newPkceState(t0), second = newPkceState(t0);
    CHECK(first.has_value());
    CHECK_EQ(first->verifier.size(), 43);  // 32 bytes base64url without padding is 43 characters
    CHECK(onlyCharacters(first->verifier, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"));
    CHECK(first->verifier != second->verifier);  // two verifiers differ
    CHECK_EQ(first->uniqueKey.size(), 16);
    CHECK(onlyCharacters(first->uniqueKey, "0123456789abcdef"));  // unique key is lowercase hex
    CHECK(first->uniqueKey != second->uniqueKey);
    CHECK_EQ(first->challenge, codeChallenge(first->verifier));  // state carries the challenge of its verifier
    CHECK(first->createdAt == t0);
}

TEST(challengeVector) {
    // RFC 7636 appendix B
    CHECK_EQ(codeChallenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM");
    CHECK_EQ(base64Url(Bytes{0xfb, 0xff}), "-_8");  // base64url maps + and / and drops padding
}

TEST(authorizeAddress) {
    const PkceState state = fixedState();
    const std::string address = authorizeUrl(state);
    const auto parts = url::split(address);
    CHECK(parts.has_value());
    CHECK_EQ(parts->scheme, "https");
    CHECK_EQ(parts->host, "login.tidal.com");
    CHECK_EQ(parts->path, "/authorize");

    // python-tidal's parameters, in its order, nothing else
    const url::Query expected = {
        {"response_type", "code"},
        {"redirect_uri", "https://tidal.com/android/login/auth"},
        {"client_id", "6BDSRdpK9hqEBTgU"},
        {"lang", "EN"},
        {"appMode", "android"},
        {"client_unique_key", "0123456789abcdef"},
        {"code_challenge", "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"},
        {"code_challenge_method", "S256"},
        {"restrict_signup", "true"},
    };
    const url::Query query = url::parseQuery(parts->query);
    CHECK_EQ(query.size(), expected.size());
    for (std::size_t i = 0; i < query.size() && i < expected.size(); ++i) {
        CHECK_EQ(query[i].first, expected[i].first);
        CHECK_EQ(query[i].second, expected[i].second);
    }
    // redirect_uri strictly percent-encoded, like python's urlencode
    CHECK(address.find("redirect_uri=https%3A%2F%2Ftidal.com%2Fandroid%2Flogin%2Fauth") != std::string::npos);
    CHECK(address.find(state.verifier) == std::string::npos);  // verifier never in the URL
    CHECK(address.find("client_secret") == std::string::npos);  // no secret in the URL
}

TEST(exchangeForm) {
    const FormFields expected = {
        {"code", "the-code"},
        {"client_id", "6BDSRdpK9hqEBTgU"},
        {"grant_type", "authorization_code"},
        {"redirect_uri", "https://tidal.com/android/login/auth"},
        {"scope", "r_usr+w_usr+w_sub"},
        {"code_verifier", "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"},
        {"client_unique_key", "0123456789abcdef"},
    };
    const FormFields fields = exchangeFields("the-code", fixedState());
    CHECK(fields == expected);  // exactly as python-tidal sends them
    CHECK_EQ(valueOf(fields, "client_secret"), "(none)");
}

TEST(refreshFormPerKind) {
    const FormFields browser = {
        {"grant_type", "refresh_token"},
        {"refresh_token", "rt"},
        {"client_id", "6BDSRdpK9hqEBTgU"},
        {"client_secret", "xeuPmY7nbpZ9IIbLAcQ93shka1VNheUAqN6IcszjTG8="},
    };
    CHECK(refreshFields("rt", ClientKind::Pkce) == browser);  // python-tidal's four fields, no scope

    const FormFields device = {
        {"client_id", "fX2JxdmntZWK0ixT"},
        {"client_secret", "1Nn9AfDAjxrgJFJbKNWLeAyKGVGmINuXPPLHVXAvxAg="},
        {"refresh_token", "rt"},
        {"grant_type", "refresh_token"},
        {"scope", "r_usr w_usr w_sub"},
    };
    CHECK(refreshFields("rt", ClientKind::DeviceCode) == device);  // unchanged fields, with scope

    CHECK(otherClientKind(ClientKind::Pkce) == ClientKind::DeviceCode);
    CHECK(otherClientKind(ClientKind::DeviceCode) == ClientKind::Pkce);
    CHECK_EQ(clientLogName(ClientKind::Pkce), "browser (PKCE)");
    CHECK_EQ(clientLogName(ClientKind::DeviceCode), "device code");
}

static std::string parsed(std::string_view text, double age = 30) {
    const PkceState state = fixedState();
    const PastedCode result = parsePastedCode(text, &state, t0 + std::chrono::microseconds(static_cast<std::int64_t>(age * 1e6)));
    switch (result.status) {
        case PastedCodeStatus::Ok: return "code " + result.code;
        case PastedCodeStatus::Empty: return "empty" + result.code;
        case PastedCodeStatus::NoPendingSignIn: return "not pending" + result.code;
        case PastedCodeStatus::Expired: return "expired" + result.code;
        case PastedCodeStatus::WrongHost: return "wrong host" + result.code;
        case PastedCodeStatus::MissingCode: return "no code" + result.code;
    }
    return "?";
}

TEST(pastedText) {
    CHECK_EQ(parsed("https://tidal.com/android/login/auth?code=abc123&state=na"), "code abc123");
    CHECK_EQ(parsed("https://tidal.com/android/login/auth?appMode=android&lang=EN&code=XyZ-9_&x=1"), "code XyZ-9_");
    CHECK_EQ(parsed("code=q1&state=s"), "code q1");  // query only
    CHECK_EQ(parsed("?code=q2"), "code q2");
    CHECK_EQ(parsed("tidal.com/android/login/auth?code=q3"), "code q3");  // address without scheme
    CHECK_EQ(parsed("https://tidal.com/android/login/auth?code=ab%2Bc%3D"), "code ab+c=");
    CHECK_EQ(parsed("https%3A%2F%2Ftidal.com%2Fandroid%2Flogin%2Fauth%3Fcode%3Dxyz"), "code xyz");  // encoded once
    CHECK_EQ(parsed("  <https://tidal.com/android/login/auth?code=ws1>\n"), "code ws1");
    CHECK_EQ(parsed("https://listen.TIDAL.com/login/auth?code=sub"), "code sub");  // subdomain, any case
    CHECK_EQ(parsed("https://tidal.com/android/login/auth#code=frag"), "code frag");
    CHECK_EQ(parsed("code=abc%zz"), "code abc%zz");  // malformed escape kept raw

    CHECK_EQ(parsed("https://evil.example/?code=abc"), "wrong host");
    CHECK_EQ(parsed("https://tidal.com.evil.example/?code=abc"), "wrong host");  // tidal.com as a prefix of another host
    CHECK_EQ(parsed("https://nottidal.com/?code=abc"), "wrong host");  // host merely ending in tidal.com

    CHECK_EQ(parsed("://tidal.com/?code=abc"), "wrong host");  // a path to NSURLComponents
    CHECK_EQ(parsed("x@a://tidal.com/?code=abc"), "wrong host");
    CHECK_EQ(parsed("1https://tidal.com/?code=abc"), "no code");  // no scheme, so no address

    CHECK_EQ(parsed("https://tidal.com/android/login/auth?state=x"), "no code");
    CHECK_EQ(parsed("code="), "no code");
    CHECK_EQ(parsed("https://tidal.com/android/login/auth?code=a%20b"), "no code");  // code with whitespace

    CHECK_EQ(parsed("   "), "empty");
    CHECK_EQ(parsed({}), "empty");
    CHECK(parsePastedCode("code=abc", nullptr, t0).status == PastedCodeStatus::NoPendingSignIn);
    CHECK_EQ(parsed("code=abc", 601), "expired");  // over 10 minutes old
    CHECK_EQ(parsed("code=abc", 599), "code abc");  // just under 10 minutes is fine

}

// NSURLComponents escapes a "%" again if its part has another character to escape, so the code stays as it was pasted.
TEST(pastedTextWithStrayCharacters) {
    CHECK_EQ(parsed("https://tidal.com/a#code=a%20b#x=1"), "code a%20b#x=1");
    CHECK_EQ(parsed("https://tidal.com/a#c%6fde=1#x=1"), "no code");
    CHECK_EQ(parsed("https://tidal.com/a#c%6fde=1&x=1"), "code 1");
    CHECK_EQ(parsed("https://tidal.com/a?code=a%2Bb&state=x y"), "code a%2Bb");
    CHECK_EQ(parsed("https://tidal.com/a?code=a%2Bb&state=x"), "code a+b");
    CHECK_EQ(parsed("https://tidal.com/a?code=a%2Bb#x y"), "code a+b");  // each part for itself
    CHECK_EQ(parsed("https://tidal.com/a b?code=a%2Bb"), "code a+b");
}

TEST(pastedCodeMessages) {
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::Ok), "");
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::Empty), "Paste the address of the page TIDAL opened after you signed in.");
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::NoPendingSignIn),
             "No browser sign-in is waiting. Start again with the browser sign-in button.");
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::Expired),
             "This sign-in was started more than 10 minutes ago. Start again with the browser sign-in button.");
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::WrongHost),
             "That address is not on tidal.com. Copy the address of the page TIDAL opened after you signed in.");
    CHECK_EQ(pastedCodeMessage(PastedCodeStatus::MissingCode),
             "That address has no sign-in code. Copy the whole address of the page TIDAL opened after you signed in.");
}
