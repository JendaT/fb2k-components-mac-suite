//
//  AtProtoProtocol.h
//  foo_jl_scrobble_mac
//
//  Pure teal.fm requests and replies. teal.fm has no server of its own to
//  submit to: a play is a record written to the user's AT Protocol account.
//

#pragma once

#include "scrobble/Backend.h"
#include "scrobble/ServiceHttp.h"

JL_COMPONENT_BEGIN(scrobble)
namespace AtProto {

/// fm.teal.feed.play record, or nothing when teal.fm can't store the names
std::optional<Json> playRecord(const Track& track, const ClientInfo& client);

/// Record key made from start time, artist and title: sending the same play
/// again addresses the same record instead of adding a second one
std::string recordKey(const Track& track);

/// "name.bsky.social" as typed, or nothing if it isn't a full handle
std::optional<std::string> handleFrom(std::string_view typed);

/// The account's server from its identity document, if the document belongs
/// to `did` and lists `handle`
std::optional<std::string> serverFromIdentity(const Json& document, const std::string& did, const std::string& handle);

/// Where the identity document of a DID is published
std::optional<std::string> identityUrl(const std::string& did);

/// `reply`: null if it wasn't a JSON object
SubmitResult resultFor(int status, const Json& reply, const Headers& headers, WallTime now);

/// The access token is no longer good; the app password may still be
bool needsNewSession(int status, const Json& reply);

} // namespace AtProto
JL_COMPONENT_END
