//
//  ServiceInfo.h
//  foo_jl_scrobble_mac
//
//  The scrobbling services: their names, protocols and what they allow
//

#pragma once

#include "common/Collections.h"
#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)

enum class ServiceProtocol { LastFm, GnuFm, ListenBrainz, AtProto, Pleroma };

/// How a service is connected; decides what the connect dialog asks for
enum class SignInKind {
    Browser,                                        // Last.fm protocol: approve in the browser
    Token,                                          // paste a token
    HandlePassword                                  // handle and app password
};

struct ServiceInfo {
    const char* id;                                 // stored in the names of its settings, secrets and queue
    const char* name;
    ServiceProtocol protocol;
    const char* server;                             // null: the user enters it
    const char* pathSuffix;                         // appended to an entered address
    std::size_t maxBatch;
    const char* secretLabel;                        // field label and hint for the connect dialog
    const char* hint;
    const char* helpUrl;                            // page where the user finds the token
    double requestsPerSecond, burst;

    bool isLastFm() const { return protocol == ServiceProtocol::LastFm; }
    bool needsServer() const { return !server && protocol != ServiceProtocol::AtProto; }
    SignInKind signInKind() const {
        switch (protocol) {
            case ServiceProtocol::LastFm:
            case ServiceProtocol::GnuFm: return SignInKind::Browser;
            case ServiceProtocol::AtProto: return SignInKind::HandlePassword;
            case ServiceProtocol::ListenBrainz:
            case ServiceProtocol::Pleroma: break;
        }
        return SignInKind::Token;
    }
    /// The name of the queue's file, without an extension. Last.fm keeps the file it had before there were other services.
    std::string queueName() const { return isLastFm() ? "scrobble_cache" : std::string("scrobble_queue_") + id; }
};

// ListenBrainz and Koito read whole batches. Rocksky skips them, and Maloja
// stops at the first play it already has, so those get one play at a time,
// as does a server we know nothing about.
// Libre.fm blocks clients after a few quick requests. Rocksky silently skips a
// second play of a track within 30 seconds.
inline constexpr ServiceInfo kServices[] = {
    {"lastfm", "Last.fm", ServiceProtocol::LastFm, "https://www.last.fm", nullptr, 0, nullptr, nullptr, nullptr,
     LastFm::kTokensPerSecond, LastFm::kBurstCapacity},
    {"librefm", "Libre.fm", ServiceProtocol::GnuFm, "https://libre.fm", nullptr, 0, nullptr, nullptr, nullptr, 0.2, 2},
    {"listenbrainz", "ListenBrainz", ServiceProtocol::ListenBrainz, "https://api.listenbrainz.org", nullptr, 50,
     "User token", "The token is on your ListenBrainz settings page.", "https://listenbrainz.org/settings/", 1, 20},
    {"rocksky", "Rocksky", ServiceProtocol::ListenBrainz, "https://audioscrobbler.rocksky.app", nullptr, 1,
     "API key", "Create an API key on Rocksky's API Applications page.", "https://rocksky.app/apikeys", 1 / 31.0, 1},
    {"tealfm", "teal.fm", ServiceProtocol::AtProto, nullptr, nullptr, 0,
     "App password", "Plays are stored publicly in your Bluesky (AT Protocol) account. "
     "Use an app password, not your account password.", "https://bsky.app/settings/app-passwords", 1, 20},
    {"maloja", "Maloja", ServiceProtocol::ListenBrainz, nullptr, "/apis/listenbrainz", 1,
     "API key", "The address of your Maloja server and one of its API keys.", nullptr, 1, 20},
    {"koito", "Koito", ServiceProtocol::ListenBrainz, nullptr, "/apis/listenbrainz", 50,
     "API key", "The address of your Koito server and an API key from its settings.", nullptr, 1, 20},
    {"pleroma", "Pleroma", ServiceProtocol::Pleroma, nullptr, nullptr, 0,
     "Access token", "Pleroma takes no play time, so plays that can't be sent within 10 minutes are dropped.", nullptr, 1, 20},
    {"customlb", "Other ListenBrainz server", ServiceProtocol::ListenBrainz, nullptr, nullptr, 1,
     "Token", "The ListenBrainz API address of the server, without the final /1.", nullptr, 1, 20},
    {"customgnufm", "Other GNU FM server", ServiceProtocol::GnuFm, nullptr, nullptr, 0,
     nullptr, "The address of a server running GNU FM.", nullptr, 0.2, 2},
};

JL_COMPONENT_END
