//
//  PKCEAuth.cpp
//

#include "tidal/PKCEAuth.h"

#include "common/Codec.h"
#include "common/Text.h"
#include "common/Url.h"
#include "tidal/CharacterSets.h"
#include "tidal/TextRules.h"
#include <algorithm>
#include <exception>

JL_COMPONENT_BEGIN(tidal)

static ByteView bytesOf(std::string_view s) {
    return {reinterpret_cast<const std::uint8_t *>(s.data()), s.size()};
}

PkceState::PkceState(std::string v, std::string key, WallTime created)
    : verifier(std::move(v)), challenge(codeChallenge(verifier)), uniqueKey(std::move(key)), createdAt(created) {}

std::optional<PkceState> newPkceState(WallTime now) {
    std::uint8_t verifier[32], key[8];
    try {
        randomBytes(verifier);
        randomBytes(key);
    } catch (const std::exception &) {
        return std::nullopt;
    }
    return PkceState(base64Url(verifier), hexLower(key), now);
}

std::string codeChallenge(std::string_view verifier) {
    const bool isAscii = std::ranges::all_of(verifier, [](char c) { return static_cast<unsigned char>(c) < 0x80; });
    return base64Url(sha256(isAscii ? bytesOf(verifier) : ByteView()));
}

std::string authorizeUrl(const PkceState &state) {
    const FormFields fields = {
        {"response_type", "code"},
        {"redirect_uri", std::string(kPkceRedirectUri)},
        {"client_id", std::string(kPkceClientId)},
        {"lang", "EN"},
        {"appMode", "android"},
        {"client_unique_key", state.uniqueKey},
        {"code_challenge", state.challenge},
        {"code_challenge_method", "S256"},
        {"restrict_signup", "true"},
    };
    std::string url(kPkceAuthorizeUrl);
    char separator = '?';
    for (const auto &[name, value] : fields) {
        url += separator + name + "=" + url::encode(value, url::Allowed::Unreserved);
        separator = '&';
    }
    return url;
}

FormFields exchangeFields(std::string_view code, const PkceState &state) {
    return {
        {"code", std::string(code)},
        {"client_id", std::string(kPkceClientId)},
        {"grant_type", "authorization_code"},
        {"redirect_uri", std::string(kPkceRedirectUri)},
        {"scope", std::string(kPkceScopes)},
        {"code_verifier", state.verifier},
        {"client_unique_key", state.uniqueKey},
    };
}

FormFields refreshFields(std::string_view refreshToken, ClientKind kind) {
    const std::string token(refreshToken), id(clientId(kind)), secret(clientSecret(kind));
    if (kind == ClientKind::Pkce) {
        return {{"grant_type", "refresh_token"}, {"refresh_token", token}, {"client_id", id}, {"client_secret", secret}};
    }
    // Unchanged from before the browser sign-in existed.
    return {{"client_id", id},
            {"client_secret", secret},
            {"refresh_token", token},
            {"grant_type", "refresh_token"},
            {"scope", std::string(kOAuthScopes)}};
}

ClientKind otherClientKind(ClientKind kind) {
    return kind == ClientKind::Pkce ? ClientKind::DeviceCode : ClientKind::Pkce;
}

// MARK: Pasted text

static std::string_view trimPasted(std::string_view text) {
    constexpr std::string_view junk = "\"'<>`";
    std::string_view s = text::trim(text);
    s.remove_prefix(std::min(s.find_first_not_of(junk), s.size()));
    s = s.substr(0, s.find_last_not_of(junk) + 1);
    return text::trim(s);
}

static bool isTidalHost(std::string_view encodedHost) {
    const std::string host = text::lower(url::decode(encodedHost).value_or(""));
    return host == "tidal.com" || host.ends_with(".tidal.com");
}

static std::string decodedOrRaw(std::string_view s) {
    return url::decode(s).value_or(std::string(s));
}

// First non-empty "code" in a query string (no leading '?'). A malformed
// escape stays as it is: pasted text is exactly where those turn up.
static std::string codeFromQuery(std::string_view query) {
    for (const std::string_view pair : splitText(query, "&")) {
        const auto equals = text::find(pair, "=", 0);
        if (!equals || decodedOrRaw(pair.substr(0, equals->at)) != "code") continue;
        std::string value = decodedOrRaw(pair.substr(equals->at + 1));
        if (!value.empty()) return value;
    }
    return {};
}

