#pragma once
#include <algorithm>
#include <fstream>
#include "common/Url.h"
#include "common/tests/Check.h"

// One case a line in fixtures/url.txt: a kind, its inputs and what Foundation answered, separated by tabs. Bytes other
// than printable ASCII are \xHH, no value is \N. UrlMacTests.mm feeds the same checks from Foundation itself.

JL_BEGIN
namespace urlcases {
using Field = std::optional<std::string>;
using Case = std::vector<Field>;

inline std::string escaped(const Field& f) {
    if (!f) return "\\N";
    std::string out;
    for (const char c : *f) {
        if (c >= ' ' && c < 0x7F && c != '\\') { out += c; continue; }
        const auto b = static_cast<unsigned char>(c);
        out += "\\x";
        out += "0123456789ABCDEF"[b >> 4];
        out += "0123456789ABCDEF"[b & 15];
    }
    return out;
}
inline Field unescaped(std::string_view s) {
    if (s == "\\N") return std::nullopt;
    const auto digit = [](char c) { return c <= '9' ? c - '0' : c - 'A' + 10; };
    std::string out;
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (s[i] != '\\') { out += s[i]; continue; }
        out += static_cast<char>(digit(s[i + 2]) * 16 + digit(s[i + 3]));
        i += 3;
    }
    return out;
}
inline std::vector<Case> load() {
    std::ifstream file(JL_FIXTURES "/url.txt", std::ios::binary);
    std::vector<Case> out;
    for (std::string line; std::getline(file, line);) {
        if (line.empty() || line[0] == '#') continue;
        Case c;
        std::string_view rest = line;
        for (;;) {
            const std::size_t tab = rest.find('\t');
            c.push_back(unescaped(rest.substr(0, tab)));
            if (tab == rest.npos) break;
            rest = rest.substr(tab + 1);
        }
        out.push_back(std::move(c));
    }
    return out;
}

inline void same(const Field& got, const Field& expected, const Case& c, const char* what) {
    if (got == expected) { CHECK(true); return; }
    std::string text = std::string(what) + ": got " + escaped(got) + ", expected " + escaped(expected) + " for";
    for (const Field& f : c) text += " | " + escaped(f);
    test::report(false, "url case", 0, text);
}
inline Field at(const Case& c, std::size_t i) { return i < c.size() ? c[i] : std::nullopt; }

// url, input | absoluteString, accepted without encoding, scheme, user, password, host, port, path, query, fragment
inline void checkUrl(const Case& c) {
    const std::string& input = *c[1];
    same(url::cleanLikeNSURL(input), at(c, 2), c, "cleaned");
    const std::optional<url::Parts> p = url::splitLikeNSURL(input);
    CHECK_EQ(p.has_value(), at(c, 2).has_value());
    const std::optional<url::Parts> strict = url::split(input);
    same(strict ? "1" : "0", at(c, 3), c, "strict");
    if (!p) return;
    if (strict) same(url::compose(*strict), url::compose(*p), c, "strict parts");
    same(p->scheme.empty() ? Field() : p->scheme, at(c, 4), c, "scheme");
    const std::size_t colon = p->user.rfind(':');
    same(url::decode(p->user.substr(0, colon)).value_or(""), at(c, 5).value_or(""), c, "user");
    same(colon == p->user.npos ? "" : p->user.substr(colon + 1), at(c, 6).value_or(""), c, "password");
    std::string host = p->host;
    if (host.starts_with('[')) host = host.substr(1, host.size() - 2);
    same(url::decode(host).value_or(""), at(c, 7).value_or(""), c, "host");
    same(p->port ? Field(std::to_string(*p->port)) : std::nullopt, at(c, 8), c, "port");
    // NSURL has no path, query or fragment for the likes of "mailto:a", and keeps two escapes in a file's path.
    const bool opaque = !p->scheme.empty() && !p->hasHost && !p->path.starts_with('/');
    if (!opaque) {
        Field path = url::pathOfFileUrl(input, path::Style::Posix);
        if (!path) {
            path = url::decode(p->path).value_or("");
            if (path->size() > 1 && path->ends_with('/')) path->pop_back();
        }
        same(path, at(c, 9).value_or(""), c, "path");
        same(p->hasQuery ? Field(p->query) : std::nullopt, at(c, 10), c, "query");
        same(p->hasFragment ? Field(p->fragment) : std::nullopt, at(c, 11), c, "fragment");
    }
    const std::optional<url::Parts> again = url::splitLikeNSURL(url::compose(*p));
    CHECK(again && url::compose(*again) == url::compose(*p));
}
// resolve, base, reference | absoluteString. NSURL leaves some dot segments, so its answer goes through ours once more.
inline void checkResolve(const Case& c) {
    same(url::resolve(*c[1], *c[2]), at(c, 3) ? url::resolve("x:", *at(c, 3)) : std::nullopt, c, "resolved");
}
// query, input | percentEncodedQuery made from the items, then each item's name and value
inline void checkQuery(const Case& c) {
    const url::Query q = url::parseQuery(*c[1]);
    CHECK_EQ(q.size(), (c.size() - 3) / 2);
    for (std::size_t i = 0; i < q.size(); ++i) {
        same(q[i].first, at(c, 3 + 2 * i), c, "name");
        same(q[i].second, at(c, 4 + 2 * i), c, "value");
    }
    same(url::composeQuery(q), at(c, 2), c, "query");
}
// encode, input | User, Host, Path, Query, Fragment, FormValue, decoded
inline void checkEncode(const Case& c) {
    using enum url::Allowed;
    std::size_t i = 2;
    for (const url::Allowed set : {User, Host, Path, Query, Fragment, FormValue}) same(url::encode(*c[1], set), at(c, i++), c, "encoded");
    same(url::decode(*c[1]), at(c, i), c, "decoded");
}
// fileurl, path | absoluteString
inline void checkFileUrl(const Case& c) {
    const std::string made = url::fileUrl(*c[1], path::Style::Posix);
    same(made, at(c, 2), c, "file URL");
}
// ip, input | four or sixteen bytes in hexadecimal
inline void checkIp(const Case& c) {
    const std::optional<url::IpAddress> ip = url::parseIp(*c[1]);
    std::string hex;
    for (int i = 0; ip && i < (ip->v6 ? 16 : 4); ++i) {
        hex += "0123456789ABCDEF"[ip->bytes[i] >> 4];
        hex += "0123456789ABCDEF"[ip->bytes[i] & 15];
    }
    same(ip ? Field(hex) : std::nullopt, at(c, 2), c, "address");
}
inline void check(const Case& c) {
    const std::string& kind = *c[0];
    if (kind == "url") checkUrl(c);
    else if (kind == "resolve") checkResolve(c);
    else if (kind == "query") checkQuery(c);
    else if (kind == "encode") checkEncode(c);
    else if (kind == "fileurl") checkFileUrl(c);
    else if (kind == "ip") checkIp(c);
    else CHECK(false);
}
}  // namespace urlcases
JL_END
