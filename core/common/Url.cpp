#include "common/Url.h"
#include <algorithm>
#include <limits>

JL_BEGIN
namespace url {
namespace {

bool isDigit(char c) { return c >= '0' && c <= '9'; }
bool isAlpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
char lower(char c) { return c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c; }
bool isAscii(std::string_view s) {
    return std::ranges::all_of(s, [](char c) { return static_cast<unsigned char>(c) < 0x80; });
}
std::string lowered(std::string_view s) {
    std::string out(s);
    std::ranges::transform(out, out.begin(), lower);
    return out;
}
bool has(std::string_view s, char c) { return s.find(c) != s.npos; }
int hexValue(char c) {
    if (isDigit(c)) return c - '0';
    c = lower(c);
    return c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}
bool isEscape(std::string_view s, std::size_t i) {
    return i + 2 < s.size() && s[i] == '%' && hexValue(s[i + 1]) >= 0 && hexValue(s[i + 2]) >= 0;
}

// The code point at i, which moves past it. nullopt for what isn't UTF-8.
std::optional<char32_t> nextCodePoint(std::string_view s, std::size_t& i) {
    const auto byte = [&](std::size_t k) { return static_cast<unsigned char>(s[k]); };
    const unsigned char first = byte(i);
    if (first < 0x80) { ++i; return first; }
    const int more = first >= 0xC2 && first <= 0xDF ? 1 : (first & 0xF0) == 0xE0 ? 2 : first >= 0xF0 && first <= 0xF4 ? 3 : 0;
    if (more == 0 || s.size() - i <= static_cast<std::size_t>(more)) return std::nullopt;
    char32_t c = first & (0x3Fu >> more);
    for (int k = 1; k <= more; ++k) {
        const unsigned char b = byte(i + static_cast<std::size_t>(k));
        if ((b & 0xC0) != 0x80) return std::nullopt;
        c = (c << 6) | (b & 0x3Fu);
    }
    if ((more == 2 && c < 0x800) || (more == 3 && c < 0x10000) || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) return std::nullopt;
    i += static_cast<std::size_t>(more) + 1;
    return c;
}
bool isUtf8(std::string_view s) {
    for (std::size_t i = 0; i < s.size();)
        if (!nextCodePoint(s, i)) return false;
    return true;
}

constexpr std::string_view kSubDelims = "!$&'()*+,;=";
bool isUnreserved(char c) { return isAlpha(c) || isDigit(c) || c == '-' || c == '.' || c == '_' || c == '~'; }
bool isNameChar(char c) { return isUnreserved(c) || has(kSubDelims, c); }
bool isUserChar(char c) { return isNameChar(c) || c == ':'; }
bool isPathChar(char c) { return isUserChar(c) || c == '/' || c == '@'; }
bool isQueryChar(char c) { return isPathChar(c) || c == '?'; }
using CharTest = bool (*)(char);

bool isAllowed(char c, Allowed allowed) {
    switch (allowed) {
        case Allowed::Unreserved: return isUnreserved(c);
        case Allowed::Query:
        case Allowed::Fragment: return isQueryChar(c);
        case Allowed::QueryValue: return isQueryChar(c) && c != '&' && c != '=';
        case Allowed::FormValue: return isQueryChar(c) && c != '&' && c != '=' && c != '+';
        case Allowed::Path: return isPathChar(c) && c != ':';
        case Allowed::PathSegment: return isNameChar(c) || c == '@';
        case Allowed::Host:
        case Allowed::User: return isNameChar(c);
    }
    return false;
}

void appendEscaped(std::string& out, char c) {
    constexpr std::string_view digits = "0123456789ABCDEF";
    const auto b = static_cast<unsigned char>(c);
    out += '%';
    out += digits[b >> 4];
    out += digits[b & 15];
}
bool isValid(std::string_view s, CharTest test) {
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (isEscape(s, i)) i += 2;
        else if (!test(s[i])) return false;
    }
    return true;
}
// Leaves the escapes that are there.
std::string cleaned(std::string_view s, CharTest test) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (test(s[i]) || isEscape(s, i)) out += s[i];
        else appendEscaped(out, s[i]);
    }
    return out;
}

