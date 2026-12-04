//
//  WishlistCore.h
//  Pure rules for the wishlist: the profile name, the public requests and what may be followed
//  (no SDK, no networking).
//
#pragma once

#include <cctype>
#include <cstddef>
#include <string>

namespace bcwish {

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

// True when `s` starts with `prefix`, ignoring case.
inline bool startsWithNoCase(const std::string& s, const char* prefix) {
    size_t i = 0;
    for (; prefix[i]; i++)
        if (i >= s.size() || std::tolower((unsigned char)s[i]) != std::tolower((unsigned char)prefix[i])) return false;
    return true;
}

inline std::string trim(const std::string& typed) {
    size_t b = 0, e = typed.size();
    while (b < e && std::isspace((unsigned char)typed[b])) b++;
    while (e > b && std::isspace((unsigned char)typed[e - 1])) e--;
    return typed.substr(b, e - b);
}

}  // namespace detail

constexpr size_t kMaxProfileLength = 100;

// What a person typed -> the profile name: "name", "bandcamp.com/name", "https://bandcamp.com/name/wishlist?x=y",
// with spaces around. Letters, digits, "-" and "_" only; anything else (another host, an artist's
// subdomain, an empty name) -> "".
inline std::string profileName(const std::string& typed) {
    std::string s = detail::trim(typed);

    if (detail::startsWithNoCase(s, "https://")) s = s.substr(8);
    else if (detail::startsWithNoCase(s, "http://")) s = s.substr(7);
    if (detail::startsWithNoCase(s, "www.")) s = s.substr(4);
    if (detail::startsWithNoCase(s, "bandcamp.com")) {
        s = s.substr(12);
        if (s.empty() || s[0] != '/') return "";
        s = s.substr(1);
    }
    const size_t end = s.find_first_of("/?#");
    const std::string name = end == std::string::npos ? s : s.substr(0, end);
    if (name.empty() || name.size() > kMaxProfileLength) return "";
    for (char c : name)
        if (!(std::isalnum((unsigned char)c) || c == '-' || c == '_')) return "";
    return name;
}

// The profile page; "" when `name` is not exactly a valid profile name.
inline std::string profilePageUrl(const std::string& name) {
    if (name.empty() || profileName(name) != name) return "";
    return "https://bandcamp.com/" + name;
}

// The first list token: everything added before now.
inline std::string firstToken(long long now) {
    return std::to_string(now) + "::a::";
}

// A token as the server sends it: digits, ":" and "a" only (never anything that could break the body).
inline bool tokenValid(const std::string& token) {
    if (token.empty() || token.size() > 64) return false;
    for (char c : token)
        if (!(std::isdigit((unsigned char)c) || c == ':' || c == 'a' || c == 't')) return false;
    return true;
}

// The JSON body of a wishlist list call; "" for a fan id that is not digits or a bad token.
// Nothing but the fan id, the token and the count is sent.
inline std::string itemsBody(const std::string& fanId, const std::string& token, int count) {
    if (!detail::allDigits(fanId) || fanId.size() > 18 || !tokenValid(token) || count < 1 || count > 100) return "";
    return "{\"fan_id\":" + fanId + ",\"older_than_token\":\"" + token + "\",\"count\":" + std::to_string(count) + "}";
}

// The song link Bandcamp's public details give is followed only when it is exactly
// https://bandcamp.com/stream_redirect (a query is expected, a port, user name or other path is not).
inline bool publicStreamLinkAllowed(const std::string& url) {
    static const std::string kScheme = "https://";
    if (url.compare(0, kScheme.size(), kScheme) != 0) return false;
    const size_t hostEnd = url.find_first_of("/?#", kScheme.size());
    if (hostEnd == std::string::npos) return false;
    if (detail::lower(url.substr(kScheme.size(), hostEnd - kScheme.size())) != "bandcamp.com") return false;
    const size_t pathEnd = url.find_first_of("?#", hostEnd);
    const std::string path = url.substr(hostEnd, pathEnd == std::string::npos ? std::string::npos : pathEnd - hostEnd);
    return path == "/stream_redirect";
}

// Cover of a wishlist album: its art id (digits) in the 1200 px size; "" for anything else.
inline std::string coverUrl(const std::string& artId) {
    if (!detail::allDigits(artId) || artId.size() > 20) return "";
    return "https://f4.bcbits.com/img/a" + artId + "_10.jpg";
}

// A list that came back empty clears what we hold only when the profile page itself says 0 items;
// `pageCount` is -1 when the page did not say.
inline bool listMayReplace(size_t listed, long long pageCount) {
    return listed > 0 || pageCount == 0;
}

// What a typed profile field means: an empty field (only spaces count as empty) clears the profile, a valid
// name or link sets it, anything else is a typo that must change nothing.
enum class ProfileInput { Clear, Set, Invalid };

inline ProfileInput classifyProfileInput(const std::string& typed) {
    if (detail::trim(typed).empty()) return ProfileInput::Clear;
    return profileName(typed).empty() ? ProfileInput::Invalid : ProfileInput::Set;
}

// True when the typed text is the (non-empty) secret itself: a password typed into the profile field by mistake
// must never be stored or sent as a link.
inline bool typedIsSecret(const std::string& typed, const std::string& secret) {
    const std::string t = detail::trim(typed);
    if (t.empty() || secret.empty()) return false;
    return t == secret || t == detail::trim(secret);
}

// After a list page: keep asking, the list is complete, or the run failed (what we hold must stay).
// `more`: the server says there are more items. `pageItems`: usable items on this page. `listed`: items so far,
// this page included. `pageCount`: the profile page's item count, -1 when it did not say.
enum class ListStep { Next, Done, Failed };

inline ListStep afterListPage(bool more, size_t pageItems, size_t listed, long long pageCount) {
    if (!more) return ListStep::Done;
    if (pageItems > 0) return ListStep::Next;
    // An empty page with "more available" ends the list only when the count we were told is reached.
    if (pageCount >= 0 && (long long)listed >= pageCount) return ListStep::Done;
    return ListStep::Failed;
}

// An album held with fewer songs than the list says are streamable (a pre-order that grew) is fetched again,
// at most once per session.
inline bool needsRefetch(long long streamable, size_t heldSongs, bool alreadyTried) {
    return !alreadyTried && streamable > 0 && (long long)heldSongs < streamable;
}

// Refused detail calls: the run stops after this many in a row.
constexpr int kMaxConsecutiveFailures = 5;

// Bandcamp answering 429: the load waits for the gate and asks again; after this many seconds of refusal with no
// other answer it gives up (what it holds is kept, the next page open continues).
constexpr double kGiveUpAfterRefusal = 600;

inline bool refusalExpired(double since, double now) { return now - since >= kGiveUpAfterRefusal; }

inline int nextFailureRun(int run, bool failed) { return failed ? run + 1 : 0; }
inline bool tooManyFailures(int run) { return run >= kMaxConsecutiveFailures; }

}  // namespace bcwish
