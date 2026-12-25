//
//  AtProtoProtocol.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/AtProtoProtocol.h"

#include "common/Codec.h"
#include "common/Text.h"
#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)
namespace AtProto {

static constexpr std::size_t kMaxNameBytes = 256;

static bool fits(const std::string& name) { return name.size() <= kMaxNameBytes; }

static bool isLower(char c) { return c >= 'a' && c <= 'z'; }
static bool isDigit(char c) { return c >= '0' && c <= '9'; }

std::optional<Json> playRecord(const Track& track, const ClientInfo& client) {
    if (track.title.empty() || !fits(track.title) || !fits(track.artist)) return std::nullopt;

    Json artist = Json::object();
    artist.set("artistName", Json::string(track.artist));
    Json record = Json::object();
    record.set("$type", Json::string("fm.teal.feed.play"));
    record.set("trackName", Json::string(track.title));
    record.set("artists", Json::array({std::move(artist)}));
    record.set("playedTime", Json::string(iso8601(fromUnixSeconds(static_cast<double>(track.timestamp)))));
    record.set("submissionClientAgent", Json::string("foo_jl_scrobble/" + client.version + " (" + client.system + ")"));
    if (track.album && !track.album->empty() && fits(*track.album)) record.set("releaseName", Json::string(*track.album));
    if (track.duration > 0) record.set("duration", Json::integer(track.duration));
    return record;
}

std::string recordKey(const Track& track) {
    // A TID: 53 bits of microseconds, then a 10-bit "clock id", which here
    // tells apart different tracks with the same start time
    const std::string name = track.artist + "\n" + track.title;
    const Sha256 digest = sha256({reinterpret_cast<const std::uint8_t*>(name.data()), name.size()});
    const std::uint64_t clock = (static_cast<std::uint64_t>(digest[0]) << 2) | (digest[1] & 3u);
    std::uint64_t value = (static_cast<std::uint64_t>(track.timestamp) * 1000000u) << 10 | clock;

    static constexpr std::string_view alphabet = "234567abcdefghijklmnopqrstuvwxyz";
    std::string key(13, ' ');
    for (auto c = key.rbegin(); c != key.rend(); ++c) {
        *c = alphabet[value & 31];
        value >>= 5;
    }
    return key;
}

std::optional<std::string> handleFrom(std::string_view typed) {
    std::string_view trimmed = text::trim(typed);
    if (trimmed.starts_with('@')) trimmed.remove_prefix(1);
    std::string handle = text::lower(trimmed);
    const std::size_t dot = handle.rfind('.');
    if (dot == std::string::npos || dot == 0 || handle.size() - dot < 3) return std::nullopt;
    const bool valid = std::all_of(handle.begin(), handle.end(), [](char c) { return isLower(c) || isDigit(c) || c == '.' || c == '-'; }) &&
                       std::all_of(handle.begin() + static_cast<std::ptrdiff_t>(dot) + 1, handle.end(), isLower);
    return valid ? std::optional(std::move(handle)) : std::nullopt;
}

std::optional<std::string> identityUrl(const std::string& did) {
    constexpr std::string_view plc = "did:plc:", web = "did:web:";
    const std::string_view name = std::string_view(did).substr(std::min(did.size(), plc.size()));
    if (did.starts_with(plc) && name.size() == 24 && std::ranges::all_of(name, [](char c) { return isLower(c) || (c >= '2' && c <= '7'); })) {
        return "https://plc.directory/" + did;
    }
    const auto inHost = [](char c) { return isLower(c) || (c >= 'A' && c <= 'Z') || isDigit(c) || c == '.' || c == '-'; };
    if (did.starts_with(web) && !name.empty() && std::ranges::all_of(name, inHost)) return "https://" + std::string(name) + "/.well-known/did.json";
    return std::nullopt;
}

std::optional<std::string> serverFromIdentity(const Json& document, const std::string& did, const std::string& handle) {
    if (textIn(document, "id") != did) return std::nullopt;

    const Json* known = document.find("alsoKnownAs");
    const Json::Array* names = known ? known->asArray() : nullptr;
    const Json expected = Json::string("at://" + text::lower(handle));
    if (!names || std::ranges::find(*names, expected) == names->end()) return std::nullopt;

    const Json* listed = document.find("service");
    const Json::Array* services = listed ? listed->asArray() : nullptr;
    if (!services) return std::nullopt;
    for (const Json& service : *services) {
        if (textIn(service, "type") != "AtprotoPersonalDataServer") continue;
        std::optional<std::string> endpoint = textIn(service, "serviceEndpoint");
        if (endpoint && endpoint->starts_with("https://")) return endpoint;
    }
    return std::nullopt;
}

bool needsNewSession(int status, const Json& reply) {
    const std::optional<std::string> code = textIn(reply, "error");
    return status == 401 || (status == 400 && (code == "ExpiredToken" || code == "InvalidToken"));
}

SubmitResult resultFor(int status, const Json& reply, const Headers& headers, WallTime now) {
    using Outcome = SubmitResult::Outcome;
    if (status == 200 && textIn(reply, "uri")) return SubmitResult::acceptedCount(1, 0);

    const std::optional<std::string> code = textIn(reply, "error");
    Outcome outcome = Outcome::Retry;
    if (status == 401 || code == "ExpiredToken" || code == "InvalidToken" || code == "AccountTakedown" || code == "AccountDeactivated") {
        outcome = Outcome::NeedsSignIn;
    } else if (status == 400 && reply.asObject()) { // without JSON it isn't the server's own answer
        outcome = Outcome::Drop;
    } else if (status == 400 || status == 403 || status == 404) {
        outcome = Outcome::Pause;
    }
    SubmitResult result = SubmitResult::failed(outcome, serverError(status, textIn(reply, "message").value_or("HTTP " + std::to_string(status))));
    if (const std::string_view reset = header(headers, "RateLimit-Reset"); status == 429 && !reset.empty()) {
        result.retryAfter = std::clamp(num::leadingDouble(reset) - unixSeconds(now), 0.0, 3600.0);
    }
    return result;
}

} // namespace AtProto
JL_COMPONENT_END