// RFC 3492
std::string punycode(const std::u32string& label) {
    std::string out;
    for (const char32_t c : label)
        if (c < 0x80) out += static_cast<char>(c);
    std::uint32_t done = static_cast<std::uint32_t>(out.size());
    const std::uint32_t basic = done;
    if (basic > 0) out += '-';
    std::uint32_t n = 128, delta = 0, bias = 72;
    while (done < label.size()) {
        std::uint32_t next = 0x110000;
        for (const char32_t c : label)
            if (c >= n) next = std::min(next, static_cast<std::uint32_t>(c));
        delta += (next - n) * (done + 1);
        n = next;
        for (const char32_t c : label) {
            if (c < n) ++delta;
            if (c != n) continue;
            std::uint32_t q = delta;
            for (std::uint32_t k = 36;; k += 36) {
                const std::uint32_t t = k <= bias ? 1 : std::min<std::uint32_t>(k - bias, 26);
                const std::uint32_t digit = q < t ? q : t + (q - t) % (36 - t);
                out += static_cast<char>(digit < 26 ? 'a' + digit : '0' + digit - 26);
                if (q < t) break;
                q = (q - t) / (36 - t);
            }
            delta = done == basic ? delta / 700 : delta / 2;
            delta += delta / (done + 1);
            std::uint32_t k = 0;
            for (; delta > 455; k += 36) delta /= 35;
            bias = k + 36 * delta / (delta + 38);
            delta = 0;
            ++done;
        }
        ++delta;
        ++n;
    }
    return out;
}

// A letter as a host name holds it, 0 for one whose form would need the Unicode tables: a wrong name is worse than none.
char32_t hostLetter(char32_t c) {
    const auto in = [c](char32_t a, char32_t b) { return c >= a && c <= b; };
    if (in(0xC0, 0xDE) && c != 0xD7) return c + 32;
    if (in(0xDF, 0xFF) && c != 0xF7) return c;
    if (in(0x100, 0x17E)) {
        if (in(0x130, 0x133) || c == 0x13F || c == 0x140 || c == 0x149) return c == 0x131 ? c : 0;
        if (c == 0x138) return c;
        if (c == 0x178) return 0xFF;
        const bool oddIsCapital = in(0x139, 0x148) || c > 0x178;
        return (c % 2 == 1) == oddIsCapital ? c + 1 : c;
    }
    if (c == 0x386) return 0x3AC;
    if (in(0x388, 0x38A)) return c + 37;
    if (c == 0x38C) return 0x3CC;
    if (in(0x38E, 0x38F)) return c + 63;
    if (in(0x391, 0x3AB) && c != 0x3A2) return c + 32;
    if (in(0x390, 0x3CE)) return c == 0x3A2 ? 0 : c;
    if (in(0x400, 0x40F)) return c + 80;
    if (in(0x410, 0x42F)) return c + 32;
    if (in(0x430, 0x45F)) return c;
    if (in(0x3041, 0x3096) || in(0x30A1, 0x30FA) || in(0x4E00, 0x9FA5) || in(0xAC00, 0xD7A3)) return c;
    return 0;
}

