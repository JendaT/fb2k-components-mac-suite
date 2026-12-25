//
//  PKCEAuth.h
//
//  The pieces of the browser sign-in (OAuth Authorization Code + PKCE, the
//  Android app's client as python-tidal's login_pkce uses it): verifier,
//  challenge, client unique key, authorize URL, token-request form fields
//  and the parser for the address the user pastes back. No network.
//
//  Protocol verified against python-tidal main tidalapi/session.py,
//  2026-11-19.
//

#pragma once

#include "common/DateTime.h"
#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

/// How long a started browser sign-in stays usable. TIDAL's codes expire
/// much sooner; this only bounds how long the verifier is kept.
inline constexpr double kPkceMaxPendingAge = 600.0;  // 10 minutes

/// The secrets of one browser sign-in attempt. Held in memory only, from
/// "Sign in with browser" until the exchange or a cancel; never logged.
struct PkceState {
    PkceState(std::string verifier, std::string uniqueKey, WallTime createdAt);
    std::string verifier, challenge, uniqueKey;
    WallTime createdAt;
};

/// A new random verifier (32 random bytes, base64url, 43 characters) and
/// unique key (16 random lowercase hex characters), created now. Nothing only
/// when the system random generator fails.
std::optional<PkceState> newPkceState(WallTime now);

/// S256: base64url(SHA256(ASCII(verifier))), no padding. A verifier that isn't
/// ASCII counts as empty.
std::string codeChallenge(std::string_view verifier);

/// login.tidal.com/authorize with the parameters python-tidal sends, in its
/// order, every value strictly percent-encoded.
std::string authorizeUrl(const PkceState &state);

/// Keys and values of a form, in the order they are sent.
using FormFields = std::vector<std::pair<std::string, std::string>>;

/// For the code exchange. No client_secret.
FormFields exchangeFields(std::string_view code, const PkceState &state);

/// For a refresh grant with the client of `kind`. DeviceCode keeps the fields
/// the component always sent (with scope); Pkce sends exactly python-tidal's
/// set, no scope.
FormFields refreshFields(std::string_view refreshToken, ClientKind kind);

/// The other client, for the one-shot invalid_client fallback.
ClientKind otherClientKind(ClientKind kind);

/// Outcome of parsing the pasted address. The numbers are in the log.
enum class PastedCodeStatus : int {
    Ok = 0,
    Empty,
    NoPendingSignIn,
    Expired,
    WrongHost,
    MissingCode,
};

struct PastedCode {
    PastedCodeStatus status = PastedCodeStatus::Empty;
    std::string code;   // only with Ok
};

/// Extract the authorization code from what the user pasted: a full
/// redirect address, one without the scheme, or just its query
/// ("code=...", "?code=..."). Surrounding whitespace, quotes and angle
/// brackets are ignored. Only `code` is taken; every other parameter is
/// ignored. A full address must be on tidal.com or a subdomain of it.
/// The pending state must exist and be at most kPkceMaxPendingAge old
/// at `now`.
PastedCode parsePastedCode(std::string_view text, const PkceState *pending, WallTime now);

/// Plain-language message for a status other than Ok.
std::string_view pastedCodeMessage(PastedCodeStatus status);

JL_COMPONENT_END
