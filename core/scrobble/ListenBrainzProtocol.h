//
//  ListenBrainzProtocol.h
//  foo_jl_scrobble_mac
//
//  Pure ListenBrainz requests and replies. Also spoken by Rocksky, Maloja,
//  Koito and others, which differ in the details noted here.
//

#pragma once

#include "scrobble/Backend.h"
#include "scrobble/ServiceHttp.h"

JL_COMPONENT_BEGIN(scrobble)
namespace ListenBrainz {

/// "single" for one track, "import" for more
Json submission(std::span<const Track> tracks, const ClientInfo& client);
Json nowPlaying(const Track& track, const ClientInfo& client);

/// What a reply to submit-listens means. A 2xx status alone is not success:
/// a proxy or bot check can answer 200 with a web page.
SubmitResult resultFor(const ServiceReply& reply, std::size_t trackCount);

enum class TokenCheck {
    Valid,
    Invalid,
    Unknown                                         // the reply didn't say (listenbrainz.org may answer with a web page)
};
struct TokenReply {
    TokenCheck check = TokenCheck::Unknown;
    std::optional<std::string> username;
};
TokenReply tokenReplyFor(const ServiceReply& reply);

/// What a rejected token (401) means once validate-token has been asked: some
/// servers answer 401 for their own outages or a paused account.
SubmitResult resultForRejection(const SubmitResult& rejection, TokenCheck check);

/// A token counts as invalid only when rejected for five minutes: Koito also
/// answers 401 while its database is away, and rejected tokens are deleted
TokenCheck checkRejectedFor(TokenCheck check, double seconds);

} // namespace ListenBrainz

/// Whether a reply is a web page, so it comes from a proxy and not the service
bool isWebPage(std::string_view body);

/// Tidies a server address typed by the user: scheme required, http or https,
/// no trailing slash. `suffix` ("/apis/listenbrainz") is appended unless
/// already there; a trailing "/1" is removed. Nothing when it isn't an address.
std::optional<std::string> normalizedServer(std::string_view typed, std::string_view suffix);

/// Whether sending a token to this address would cross the internet unencrypted.
/// Matches what macOS allows an app without network exceptions, like foobar2000:
/// plain http only to this computer, private addresses, .local and bare names.
bool isServerInsecure(std::string_view server);

JL_COMPONENT_END