// The "xn--" form of a host with letters outside ASCII.
std::optional<std::string> internationalHost(std::string_view host) {
    std::vector<std::u32string> labels(1);
    for (std::size_t i = 0; i < host.size();) {
        const char32_t c = *nextCodePoint(host, i);
        if (c == '.' || c == 0x3002 || c == 0xFF0E || c == 0xFF61) labels.emplace_back();
        else if (c < 0x80) {
            if (!isNameChar(static_cast<char>(c))) return std::nullopt;
            labels.back() += static_cast<char32_t>(lower(static_cast<char>(c)));
        } else if (const char32_t letter = hostLetter(c)) labels.back() += letter;
        else return std::nullopt;
    }
    std::string out;
    for (std::size_t i = 0; i < labels.size(); ++i) {
        const std::u32string& label = labels[i];
        if (i > 0) out += '.';
        if (label.empty()) {
            if (i + 1 == labels.size() && i > 0) break;
            return std::nullopt;
        }
        if (label.size() > 63 || label.front() == '-' || label.back() == '-' || (label.size() > 3 && label.compare(2, 2, U"--") == 0))
            return std::nullopt;
        std::string text = punycode(label);
        if (text.size() == label.size() + 1 && text.back() == '-') text.pop_back();      // it was ASCII alone
        else text.insert(0, "xn--");
        if (text.size() > 63) return std::nullopt;
        out += text;
    }
    if (out.size() - (out.back() == '.' ? 1 : 0) > 253) return std::nullopt;
    return out;
}

struct Pieces {
    std::string scheme, user, host, port, path, query, fragment;
    bool hasScheme = false, hasUser = false, hasHost = false, hasPort = false, hasQuery = false, hasFragment = false;
};

// Cuts at the delimiters and checks only the port. With Cut::Lenient a first part that is no scheme belongs to the path.
enum class Cut { Strict, Lenient };
std::optional<Pieces> cut(std::string_view s, Cut mode) {
    if (!isUtf8(s)) return std::nullopt;
    Pieces p;
    if (const std::size_t i = s.find('#'); i != s.npos) {
        p.hasFragment = true;
        p.fragment = s.substr(i + 1);
        s = s.substr(0, i);
    }
    if (const std::size_t i = s.find('?'); i != s.npos) {
        p.hasQuery = true;
        p.query = s.substr(i + 1);
        s = s.substr(0, i);
    }
    if (const std::size_t i = s.find_first_of(":/"); i != s.npos && s[i] == ':') {
        const std::string_view scheme = s.substr(0, i);
        if (scheme.empty()) return std::nullopt;
        if (isAlpha(scheme[0]) && std::ranges::all_of(scheme, [](char c) {
                return isAlpha(c) || isDigit(c) || c == '+' || c == '-' || c == '.'; })) {
            p.hasScheme = true;
            p.scheme = scheme;
            s = s.substr(i + 1);
        } else if (mode == Cut::Strict || !isValid(s, isPathChar)) {
            return std::nullopt;
        }
    }
    if (s.starts_with("//")) {
        s = s.substr(2);
        std::string_view authority = s.substr(0, s.find('/'));
        s = s.substr(authority.size());
        p.hasHost = true;
        if (const std::size_t i = authority.rfind('@'); i != authority.npos) {
            p.hasUser = true;
            p.user = authority.substr(0, i);
            authority = authority.substr(i + 1);
        }
        std::size_t end = authority.find(':');
        if (authority.starts_with('[')) {
            end = authority.find(']');
            if (end == authority.npos) return std::nullopt;
            ++end;
        }
        p.host = authority.substr(0, end);
        if (end < authority.size()) {
            if (authority[end] != ':') return std::nullopt;
            p.hasPort = true;
            p.port = authority.substr(end + 1);
            if (!std::ranges::all_of(p.port, isDigit)) return std::nullopt;
        }
    }
    p.path = s;
    return p;
}

// IPv6address, with a zone as in RFC 6874, or IPvFuture.
bool isIpLiteral(std::string_view s) {
    if (s.starts_with('v') || s.starts_with('V')) {
        const std::size_t dot = s.find('.');
        return dot != s.npos && dot > 1 && dot + 1 < s.size()
            && std::ranges::all_of(s.substr(1, dot - 1), [](char c) { return hexValue(c) >= 0; })
            && std::ranges::all_of(s.substr(dot + 1), isUserChar);
    }
    const std::size_t zone = s.find("%25");
    if (zone != s.npos && (zone + 3 == s.size() || !isValid(s.substr(zone + 3), isUnreserved))) return false;
    const std::optional<IpAddress> ip = parseIp(s.substr(0, zone));
    return ip && ip->v6;
}

