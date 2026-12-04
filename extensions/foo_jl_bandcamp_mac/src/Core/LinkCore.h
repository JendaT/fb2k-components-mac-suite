//
//  LinkCore.h
//  Pure rules for Bandcamp track paths and signed stream links (no SDK, no networking).
//
#pragma once

#include <cctype>
#include <string>

namespace bclink {

namespace detail {

inline bool allDigits(const std::string& s) {
    if (s.empty()) return false;
    for (char c : s) if (!std::isdigit((unsigned char)c)) return false;
    return true;
}

inline std::string lower(std::string s) {
    for (auto& c : s) c = (char)std::tolower((unsigned char)c);
    return s;
}

inline bool startsWith(const std::string& s, const char* prefix) {
    return s.compare(0, std::char_traits<char>::length(prefix), prefix) == 0;
}

}  // namespace detail

// "t:123" -> "bandcamp://track/123"; anything else -> "".
inline std::string trackPath(const std::string& songId) {
    if (!detail::startsWith(songId, "t:")) return "";
    const std::string id = songId.substr(2);
    return detail::allDigits(id) ? "bandcamp://track/" + id : "";
}

// Stream keys: the store keeps a stream's link, size and blocks per key. "t:123" is a song streamed through
// the login (a purchase), "w:123" the same song streamed through its public link. The key alone says which.
// "t:123" -> "w:123"; anything else -> "".
inline std::string publicKey(const std::string& songId) {
    return trackPath(songId).empty() ? "" : "w:" + songId.substr(2);
}

// "w:123" -> "t:123" (the song id); anything else -> "".
inline std::string songIdFromPublicKey(const std::string& key) {
    if (!detail::startsWith(key, "w:") || !detail::allDigits(key.substr(2))) return "";
    return "t:" + key.substr(2);
}

// True only for a well-formed "t:<digits>" key: the only kind the login may be used for.
inline bool isLoginKey(const std::string& key) { return !trackPath(key).empty(); }

// "a:123" / "t:123" -> the public tralbum details URL; anything else -> "". Any band_id is accepted.
inline std::string publicDetailsUrl(const std::string& albumId) {
    if (albumId.size() < 3 || albumId[1] != ':' || (albumId[0] != 'a' && albumId[0] != 't')) return "";
    const std::string id = albumId.substr(2);
    if (!detail::allDigits(id)) return "";
    return std::string("https://bandcamp.com/api/mobile/24/tralbum_details?band_id=1&tralbum_type=") +
           albumId[0] + "&tralbum_id=" + id;
}

// "bandcamp://track/123" -> "t:123"; anything else -> "".
inline std::string songIdFromPath(const std::string& path) {
    static const char* kPrefix = "bandcamp://track/";
    if (!detail::startsWith(path, kPrefix)) return "";
    const std::string id = path.substr(std::char_traits<char>::length(kPrefix));
    return detail::allDigits(id) ? "t:" + id : "";
}

// Only https://bcbits.com and https://*.bcbits.com may be followed.
inline bool redirectAllowed(const std::string& url) {
    static const char* kScheme = "https://";
    if (!detail::startsWith(url, kScheme)) return false;
    const size_t start = std::char_traits<char>::length(kScheme);
    size_t end = url.find_first_of("/?#", start);
    if (end == std::string::npos) end = url.size();
    std::string host = url.substr(start, end - start);
    if (host.find('@') != std::string::npos) return false;

    const size_t colon = host.find(':');
    if (colon != std::string::npos) {
        if (!detail::allDigits(host.substr(colon + 1))) return false;
        host.resize(colon);
    }
    host = detail::lower(host);
    if (host.empty()) return false;
    for (char c : host)
        if (!(std::isalnum((unsigned char)c) || c == '.' || c == '-')) return false;

    static const std::string kApex = "bcbits.com";
    if (host == kApex) return true;
    const std::string suffix = "." + kApex;
    return host.size() > suffix.size() &&
           host.compare(host.size() - suffix.size(), suffix.size(), suffix) == 0 &&
           host[0] != '.';
}

// The "ts" query value (unix seconds), 0 when absent or not a number.
inline long long linkExpiry(const std::string& url) {
    size_t q = url.find('?');
    if (q == std::string::npos) return 0;
    size_t end = url.find('#', q);
    const std::string query = url.substr(q + 1, end == std::string::npos ? std::string::npos : end - q - 1);
    size_t pos = 0;
    while (pos <= query.size()) {
        size_t amp = query.find('&', pos);
        if (amp == std::string::npos) amp = query.size();
        const std::string pair = query.substr(pos, amp - pos);
        if (detail::startsWith(pair, "ts=")) {
            const std::string v = pair.substr(3);
            if (!detail::allDigits(v) || v.size() > 18) return 0;
            return std::stoll(v);
        }
        pos = amp + 1;
    }
    return 0;
}

// True within 600 s of expiry (or past it); a link without an expiry never renews.
inline bool linkNeedsRenewal(long long expiry, long long now) {
    return expiry != 0 && expiry - now <= 600;
}

}  // namespace bclink
