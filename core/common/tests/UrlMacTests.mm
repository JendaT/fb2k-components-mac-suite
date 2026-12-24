#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <random>
#include "common/tests/UrlCases.h"

// Foundation answers here and now, for the recorded inputs and for random ones. With JL_RECORD=1 in the environment the
// answers are written to fixtures/url.txt instead; new inputs need only the kind and the input on their line.

using namespace jl;
using urlcases::Case;
using urlcases::Field;

static NSString* ns(const std::string& s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
}
static Field text(NSString* s) {
    if (!s) return std::nullopt;
    NSData* d = [s dataUsingEncoding:NSUTF8StringEncoding];
    return std::string(static_cast<const char*>(d.bytes), d.length);
}

static Case answered(const Case& in) {
    const std::string& kind = *in[0];
    const std::string& first = *in[1];
    NSString* input = ns(first);
    Case c(in.begin(), in.begin() + (kind == "resolve" ? 3 : 2));
    if (kind == "url") {
        NSURL* u = [NSURL URLWithString:input];
        bool strict = true;
        if (@available(macOS 14, *)) strict = [NSURL URLWithString:input encodingInvalidCharacters:NO] != nil;
        for (const Field& f : {text(u.absoluteString), Field(strict ? "1" : "0"), text(u.scheme), text(u.user), text(u.password),
                               text(u.host), text(u.port.stringValue), text(u.path), text(u.query), text(u.fragment)}) c.push_back(f);
    } else if (kind == "resolve") {
        c.push_back(text([NSURL URLWithString:ns(*in[2]) relativeToURL:[NSURL URLWithString:input]].absoluteString));
    } else if (kind == "query") {
        NSURLComponents* u = [NSURLComponents componentsWithString:[@"http://h/?" stringByAppendingString:input]];
        NSArray<NSURLQueryItem*>* items = u.queryItems;
        u.queryItems = items;
        c.push_back(text(u.percentEncodedQuery));
        for (NSURLQueryItem* item in items) {
            c.push_back(text(item.name));
            c.push_back(text(item.value));
        }
    } else if (kind == "encode") {
        NSMutableCharacterSet* form = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
        [form removeCharactersInString:@"&=+#"];
        for (NSCharacterSet* set in @[NSCharacterSet.URLUserAllowedCharacterSet, NSCharacterSet.URLHostAllowedCharacterSet,
                                      NSCharacterSet.URLPathAllowedCharacterSet, NSCharacterSet.URLQueryAllowedCharacterSet,
                                      NSCharacterSet.URLFragmentAllowedCharacterSet, form])
            c.push_back(text([input stringByAddingPercentEncodingWithAllowedCharacters:set]));
        c.push_back(text(input.stringByRemovingPercentEncoding));
    } else if (kind == "fileurl") {
        c.push_back(text([NSURL fileURLWithPath:input isDirectory:first.ends_with('/')].absoluteString));
    } else if (kind == "ip") {
        std::uint8_t b[16];
        const int size = inet_pton(AF_INET, first.c_str(), b) == 1 ? 4 : inet_pton(AF_INET6, first.c_str(), b) == 1 ? 16 : 0;
        std::string hex;
        for (int i = 0; i < size; ++i) {
            hex += "0123456789ABCDEF"[b[i] >> 4];
            hex += "0123456789ABCDEF"[b[i] & 15];
        }
        c.push_back(size ? Field(hex) : std::nullopt);
    }
    return c;
}

static std::mt19937 generator(20261224);
static std::size_t below(std::size_t n) { return generator() % n; }
static std::string joined(const std::vector<std::string>& pieces, std::size_t most) {
    std::string out;
    for (std::size_t n = below(most + 1); n > 0; --n) out += pieces[below(pieces.size())];
    return out;
}
static const std::vector<std::string> kPieces = {
    "http", "https:", "tidal", "file", "ftp:", ":", ":", "/", "/", "//", "//", "?", "#", "@", "[", "]", "[::1]", "%41", "%2F", "%25", "%",
    "%z", "%FF", "%C3%A9", "%00", "é", "Ř", "ж", "日", "。", " ", "a", "B", "c.d", ".", "..", "-", "--", "1", "80", "::1", "%en0", ";", "&", "=",
    "+", "|", "\\", "^", "\"", "<", "{", "'", "(", "~", "_", "!", "$", ",", "*", "\n", "\x7F", std::string(1, '\0')};
static const std::vector<std::string> kStarts = {"", "", "http://", "https://", "tidal://", "file://", "http://h/", "http://h/?", "http://h#", "//", "1a:"};

TEST(recordedInputs) {
    const std::vector<Case> cases = urlcases::load();
    if (std::getenv("JL_RECORD")) {
        std::ofstream out(JL_FIXTURES "/url.txt", std::ios::binary);
        out << "# What Foundation answers on macOS " << NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String
            << ". Fields: UrlCases.h. Written by UrlMacTests with JL_RECORD=1.\n";
        for (const Case& c : cases) {
            const Case full = answered(c);
            for (std::size_t i = 0; i < full.size(); ++i) out << (i ? "\t" : "") << urlcases::escaped(full[i]);
            out << '\n';
        }
        CHECK(!cases.empty());
        return;
    }
    for (const Case& c : cases) @autoreleasepool { urlcases::check(answered(c)); }
}

