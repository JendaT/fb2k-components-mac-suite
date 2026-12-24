//
//  RemoteApi.cpp
//  foo_jl_remote_mac
//

#include "RemoteApi.h"
#include "remote/NetworkPolicy.h"
#include "common/Numbers.h"

#include <cmath>
#include <cstdint>
#include <string_view>

namespace remote_api {

namespace {

struct RouteEntry {
    const char* path;
    const char* method;
    Route route;
};

const RouteEntry kRoutes[] = {
    { "/",                "GET",  Route::Index },
    { "/index.html",      "GET",  Route::Index },
    { "/api/state",       "GET",  Route::State },
    { "/api/play_pause",  "POST", Route::PlayPause },
    { "/api/play",        "POST", Route::Play },
    { "/api/pause",       "POST", Route::Pause },
    { "/api/stop",        "POST", Route::Stop },
    { "/api/next",        "POST", Route::Next },
    { "/api/previous",    "POST", Route::Previous },
    { "/api/volume",      "POST", Route::Volume },
    { "/api/mute",        "POST", Route::Mute },
    { "/api/seek",        "POST", Route::Seek },
    { "/api/playlists",      "GET",  Route::Playlists },
    { "/api/playlist_items", "GET",  Route::PlaylistItems },
    { "/api/play_item",      "POST", Route::PlayItem },
};

Decision fail(int status) {
    Decision d;
    d.errorStatus = status;
    return d;
}

bool isApiPath(const std::string& path) {
    return path.compare(0, 5, "/api/") == 0;
}

} // namespace

Decision decide(const jl::remote::Request& request, const std::string& clientIp,
                const std::string& expectedToken) {
    if (!jl::remote::isLocalNetworkAddress(clientIp)) return fail(403);
    if (!jl::remote::isAllowedHost(request.header("host"))) return fail(403);
    // Before routing, so a client without the token cannot probe API paths.
    if (isApiPath(request.path)
        && (expectedToken.empty() || !constantTimeEquals(request.header(kClientHeader), expectedToken))) {
        return fail(401);
    }

    bool pathKnown = false;
    for (const RouteEntry& entry : kRoutes) {
        if (request.path != entry.path) continue;
        pathKnown = true;
        if (request.method != entry.method) continue;

        Decision d;
        d.route = entry.route;
        return d;
    }
    return fail(pathKnown ? 405 : 404);
}

std::string encodeBase64Url(const unsigned char* data, size_t size) {
    static const char kAlphabet[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    std::string out;
    out.reserve((size * 4 + 2) / 3);
    for (size_t i = 0; i < size; i += 3) {
        const size_t n = size - i < 3 ? size - i : 3;
        uint32_t v = (uint32_t)data[i] << 16;
        if (n > 1) v |= (uint32_t)data[i + 1] << 8;
        if (n > 2) v |= (uint32_t)data[i + 2];
        out += kAlphabet[(v >> 18) & 63];
        out += kAlphabet[(v >> 12) & 63];
        if (n > 1) out += kAlphabet[(v >> 6) & 63];
        if (n > 2) out += kAlphabet[v & 63];
    }
    return out;
}

std::string generateToken(const RandomFill& random) {
    unsigned char bytes[kTokenBytes];
    random(bytes);
    return encodeBase64Url(bytes, sizeof(bytes));
}

bool isWellFormedToken(const std::string& token) {
    if (token.empty() || token.size() > kMaxTokenLength) return false;
    for (char c : token) {
        const bool ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
                        || c == '-' || c == '_';
        if (!ok) return false;
    }
    return true;
}

bool constantTimeEquals(const std::string& a, const std::string& b) {
    if (a.size() != b.size()) return false;
    unsigned char diff = 0;
    for (size_t i = 0; i < a.size(); ++i) diff |= (unsigned char)(a[i] ^ b[i]);
    return diff == 0;
}

double clampVolumeDb(double db) {
    if (std::isnan(db)) return kMinVolumeDb;
    if (db < kMinVolumeDb) return kMinVolumeDb;
    if (db > kMaxVolumeDb) return kMaxVolumeDb;
    return db;
}

bool parseNumber(const std::string& text, double& out) {
    if (text.empty() || text.size() > 32) return false;
    // No exponent, which parseDouble would take.
    for (char c : text) {
        if (!((c >= '0' && c <= '9') || c == '.' || c == '-' || c == '+')) return false;
    }
    // The page may send a plus sign, which core's parser refuses. A second sign stays an error.
    std::string_view number = text;
    if (number[0] == '+') {
        number.remove_prefix(1);
        if (!number.empty() && number[0] == '-') return false;
    }
    const auto v = jl::num::parseDouble(number);
    if (!v) return false;
    out = *v;
    return true;
}

VolumeCommand parseVolumeCommand(const std::map<std::string, std::string>& query) {
    VolumeCommand cmd;
    const auto db = query.find("db");
    const auto delta = query.find("delta");
    if ((db == query.end()) == (delta == query.end())) return cmd;   // Need exactly one

    const bool relative = delta != query.end();
    double value = 0.0;
    if (!parseNumber(relative ? delta->second : db->second, value)) return cmd;

    cmd.valid = true;
    cmd.relative = relative;
    cmd.value = value;
    return cmd;
}

double resolveVolume(double currentDb, const VolumeCommand& command) {
    if (!command.valid) return clampVolumeDb(currentDb);
    return clampVolumeDb(command.relative ? currentDb + command.value : command.value);
}

bool parseSeekPosition(const std::map<std::string, std::string>& query, double& seconds) {
    const auto it = query.find("position");
    if (it == query.end()) return false;
    double v = 0.0;
    if (!parseNumber(it->second, v) || v < 0.0) return false;
    seconds = v;
    return true;
}

double clampSeekPosition(double seconds, double length) {
    if (!(seconds > 0.0)) return 0.0;               // Also NaN
    if (length > 0.0 && seconds > length) return length;
    return seconds;
}

bool parseIndex(const std::string& text, size_t& out) {
    if (text.empty() || text.size() > 9) return false;
    size_t v = 0;
    for (char c : text) {
        if (c < '0' || c > '9') return false;
        v = v * 10 + (size_t)(c - '0');
    }
    out = v;
    return true;
}

ItemsQuery parseItemsQuery(const std::map<std::string, std::string>& query) {
    ItemsQuery q;
    const auto playlist = query.find("playlist");
    if (playlist == query.end() || !parseIndex(playlist->second, q.playlist)) return q;

    const auto offset = query.find("offset");
    if (offset != query.end() && !parseIndex(offset->second, q.offset)) return q;

    const auto limit = query.find("limit");
    if (limit != query.end()) {
        if (!parseIndex(limit->second, q.limit)) return q;
        if (q.limit < 1) q.limit = 1;
        if (q.limit > kMaxPageSize) q.limit = kMaxPageSize;
    }

    q.valid = true;
    return q;
}

ItemRef parseItemRef(const std::map<std::string, std::string>& query) {
    ItemRef ref;
    const auto playlist = query.find("playlist");
    const auto item = query.find("item");
    if (playlist == query.end() || item == query.end()) return ref;
    if (!parseIndex(playlist->second, ref.playlist) || !parseIndex(item->second, ref.item)) return ref;

    const auto key = query.find("key");
    if (key == query.end() || !parseItemKey(key->second, ref.key)) return ref;

    ref.valid = true;
    return ref;
}

uint64_t fnv1a64(const void* data, size_t size, uint64_t hash) {
    const unsigned char* bytes = (const unsigned char*)data;
    for (size_t i = 0; i < size; ++i) {
        hash ^= bytes[i];
        hash *= kFnv1a64Prime;
    }
    return hash;
}

uint64_t itemKey(const std::string& path, uint32_t subsong) {
    const unsigned char tail[5] = {
        0,
        (unsigned char)(subsong & 0xff), (unsigned char)((subsong >> 8) & 0xff),
        (unsigned char)((subsong >> 16) & 0xff), (unsigned char)((subsong >> 24) & 0xff),
    };
    return fnv1a64(tail, sizeof(tail), fnv1a64(path.data(), path.size()));
}

std::string formatItemKey(uint64_t key) {
    static const char kHex[] = "0123456789abcdef";
    std::string out(16, '0');
    for (int i = 15; i >= 0; --i) {
        out[(size_t)i] = kHex[key & 0xf];
        key >>= 4;
    }
    return out;
}

bool parseItemKey(const std::string& text, uint64_t& out) {
    if (text.size() != 16) return false;
    uint64_t v = 0;
    for (char c : text) {
        int digit;
        if (c >= '0' && c <= '9') digit = c - '0';
        else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10;
        else return false;
        v = (v << 4) | (uint64_t)digit;
    }
    out = v;
    return true;
}

PageRange pageRange(size_t total, size_t offset, size_t limit) {
    PageRange r;
    r.begin = offset < total ? offset : total;
    r.end = (total - r.begin) < limit ? total : r.begin + limit;
    return r;
}

} // namespace remote_api
