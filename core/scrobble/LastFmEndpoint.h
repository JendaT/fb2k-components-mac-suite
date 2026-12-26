//
//  LastFmEndpoint.h
//  foo_jl_scrobble_mac
//
//  A server that speaks the Last.fm 2.0 protocol: Last.fm itself, or one
//  running GNU FM (Libre.fm)
//

#pragma once

#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)

struct ApiKeys {
    std::string key;
    std::string secret;
};

struct LastFmEndpoint {
    std::string apiUrl;
    std::string authUrl;
    ApiKeys keys;
    /// The secrets are "<prefix>_session" and "<prefix>_username"
    std::string secretPrefix;

    bool isLastFm() const { return secretPrefix == "lastfm"; }

    static LastFmEndpoint lastFm(ApiKeys keys) { return {LastFm::kBaseUrl, LastFm::kAuthUrl, std::move(keys), "lastfm"}; }

    /// GNU FM accepts any 32-character key, so it never gets our Last.fm key
    static LastFmEndpoint gnuFm(const std::string& server, std::string secretPrefix) {
        constexpr const char* key = "foo0jl0scrobble0foobar20000mac00";
        return {server + "/2.0/", server + "/api/auth/", {key, key}, std::move(secretPrefix)};
    }
};

JL_COMPONENT_END
