//
//  Session.cpp
//

#include "tidal/Session.h"

JL_COMPONENT_BEGIN(tidal)

WallTime expiryAfter(double seconds, WallTime now) { return fromUnixSeconds(unixSeconds(now) + seconds); }

bool Session::needsRefresh(WallTime now) const { return expiry <= expiryAfter(kTokenRefreshBuffer, now); }

Session Session::withAccessToken(std::string token, double expiresIn, WallTime now) const {
    Session copy = *this;
    copy.accessToken = std::move(token);
    copy.expiry = expiryAfter(expiresIn, now);
    return copy;
}

Session Session::filled(const std::optional<std::string> &newUserId,
                        const std::optional<std::string> &newCountryCode) const {
    Session copy = *this;
    if (!userId || userId->empty()) copy.userId = newUserId;
    if (!countryCode || countryCode->empty()) copy.countryCode = newCountryCode;
    return copy;
}

JL_COMPONENT_END