std::optional<std::string> cleanedHost(const Pieces& p) {
    const std::string& host = p.host;
    if (host.starts_with('[')) {
        const std::string_view inner = std::string_view(host).substr(1, host.size() - 2);
        const std::size_t percent = inner.find('%');
        if (!std::ranges::all_of(inner.substr(0, percent), isUserChar)) return std::nullopt;
        if (percent == inner.npos) return host;
        if (inner.substr(percent).starts_with("%25") && isValid(inner.substr(percent + 3), isUnreserved)) return host;
        // NSURL takes the whole zone as unescaped then, so a "%25" in it is escaped once more.
        return "[" + std::string(inner.substr(0, percent)) + "%25" + encode(inner.substr(percent + 1), Allowed::Unreserved) + "]";
    }
    if (isValid(host, isNameChar)) return host;
    const std::string scheme = lowered(p.scheme);
    const bool dns = scheme == "http" || scheme == "https" || scheme == "ws" || scheme == "wss" || scheme == "ftp" || scheme == "file";
    if (!dns) return cleaned(host, isNameChar);
    return isAscii(host) ? std::nullopt : internationalHost(host);
}

std::optional<Pieces> cleanPieces(std::string_view s) {
    std::optional<Pieces> p = cut(s, Cut::Lenient);
    if (!p) return std::nullopt;
    const std::optional<std::string> host = cleanedHost(*p);
    if (!host) return std::nullopt;
    p->host = *host;
    p->user = cleaned(p->user, isUserChar);
    p->path = cleaned(p->path, isPathChar);
    p->query = cleaned(p->query, isQueryChar);
    p->fragment = cleaned(p->fragment, isQueryChar);
    return p;
}

std::string written(const Pieces& p) {
    std::string out;
    if (p.hasScheme) out += p.scheme + ':';
    if (p.hasHost) out += "//";
    if (p.hasUser) out += p.user + '@';
    out += p.host;
    if (p.hasPort) out += ':' + p.port;
    out += p.path;
    if (p.hasQuery) out += '?' + p.query;
    if (p.hasFragment) out += '#' + p.fragment;
    return out;
}

Parts partsOf(Pieces p) {
    Parts out;
    if (!p.port.empty()) {
        std::int64_t port = 0;
        for (const char c : p.port) port = std::min<std::int64_t>(port * 10 + (c - '0'), std::numeric_limits<int>::max());
        out.port = static_cast<int>(port);
    }
    out.scheme = std::move(p.scheme);
    out.user = std::move(p.user);
    out.host = std::move(p.host);
    out.path = std::move(p.path);
    out.query = std::move(p.query);
    out.fragment = std::move(p.fragment);
    out.hasQuery = p.hasQuery;
    out.hasHost = p.hasHost;
    out.hasFragment = p.hasFragment;
    return out;
}

// RFC 3986, 5.2.4, by segments, so that a path without a leading slash keeps that form.
std::string withoutDots(std::string_view path) {
    const bool rooted = path.starts_with('/');
    if (rooted) path = path.substr(1);
    std::vector<std::string_view> kept;
    for (bool last = false; !last;) {
        const std::size_t slash = path.find('/');
        last = slash == path.npos;
        const std::string_view segment = path.substr(0, slash);
        if (!last) path = path.substr(slash + 1);
        const bool up = segment == "..";
        if (up && !kept.empty()) kept.pop_back();
        if (!up && segment != ".") kept.push_back(segment);
        else if (last) kept.emplace_back();
    }
    std::string out = rooted ? "/" : "";
    for (std::size_t i = 0; i < kept.size(); ++i) {
        if (i > 0) out += '/';
        out += kept[i];
    }
    return out;
}