static bool isPlausibleCode(std::string_view code) {
    if (code.empty() || text::utf16Length(code) > 4096) return false;
    for (std::size_t at = 0; at < code.size();) {
        const char32_t c = readCharacter(code, at);
        if (c == ' ' || isControl(c)) return false;
    }
    return true;
}

static bool isScheme(std::string_view s) {
    const auto isLetter = [](char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); };
    return !s.empty() && isLetter(s[0]) && std::ranges::all_of(s, [&](char c) {
        return isLetter(c) || (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.';
    });
}

// NSURLComponents escapes each "%" of a part again if anything else in that part needs escaping. NSURL doesn't, and
// `cleaned` comes from its rules.
static std::string escapedLikeComponents(std::string_view raw, const std::string &cleaned) {
    return raw == cleaned ? cleaned : url::encode(raw, url::Allowed::Fragment);
}

PastedCode parsePastedCode(std::string_view text, const PkceState *pending, WallTime now) {
    std::string s(trimPasted(text));
    if (s.empty()) return {PastedCodeStatus::Empty, {}};
    if (!pending) return {PastedCodeStatus::NoPendingSignIn, {}};
    const double age = std::chrono::duration<double>(now - pending->createdAt).count();
    if (age > kPkceMaxPendingAge || age < -60) return {PastedCodeStatus::Expired, {}};

    // A whole address pasted percent-encoded once (from some share sheets).
    if (!containsText(s, "://") && beginsWith(text::lower(s), "https%3a%2f%2f")) s = decodedOrRaw(s);

    // An address (with or without its scheme) has a host or path before any
    // '?'; a bare query ("code=...", "?code=...") has a '=' there or nothing.
    const auto mark = text::find(s, "?", 0);
    const std::string_view head = std::string_view(s).substr(0, mark ? mark->at : std::string_view::npos);
    const bool headIsAddress =
        !head.empty() && !containsText(head, "=") && (containsText(head, "/") || containsText(head, "."));

    std::string query, fragment;
    if (!containsText(s, "://") && !headIsAddress) {
        query = s.substr(std::min(s.find_first_not_of("?&"), s.size()));
    } else {
        std::string address = containsText(s, "://") ? s : "https://" + s;
        // NSURLComponents reads an address whose first name ends in one of these as a path, and one with a scheme of other
        // characters not at all.
        const std::size_t end = address.find_first_of(":/?#[]@");
        if (end == 0 ? address[0] != '/' : std::string_view("[]@").find(address[end]) != std::string_view::npos) {
            return {PastedCodeStatus::WrongHost, {}};
        }
        if (address[end] == ':' && !isScheme(std::string_view(address).substr(0, end))) return {PastedCodeStatus::MissingCode, {}};
        auto parts = url::splitLikeNSURL(address);
        // Spaces or other stray characters: escape them and retry once.
        if (!parts) {
            address = url::encode(address, url::Allowed::Fragment);
            parts = url::splitLikeNSURL(address);
        }
        if (!parts) return {PastedCodeStatus::MissingCode, {}};
        if (!isTidalHost(parts->host)) return {PastedCodeStatus::WrongHost, {}};
        const std::string_view whole = address, beforeFragment = whole.substr(0, whole.find('#'));
        if (parts->hasFragment) fragment = escapedLikeComponents(whole.substr(beforeFragment.size() + 1), parts->fragment);
        if (parts->hasQuery) query = escapedLikeComponents(beforeFragment.substr(beforeFragment.find('?') + 1), parts->query);
    }

    std::string code = codeFromQuery(query);
    if (code.empty()) code = codeFromQuery(fragment);
    if (!isPlausibleCode(code)) return {PastedCodeStatus::MissingCode, {}};
    return {PastedCodeStatus::Ok, std::move(code)};
}

std::string_view pastedCodeMessage(PastedCodeStatus status) {
    switch (status) {
        case PastedCodeStatus::Ok:
            return "";
        case PastedCodeStatus::Empty:
            return "Paste the address of the page TIDAL opened after you signed in.";
        case PastedCodeStatus::NoPendingSignIn:
            return "No browser sign-in is waiting. Start again with the browser sign-in button.";
        case PastedCodeStatus::Expired:
            return "This sign-in was started more than 10 minutes ago. "
                   "Start again with the browser sign-in button.";
        case PastedCodeStatus::WrongHost:
            return "That address is not on tidal.com. Copy the address of the page TIDAL "
                   "opened after you signed in.";
        case PastedCodeStatus::MissingCode:
            return "That address has no sign-in code. Copy the whole address of the page "
                   "TIDAL opened after you signed in.";
    }
    return "";
}

JL_COMPONENT_END
