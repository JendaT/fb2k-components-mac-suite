//
//  ApiUrls.h
//
//  Percent-encoding and forms as the API's requests need them
//

#pragma once

#include "tidal/PKCEAuth.h"

JL_COMPONENT_BEGIN(tidal)

/// A value for an application/x-www-form-urlencoded body: what a query may
/// have, without the characters that break form parsing: "&" (pair separator),
/// "+" (decodes to space), "?" and "/". "=" stays: servers split each pair on
/// the first one, so base64 padding in the client secret is safe.
std::string formEncode(std::string_view value);

/// A value inside a URL's query. Also without "=", so a crafted value (a
/// malicious ISRC tag read from a local file) cannot add parameters to an
/// authenticated request.
std::string queryValueEncode(std::string_view value);

/// name=value pairs, both encoded.
std::string formBody(const FormFields &fields);

/// `url` with a countryCode parameter, unless its query has one. The query is
/// taken as it is: decoding it would turn a "%2B" in a search term into "+",
/// which the server reads as a space.
std::string withCountryCode(std::string url, std::string_view countryCode);

JL_COMPONENT_END