bool parseIp4(std::string_view s, std::uint8_t* out) {
    for (int i = 0; i < 4; ++i) {
        const std::size_t end = i < 3 ? s.find('.') : s.size();
        if (end == s.npos || end == 0) return false;
        int value = 0;
        for (const char c : s.substr(0, end)) {
            if (!isDigit(c)) return false;
            value = value * 10 + (c - '0');
            if (value > 255) return false;
        }
        out[i] = static_cast<std::uint8_t>(value);
        s = s.substr(i < 3 ? end + 1 : end);
    }
    return true;
}

bool parseIp6(std::string_view s, std::uint8_t* out) {
    std::uint8_t bytes[16]{};
    std::size_t size = 0;
    std::optional<std::size_t> gap;
    if (s.starts_with("::")) {
        gap = 0;
        s = s.substr(2);
    }
    while (!s.empty()) {
        const std::size_t colon = s.find(':');
        const std::string_view group = s.substr(0, colon);
        if (colon == s.npos && has(group, '.')) {
            if (size + 4 > 16 || !parseIp4(group, bytes + size)) return false;
            size += 4;
            break;
        }
        std::uint32_t value = 0;
        for (const char c : group) {
            const int digit = hexValue(c);
            if (digit < 0) return false;
            value = value * 16 + static_cast<std::uint32_t>(digit);
            if (value > 0xFFFF) return false;
        }
        if (group.empty() || size + 2 > 16) return false;
        bytes[size++] = static_cast<std::uint8_t>(value >> 8);
        bytes[size++] = static_cast<std::uint8_t>(value & 0xFF);
        if (colon == s.npos) break;
        s = s.substr(colon + 1);
        if (s.empty()) return false;
        if (s[0] == ':') {
            if (gap) return false;
            gap = size;
            s = s.substr(1);
        }
    }
    if (gap ? size == 16 : size != 16) return false;
    const std::size_t tail = gap ? size - *gap : 0;
    std::copy_n(bytes, size - tail, out);
    std::copy_n(bytes + size - tail, tail, out + 16 - tail);
    return true;
}

std::optional<std::string> decodeExcept(std::string_view s, std::string_view keptEscaped) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (s[i] != '%') { out += s[i]; continue; }
        if (!isEscape(s, i)) return std::nullopt;
        const char c = static_cast<char>(hexValue(s[i + 1]) * 16 + hexValue(s[i + 2]));
        if (has(keptEscaped, c)) out += s.substr(i, 3);
        else out += c;
        i += 2;
    }
    if (!isUtf8(out)) return std::nullopt;
    return out;
}

// A server may send a Location in Latin-1; NSURLSession escapes such bytes and follows it.
std::string withEscapedStrayBytes(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size();) {
        const std::size_t start = i;
        if (nextCodePoint(s, i)) out += s.substr(start, i - start);
        else appendEscaped(out, s[i++]);
    }
    return out;
}

bool startsWithDrive(std::string_view s) { return s.size() >= 2 && isAlpha(s[0]) && s[1] == ':'; }

}  // namespace

std::string encode(std::string_view s, Allowed allowed, std::string_view alsoEncode) {
    // Foundation applies two sets with a view to the place: a ":" in the first part of a path would end a scheme, and
    // the brackets and colons of an IPv6 address are its own.
    const bool literal = allowed == Allowed::Host && s.size() > 1 && s.starts_with('[') && s.ends_with(']');
    bool laterPart = false;
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        const char c = s[i];
        if (c == '/' && allowed == Allowed::Path) laterPart = true;
        const bool kept = isAllowed(c, allowed) || (c == ':' && (laterPart || literal)) || (literal && (i == 0 || i + 1 == s.size()));
        if (kept && !has(alsoEncode, c)) out += c;
        else appendEscaped(out, c);
    }
    return out;
}

std::optional<std::string> decode(std::string_view s) { return decodeExcept(s, {}); }