TEST(randomUrls) {
    int valid = 0;
    for (int i = 0; i < 200000; ++i) @autoreleasepool {
        const std::string s = kStarts[below(kStarts.size())] + joined(kPieces, 8);
        const std::size_t colon = s.find_first_of(":/?#");
        if (colon == 0 && s[0] == ':') { CHECK(!url::splitLikeNSURL(s)); continue; }       // an empty scheme
        Case c = answered({"url", s});
        // split() asks more of brackets, less of a password, and never takes a ":" in the first part of a path.
        const auto p = url::splitLikeNSURL(s);
        if (p && (p->host.starts_with('[') || std::ranges::count(p->user, ':') > 1)) c[3] = url::split(s) ? "1" : "0";
        if (p && p->scheme.empty() && !p->hasHost && p->path.substr(0, p->path.find('/')).find(':') != std::string::npos) c[3] = "0";
        valid += p.has_value();
        urlcases::check(c);
    }
    CHECK(valid > 50000);
}

TEST(randomZones) {
    const std::vector<std::string> pieces = {"%25", "%25", "%", "%41", "en0", "=", "!", ":", "[", "-", "_", " ", "é", "&", "."};
    for (int i = 0; i < 30000; ++i) @autoreleasepool {
        const std::string s = (i % 2 ? "http://[::1" : "tidal://[::1") + joined(pieces, 5) + "]:80/";
        Case c = answered({"url", s});
        c[3] = url::split(s) ? "1" : "0";
        urlcases::check(c);
    }
}

TEST(randomReferences) {
    const std::vector<std::string> bases = {"http://a/b/c/d;p?q", "http://a", "http://u:p@a:1/x/y/?q#f", "file:///a/b", "HTTP://a//b//", "x://h/é/"};
    const std::vector<std::string> pieces = {"/", "/", "/", "//", ".", "..", "./", "../", "a", "b c", "é", "?", "#", ":", ";x", "%2e", "http:", "h.d"};
    for (int i = 0; i < 100000; ++i) @autoreleasepool {
        const std::string reference = joined(pieces, 7);
        if (reference.empty() || reference.starts_with(':')) continue;
        urlcases::check(answered({"resolve", bases[below(bases.size())], reference}));
    }
}

TEST(randomQueries) {
    const std::vector<std::string> pieces = {"&", "&", "=", "=", "a", "b", "+", ";", "%26", "%3D", "%FF", "%00", "%C3%A9", "é", " ", "%", "/", "?", "[", ":"};
    for (int i = 0; i < 100000; ++i) @autoreleasepool { urlcases::check(answered({"query", joined(pieces, 8)})); }
}

TEST(randomText) {
    for (int i = 0; i < 50000; ++i) @autoreleasepool {
        urlcases::check(answered({"encode", joined(kPieces, 8)}));
        // Without letters that NSURL decomposes.
        std::string path = "/" + joined({"a", " ", "%", "%41", ";", ":", "?", "#", "[", "日", "\\", "&", "+", "\x01", ".", "b/"}, 8);
        if (!path.ends_with('/')) urlcases::check(answered({"fileurl", path}));
    }
}

TEST(randomAddresses) {
    const std::vector<std::string> pieces = {":", ":", ":", "::", ".", ".", "0", "1", "00", "255", "256", "10", "ffff", "FFFF", "1234", "12345", "00001",
                                             "g", " ", "1.2.3.4", "::ffff:", "x", "-", "[", "]"};
    const auto number = [] { return std::string(below(3), '0') + std::to_string(below(300)); };
    int valid = 0;
    for (int i = 0; i < 300000; ++i) {
        std::string s;
        if (i % 3 == 0) s = joined(pieces, 10);
        else if (i % 3 == 1) s = number() + "." + number() + "." + number() + "." + number();
        else {
            for (std::size_t n = 1 + below(9); n > 0; --n) {
                char group[8];
                std::snprintf(group, sizeof group, "%x", static_cast<unsigned>(generator() & 0xFFFF));
                s += below(6) == 0 ? "" : group;
                if (n > 1 || below(8) == 0) s += ":";
            }
            if (below(4) == 0) s += number() + ".1.2.3";
        }
        valid += url::parseIp(s).has_value();
        urlcases::check(answered({"ip", s}));
    }
    CHECK(valid > 50000);
}

// Each letter that a host name may have here comes out as NSURL has it; the others are refused.
TEST(lettersOfHosts) {
    int accepted = 0;
    for (std::uint32_t c = 0x80; c < 0x10000; ++c) @autoreleasepool {
        const unichar unit = static_cast<unichar>(c);
        NSString* letter = [NSString stringWithCharacters:&unit length:1];
        const Field utf8 = text(letter);
        if (!utf8) continue;
        for (const std::string& host : {*utf8, "a" + *utf8 + "B.\xC3\x89", *utf8 + "\xD0\xB6" + *utf8}) {
            const auto ours = url::cleanLikeNSURL("http://" + host + "/");
            if (!ours) continue;
            ++accepted;
            urlcases::same(ours, text([NSURL URLWithString:ns("http://" + host + "/")].absoluteString), {host}, "host");
        }
    }
    CHECK(accepted > 90000);
}

TEST(lengthsOfHosts) {
    for (std::size_t n = 40; n < 70; ++n) @autoreleasepool {
        urlcases::check(answered({"url", "http://" + std::string(n, 'a') + ".é/"}));
        urlcases::check(answered({"url", "http://é" + std::string(n, 'a') + "/"}));
    }
    for (std::size_t n = 230; n < 262; ++n) @autoreleasepool {
        std::string s;
        while (s.size() < n) s += s.size() % 50 == 49 && s.size() + 1 < n ? '.' : 'a';
        urlcases::check(answered({"url", "http://" + s + ".é/"}));
        urlcases::check(answered({"url", "http://" + s + ".é./"}));
    }
}
