//
//  ListenBrainzProtocol.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/ListenBrainzProtocol.h"

#include "common/Text.h"
#include "common/Url.h"
#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)
namespace ListenBrainz {

static Json metadata(const Track& track, const ClientInfo& client) {
    Json info = Json::object();
    info.set("media_player", Json::string("foobar2000"));
    info.set("submission_client", Json::string("foo_jl_scrobble (" + client.player + ")"));
    info.set("submission_client_version", Json::string(client.version));
    // In seconds: Maloja doesn't read duration_ms, and ListenBrainz refuses a
    // listen with both, or with more than 24 days
    if (track.duration > 0 && track.duration <= 24 * 24 * 3600) info.set("duration", Json::integer(track.duration));
    if (track.trackNumber > 0) info.set("tracknumber", Json::string(std::to_string(track.trackNumber)));

    Json data = Json::object();
    data.set("artist_name", Json::string(track.artist));
    data.set("track_name", Json::string(track.title));
    data.set("additional_info", std::move(info));
    // An empty release name is rejected
    if (track.album && !track.album->empty()) data.set("release_name", Json::string(*track.album));
    return data;
}

static Json listens(const char* type, Json payload) {
    Json request = Json::object();
    request.set("listen_type", Json::string(type));
    request.set("payload", std::move(payload));
    return request;
}

Json submission(std::span<const Track> tracks, const ClientInfo& client) {
    Json payload = Json::array();
    for (const Track& track : tracks) {
        Json listen = Json::object();
        listen.set("listened_at", Json::integer(track.timestamp));
        listen.set("track_metadata", metadata(track, client));
        payload.push(std::move(listen));
    }
    return listens(tracks.size() == 1 ? "single" : "import", std::move(payload));
}

Json nowPlaying(const Track& track, const ClientInfo& client) {
    Json listen = Json::object();
    listen.set("track_metadata", metadata(track, client));
    Json payload = Json::array();
    payload.push(std::move(listen));
    return listens("playing_now", std::move(payload));
}

static double waitFrom(const Headers& headers) {
    double wait = 0;
    for (const char* name : {"X-RateLimit-Reset-In", "Retry-After"}) wait = std::max(wait, num::leadingDouble(header(headers, name)));
    return std::min(wait, 3600.0);
}

SubmitResult resultFor(const ServiceReply& reply, std::size_t trackCount) {
    using Outcome = SubmitResult::Outcome;
    const Json json = reply.object();
    const bool success = reply.status >= 200 && reply.status < 300;

    if (success && textIn(json, "status") == "ok") return SubmitResult::acceptedCount(static_cast<std::int64_t>(trackCount), 0);
    // Maloja: a play with this start time exists. A single one is this play.
    if (reply.status == 409 && trackCount == 1) return SubmitResult::acceptedCount(0, 1);

    const std::string message = textIn(json, "error").value_or(success ? "Unexpected reply from the server" : "HTTP " + std::to_string(reply.status));

    Outcome outcome = Outcome::Retry;
    switch (reply.status) {
        case 400: case 409: case 413: case 422:
            outcome = isWebPage(reply.body) ? Outcome::Pause : trackCount > 1 ? Outcome::Split : Outcome::Drop;
            break;
        case 401:
            outcome = Outcome::NeedsSignIn;
            break;
        case 403: case 404: case 405: case 410:
            outcome = Outcome::Pause;
            break;
        default:
            break;
    }
    SubmitResult result = SubmitResult::failed(outcome, serverError(reply.status, message));
    result.retryAfter = waitFrom(reply.headers);
    return result;
}

TokenReply tokenReplyFor(const ServiceReply& reply) {
    if (reply.status == 401) return {TokenCheck::Invalid, {}};

    const Json json = reply.object();
    const Json* valid = json.find("valid");
    const std::optional<double> answer = valid ? valid->numberAsDouble() : std::nullopt;
    if (reply.status != 200 || !answer) return {TokenCheck::Unknown, {}};
    if (*answer == 0) return {TokenCheck::Invalid, {}};
    return {TokenCheck::Valid, textIn(json, "user_name")};
}

SubmitResult resultForRejection(const SubmitResult& rejection, TokenCheck check) {
    switch (check) {
        case TokenCheck::Invalid: break;
        case TokenCheck::Valid: return SubmitResult::failed(SubmitResult::Outcome::Pause, rejection.error);
        case TokenCheck::Unknown: return SubmitResult::failed(SubmitResult::Outcome::Retry, rejection.error);
    }
    return rejection;
}

TokenCheck checkRejectedFor(TokenCheck check, double seconds) {
    return check == TokenCheck::Invalid && seconds < 5 * 60 ? TokenCheck::Unknown : check;
}

} // namespace ListenBrainz

bool isWebPage(std::string_view body) {
    const std::string page = text::fromLatin1({reinterpret_cast<const std::uint8_t*>(body.data()), body.size()});
    return text::trim(page).starts_with('<');
}

std::optional<std::string> normalizedServer(std::string_view typed, std::string_view suffix) {
    const std::string_view address = text::trim(typed);
    std::optional<url::Parts> parts = url::splitLikeNSURL(address);
    if (!parts) return std::nullopt;
    parts->scheme = text::lowerAscii(parts->scheme);
    if (parts->scheme != "http" && parts->scheme != "https") return std::nullopt;
    // A user counts even if it is empty, and the parts don't tell that from none
    const std::string_view authority = address.substr(0, address.find_first_of("/?#", parts->scheme.size() + 3));
    if (parts->host.empty() || authority.find('@') != std::string_view::npos) return std::nullopt;

    if (parts->host.find('%') != std::string::npos) {   // the address is stored and compared, so there is one spelling of a name
        const std::string name = url::decode(parts->host).value_or("");
        const std::optional<url::Parts> plain = name.find_first_of(" /?#@:%\\") == std::string::npos ? url::splitLikeNSURL("http://" + name) : std::nullopt;
        if (!plain || plain->host.empty()) return std::nullopt;
        parts->host = plain->host;
    }
    parts->query.clear();
    parts->fragment.clear();
    parts->hasQuery = parts->hasFragment = false;
    std::string path = url::decode(parts->path).value_or("");
    while (path.ends_with('/')) path.pop_back();
    if (path.ends_with("/1")) path.resize(path.size() - 2);
    if (!path.ends_with(suffix)) path += suffix;
    parts->path = url::encode(path, url::Allowed::Path);
    return url::compose(*parts);
}

bool isServerInsecure(std::string_view server) {
    const std::optional<url::Parts> parts = url::splitLikeNSURL(server);
    if (!parts || parts->scheme != "http") return false;

    std::string host = text::lower(parts->host);
    while (host.starts_with('[') || host.starts_with(']')) host.erase(0, 1);
    while (host.ends_with('[') || host.ends_with(']')) host.pop_back();
    if (host.find(':') != std::string::npos) {      // IPv6: loopback, private, link-local
        const bool isPrivate = host.starts_with("fc") || host.starts_with("fd") ||
                               (host.size() > 2 && host.starts_with("fe") && std::string_view("89ab").find(host[2]) != std::string_view::npos);
        return host != "::1" && !isPrivate;
    }
    if (host == "localhost" || host.ends_with(".local") || host.find('.') == std::string::npos) return false;
    const std::vector<std::string_view> octets = text::split(host, ".");
    if (!std::ranges::all_of(octets, num::areDecimalDigits) || octets.size() != 4) return true;
    const std::int64_t a = num::leadingInt(octets[0]), b = num::leadingInt(octets[1]);
    return !(a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) || (a == 169 && b == 254));
}

JL_COMPONENT_END