std::optional<Parts> split(std::string_view s) {
    std::optional<Pieces> p = cut(s, Cut::Strict);
    if (!p) return std::nullopt;
    const std::string_view host = p->host;
    const bool hostIsValid = host.starts_with('[') ? isIpLiteral(host.substr(1, host.size() - 2)) : isValid(host, isNameChar);
    if (!hostIsValid || !isValid(p->user, isUserChar) || !isValid(p->path, isPathChar)
        || !isValid(p->query, isQueryChar) || !isValid(p->fragment, isQueryChar)) return std::nullopt;
    return partsOf(std::move(*p));
}

std::optional<Parts> splitLikeNSURL(std::string_view s) {
    std::optional<Pieces> p = cleanPieces(s);
    if (!p) return std::nullopt;
    return partsOf(std::move(*p));
}

std::optional<std::string> cleanLikeNSURL(std::string_view s) {
    const std::optional<Pieces> p = cleanPieces(s);
    if (!p) return std::nullopt;
    return written(*p);
}

std::string compose(const Parts& p) {
    std::string out;
    if (!p.scheme.empty()) out += p.scheme + ':';
    if (p.hasHost || !p.host.empty() || !p.user.empty() || p.port) {
        out += "//";
        if (!p.user.empty()) out += p.user + '@';
        out += p.host;
        if (p.port) out += ':' + std::to_string(*p.port);
        if (!p.path.empty() && p.path[0] != '/') out += '/';
    } else if (p.path.starts_with("//")) {
        out += "/.";                                                // or the path would be read as a host
    }
    out += p.path;
    if (p.hasQuery || !p.query.empty()) out += '?' + p.query;
    if (p.hasFragment || !p.fragment.empty()) out += '#' + p.fragment;
    return out;
}

Query parseQuery(std::string_view query) {
    Query out;
    if (query.empty()) return out;
    const bool encoded = isValid(query, isQueryChar);
    const auto text = [encoded](std::string_view s) { return encoded ? decode(s) : std::optional<std::string>(s); };
    for (bool last = false; !last;) {
        const std::size_t end = query.find('&');
        last = end == query.npos;
        const std::string_view item = query.substr(0, end);
        if (!last) query = query.substr(end + 1);
        const std::size_t equals = item.find('=');
        out.emplace_back(text(item.substr(0, equals)).value_or(""),
                         equals == item.npos ? std::nullopt : text(item.substr(equals + 1)));
    }
    return out;
}

std::string composeQuery(const Query& q, Allowed valueSet) {
    std::string out;
    for (std::size_t i = 0; i < q.size(); ++i) {
        if (i > 0) out += '&';
        out += encode(q[i].first, valueSet);
        if (q[i].second) out += '=' + encode(*q[i].second, valueSet);
    }
    return out;
}

std::optional<std::string> resolve(std::string_view base, std::string_view reference) {
    const std::optional<Parts> b = splitLikeNSURL(base);
    std::optional<Parts> r = splitLikeNSURL(withEscapedStrayBytes(reference));
    if (!b || b->scheme.empty() || !r) return std::nullopt;
    if (!r->scheme.empty() || r->hasHost) {
        if (r->scheme.empty()) r->scheme = b->scheme;
        if (r->path.starts_with('/')) r->path = withoutDots(r->path);
        return compose(*r);
    }
    Parts out = *b;
    out.fragment = r->fragment;
    out.hasFragment = r->hasFragment;
    if (!r->path.empty() || r->hasQuery) {
        out.query = r->query;
        out.hasQuery = r->hasQuery;
    }
    if (r->path.starts_with('/')) out.path = withoutDots(r->path);
    else if (!r->path.empty()) {
        const std::string folder = b->path.empty() && b->hasHost ? "/" : b->path.substr(0, b->path.rfind('/') + 1);
        out.path = withoutDots(folder + r->path);
    }
    return compose(out);
}

std::string fileUrl(std::string_view absolutePath, path::Style style) {
    const auto encoded = [](std::string_view p) {
        std::string out;
        for (const char c : p) {
            if (isPathChar(c) && c != ';') out += c;                // NSURL escapes the ";" of a file
            else appendEscaped(out, c);
        }
        return out;
    };
    if (style == path::Style::Posix) return "file://" + encoded(absolutePath);
    std::string p(absolutePath);
    std::ranges::replace(p, '\\', '/');
    if (p.starts_with("//?/UNC/")) p.erase(2, 6);
    else if (p.starts_with("//?/")) p.erase(0, 4);
    if (!p.starts_with("//")) return "file:///" + encoded(p);
    const std::string_view rest = std::string_view(p).substr(2);
    const std::string_view server = rest.substr(0, rest.find('/'));
    // The "@" of a WebDAV server ("server@SSL") would end a user name.
    return "file://" + encode(server, Allowed::Host) + encoded(rest.substr(server.size()));
}

std::optional<std::string> pathOfFileUrl(std::string_view s, path::Style style) {
    const bool windows = style == path::Style::Windows;
    std::string text(s);
    if (windows) std::ranges::replace(text, '\\', '/');             // a raw one separates, an escaped one doesn't
    const std::optional<Pieces> p = cleanPieces(text);
    if (!p || lowered(p->scheme) != "file" || !p->path.starts_with('/')) return std::nullopt;
    std::string_view encoded = p->path;
    if (encoded.size() > 1 && encoded.ends_with('/')) encoded.remove_suffix(1);
    std::optional<std::string> out = decodeExcept(encoded, windows ? std::string_view("/\0\\", 3) : std::string_view("/\0", 2));
    if (!out || !windows) return out;

    if (!p->user.empty() || !p->port.empty()) return std::nullopt;
    const std::optional<std::string> host = decode(p->host);
    if (!host || host->find_first_of(std::string_view("/\0\\", 3)) != host->npos) return std::nullopt;
    if (p->hasPort && host->size() == 1 && isAlpha((*host)[0])) *out = "/" + *host + ":" + (*out == "/" ? "" : *out);   // "file://C:/a"
    else if (!host->empty() && lowered(*host) != "localhost") *out = "//" + *host + *out;

    if (out->starts_with("//")) {
        const std::string_view rest = std::string_view(*out).substr(2);
        const std::string_view server = rest.substr(0, rest.find('/'));
        // "?" and "." lead to devices.
        if (server.find_first_not_of('.') == server.npos || server.find_first_of(":?") != server.npos) return std::nullopt;
    } else {
        out->erase(0, 1);
        if (!startsWithDrive(*out) || (out->size() > 2 && (*out)[2] != '/')) return std::nullopt;
        if (out->size() == 2) *out += '/';                          // "C:" alone is the current folder of the drive
    }
    std::ranges::replace(*out, '/', '\\');
    return out;
}

std::optional<IpAddress> parseIp(std::string_view s) {
    IpAddress ip;
    if (parseIp4(s, ip.bytes)) return ip;
    ip = {};
    ip.v6 = true;
    if (parseIp6(s, ip.bytes)) return ip;
    return std::nullopt;
}

std::string withoutQuery(std::string_view address) { return std::string(address.substr(0, address.find_first_of("?#"))); }

std::string withoutSignatures(std::string_view message) {
    const auto endsAddress = [](char c) { return (c >= 0 && c <= ' ') || std::string_view("\"<>`").find(c) != std::string_view::npos; };
    std::string out;
    std::size_t word = 0;  // where in `out` the one begins that is being read
    for (std::size_t i = 0; i < message.size(); ++i) {
        if (message[i] == '?' && out.size() > word) {
            const auto end = static_cast<std::size_t>(std::find_if(message.begin() + static_cast<std::ptrdiff_t>(i), message.end(), endsAddress) - message.begin());
            const std::string_view query = message.substr(i, end - i);
            if (query.find('=') != std::string_view::npos || (query.size() > 1 && out.find("://", word) != std::string::npos)) {
                i = end - 1;
                continue;
            }
        }
        out += message[i];
        if (endsAddress(message[i])) word = out.size();
    }
    return out;
}

}  // namespace url
JL_END
